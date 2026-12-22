// Port of netmd-js netmd.js (NetMD class): the USB command transport.
//
// Control channel: vendor/interface requests — 0x01 reply-length query,
// 0x80/0xff command OUT, 0x81/0xff reply IN. Bulk: IN 0x01, OUT 0x02.

import 'dart:typed_data';

import '../usb/libusb_bindings.dart';
import '../usb/usb_device.dart';
import 'utils.dart' show sleepMs;

const int kBulkReadEndpoint = 0x01;
const int kBulkWriteEndpoint = 0x02;

// bmRequestType: vendor (0x40 type bits) | interface (0x01 recipient)
// | direction. netmd-js uses WebUSB requestType/recipient semantics.
const int kVendorIn = 0xC1;
const int kVendorOut = 0x41;

const int _readReplyRetryIntervalInMsec = 10;

class ReplyLength {
  ReplyLength(this.len, this.data);
  final int len;
  final Uint8List data;
}

class NetMdTransport {
  NetMdTransport(this._manager, this.device);

  final UsbManager _manager;
  final NetMdUsbDevice device;
  late final UsbDeviceHandle handle;
  int interfaceIndex = 0;

  String get deviceName => deviceId?.name ??
      (device.productName.isNotEmpty ? device.productName : 'Unknown Device');

  NetMdDeviceId? get deviceId => device.deviceId;
  int get vendor => device.vendorId;
  int get product => device.productId;

  /// Mirrors netmd.js init(): open, select configuration 1, claim interface,
  /// drain a pending reply.
  Future<void> init() async {
    handle = _manager.openDevice(device);
    // A previously crashed run can leave endpoints stalled (-9 PIPE);
    // WebUSB recovers from halts on its own, libusb needs an explicit
    // clear — and sometimes a full reset, before claiming.
    handle.reset();
    handle.clearHalt(0);
    handle.clearHalt(0x81);
    handle.clearHalt(kBulkWriteEndpoint);
    handle.setConfiguration(1);
    handle.claimInterface(interfaceIndex);
    ReplyLength replyLength;
    try {
      replyLength = await getReplyLength();
    } on LibusbException catch (e) {
      if (e.code != -9 && e.code != -7) rethrow;
      handle.clearHalt(0);
      handle.clearHalt(0x81);
      handle.clearHalt(kBulkWriteEndpoint);
      replyLength = await getReplyLength();
    }
    final len = replyLength.len;
    if (len > 0) await readReply();
  }

  /// Mirrors netmd.js finalize(): reset, release + close.
  Future<void> finalize() async {
    try {
      handle.reset();
      handle.releaseInterface(interfaceIndex);
      handle.close();
    } catch (_) {
      // best effort, like netmd.js
    }
  }

  /// Mid-session EP0 recovery (init()'s sequence minus open): reset, clear
  /// halts, reconfigure, re-claim. WebUSB recovers from halts on its own;
  /// libusb wedges (-9 PIPE, -1 IO) need the explicit dance.
  Future<void> _recoverEp0() async {
    handle.reset();
    handle.clearHalt(0);
    handle.clearHalt(0x81);
    handle.clearHalt(kBulkWriteEndpoint);
    handle.setConfiguration(1);
    handle.claimInterface(interfaceIndex);
  }

  Future<ReplyLength> getReplyLength() async {
    for (var attempt = 0;; attempt++) {
      try {
        final data = handle.controlIn(
          requestType: kVendorIn,
          request: 0x01,
          value: 0,
          index: 0,
          length: 4,
        );
        final len = data.length > 2 ? data[2] : 0;
        return ReplyLength(len, data);
      } on LibusbException catch (e) {
        // -9 PIPE: EP0 wedge after certain factory commands.
        if (e.code == -9 && attempt < 3) {
          handle.clearHalt(0x81);
          await sleepMs(_readReplyRetryIntervalInMsec);
          continue;
        }
        // -1 IO / -7: deeper wedge (post-upload EP0 state) — full recovery.
        if ((e.code == -1 || e.code == -7) && attempt < 2) {
          await _recoverEp0();
          await sleepMs(_readReplyRetryIntervalInMsec);
          continue;
        }
        rethrow;
      }
    }
  }

  Future<void> sendCommand(Uint8List command, {bool factory = false}) async {
    for (var attempt = 0;; attempt++) {
      try {
        handle.controlOut(
          requestType: kVendorOut,
          request: factory ? 0xFF : 0x80,
          value: 0,
          index: 0,
          data: command,
        );
        return;
      } on LibusbException catch (e) {
        if (attempt >= 2) rethrow;
        if (e.code == -9) {
          handle.clearHalt(0x81);
        } else if (e.code == -1 || e.code == -7) {
          await _recoverEp0();
        } else {
          rethrow;
        }
        await sleepMs(_readReplyRetryIntervalInMsec);
      }
    }
  }

  /// Polls reply length with doubling backoff (netmd.js _readReply).
  Future<Uint8List> readReply({int? overrideLength, bool factory = false}) async {
    int len;
    if (overrideLength == null) {
      var i = 0;
      len = (await getReplyLength()).len;
      while (len == 0) {
        await sleepMs(_readReplyRetryIntervalInMsec * (1 << i));
        len = (await getReplyLength()).len;
        i++;
      }
    } else {
      len = overrideLength;
    }
    final data = handle.controlIn(
      requestType: kVendorIn,
      request: factory ? 0xFF : 0x81,
      value: 0,
      index: 0,
      length: len,
    );
    await getReplyLength();
    return data;
  }

  Future<Uint8List> readBulk(int length,
      {int chunksize = 0x10000,
      void Function(int total, int done)? progress}) async {
    final parts = <Uint8List>[];
    var done = 0;
    var emptyChunks = 0;
    while (done < length) {
      final res = handle.bulkIn(kBulkReadEndpoint,
          (length - done) < chunksize ? length - done : chunksize);
      if (res.isEmpty) {
        // Zero-length IN packet: WebUSB hands netmd-js a (truthy) empty
        // ArrayBuffer and the loop simply continues until data streams in.
        if (++emptyChunks > 600) {
          throw NetMdTransportError('expected bulk data');
        }
        continue;
      }
      emptyChunks = 0;
      done += res.length;
      progress?.call(length, done);
      parts.add(res);
    }
    final total = parts.fold<int>(0, (a, b) => a + b.length);
    final out = Uint8List(total);
    var off = 0;
    for (final p in parts) {
      out.setRange(off, off + p.length, p);
      off += p.length;
    }
    return out;
  }

  Future<int> writeBulk(Uint8List data) async =>
      handle.bulkOut(kBulkWriteEndpoint, data);
}

class NetMdTransportError implements Exception {
  NetMdTransportError(this.message);
  final String message;
  @override
  String toString() => 'NetMdTransportError: $message';
}