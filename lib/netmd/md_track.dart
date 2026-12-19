// Port of netmd-js MDTrack / MDSession / retailmac (netmd-interface.js):
// secure-session upload flow — EKB root key + nonces -> session key,
// per-chunk DES-CBC packet encryption, sendTrack + titles + commit.

import 'dart:math';
import 'dart:typed_data';

import 'des.dart';
import 'ekb.dart';
import 'enums.dart';
import 'netmd_interface.dart';
import 'utils.dart';

/// netmd-js retailmac: DES-CBC over value[:-8] with key[0:8], then 2-key
/// 3DES-CBC over the last 8 bytes with the full key; returns the first
/// 8 bytes of the result as hex (16 chars).
String retailmac(Uint8List key, Uint8List value, [Uint8List? iv]) {
  iv ??= Uint8List(8);
  final subkeyA = key.sublist(0, 8);
  final beginning = value.sublist(0, value.length - 8);
  final end = value.sublist(value.length - 8);
  final step1 = desCbc(subkeyA, iv, beginning, forEncryption: true);
  // crypto-js: iv2 = hex(ciphertext).substring(0, len - 16) => drop last 8 bytes.
  final iv2 = step1.sublist(0, step1.length - 8);
  final step2 = tdesCbc(key, iv2, end, forEncryption: true);
  // crypto-js: hex(ciphertext).substring(0, 16) => first 8 bytes.
  return step2
      .sublist(0, 8)
      .map((b) => b.toRadixString(16).padLeft(2, '0'))
      .join();
}

/// netmd-js discforwire: wireformat -> disc format.
final Map<int, int> kDiscForWire = {
  Wireformat.pcm.value: DiscFormat.spStereo.value,
  Wireformat.lp2.value: DiscFormat.lp2.value,
  Wireformat.l105kbps.value: DiscFormat.lp2.value,
  Wireformat.lp4.value: DiscFormat.lp4.value,
};

/// Params handed to a custom encrypt-packets iterator (netmd-js
/// MDTrack.getPacketWorkerIterator).
class EkbPacketParams {
  EkbPacketParams(
      {required this.kek,
      required this.data,
      required this.frameSize,
      required this.chunkSize});
  final Uint8List kek;
  final Uint8List data;
  final int frameSize;
  final int chunkSize;
}

/// netmd-js MDTrack: an uploadable track with chunked DES-CBC encryption.
class MDTrack {
  MDTrack(
    this.title,
    this.format,
    this.data,
    this.chunkSize, [
    this.fullWidthTitle,
    this.encryptPacketsIterator,
  ]);

  final String title;

  /// Wireformat value (see [Wireformat]).
  final int format;
  final Uint8List data;
  final int chunkSize;
  final String? fullWidthTitle;
  final Stream<TrackPacket> Function(EkbPacketParams)? encryptPacketsIterator;

  String? getFullWidthTitle() => fullWidthTitle;
  String getTitle() => title;
  int getDataFormat() => format;
  int getFrameSize() => kFrameSize[format]!;
  int getChunkSize() => chunkSize;

  /// Data length rounded up to a whole number of frames.
  int getTotalSize() {
    final frameSize = getFrameSize();
    var len = data.length;
    if (len % frameSize != 0) {
      len = len + (frameSize - (len % frameSize));
    }
    return len;
  }

  int getFrameCount() => getTotalSize() ~/ getFrameSize();

  Uint8List getContentID() => Uint8List.fromList(const [
        0x01, 0x0f, 0x50, 0x00, 0x00, 0x04, 0x00, 0x00, 0x00, 0x48,
        0xa2, 0x8d, 0x3e, 0x1a, 0x3b, 0x0c, 0x44, 0xaf, 0x2f, 0xa0,
      ]);

  Uint8List getKEK() =>
      Uint8List.fromList(const [0x14, 0xe3, 0x83, 0x4e, 0xe2, 0xd3, 0xcc, 0xa5]);

  /// netmd-js MDTrack.getPackets (deprecated): single whole-data packet.
  List<TrackPacket> getPackets() {
    final datakey = Uint8List(8);
    final firstiv = Uint8List(8);
    final key = desEcb(getKEK(), datakey, forEncryption: true);
    final encrypted = desCbc(key, firstiv, data, forEncryption: true);
    // CAVEAT (netmd-js): python Crypto returns 8 bytes less than js Crypto.
    final encryptedData = encrypted.sublist(0, data.length);
    return [TrackPacket(datakey, firstiv, encryptedData)];
  }

  Stream<TrackPacket> getPacketWorkerIterator() {
    final iterator = encryptPacketsIterator;
    if (iterator != null) {
      return iterator(EkbPacketParams(
          kek: getKEK(),
          data: data,
          frameSize: getFrameSize(),
          chunkSize: chunkSize));
    }
    return getPacketIterator();
  }

  /// Default packet generator (netmd-js MDTrack.getPacketIterator):
  /// random raw key wrapped with the KEK, first packet carries the
  /// [header+key+iv] prefix (chunk 24 bytes smaller), IV chains from the
  /// previous ciphertext tail.
  Stream<TrackPacket> getPacketIterator() async* {
    var iv = Uint8List(8);
    final rawKey = Uint8List(8);
    final rnd = Random.secure();
    for (var i = 0; i < 8; i++) {
      rawKey[i] = rnd.nextInt(256);
    }
    // crypto-js: DES-ECB decrypt with Pkcs7, then sigBytes = 8 — i.e. the
    // full decrypted block (NoPadding decrypt of the 8-byte raw key).
    final key = desEcb(getKEK(), rawKey, forEncryption: false, pkcs7: false);
    const defaultChunkSize = 0x00100000;
    var packetCount = 0;
    var uint8DataArray = Uint8List.fromList(data);
    final frameSize = getFrameSize();
    if (uint8DataArray.length % frameSize != 0) {
      final padding = frameSize - (uint8DataArray.length % frameSize);
      uint8DataArray =
          Uint8List.fromList([...uint8DataArray, ...List.filled(padding, 0)]);
    }
    var offset = 0;
    while (offset < uint8DataArray.length) {
      final chunkSize = min(
          packetCount > 0 ? defaultChunkSize : defaultChunkSize - 24,
          uint8DataArray.length - offset);
      final dataChunk =
          uint8DataArray.sublist(offset, offset + chunkSize);
      final encryptedChunk =
          desCbc(rawKey, iv, dataChunk, forEncryption: true);
      final encryptedDataChunk = encryptedChunk.sublist(0, chunkSize);
      yield TrackPacket(key, Uint8List.fromList(iv), encryptedDataChunk);
      // Next iv = last 8 bytes of this chunk's ciphertext.
      iv = Uint8List.fromList(
          encryptedDataChunk.sublist(encryptedDataChunk.length - 8));
      offset += chunkSize;
      packetCount += 1;
    }
  }
}

/// netmd-js MDSession: secure-session init + track upload flow.
class MDSession {
  MDSession(this.md);

  final NetMDInterface md;
  String? hexSessionKey;
  late EkbSource ekbobject;

  Future<void> init() async {
    await md.enterSecureSession();
    final leafID = await md.getLeafID();
    ekbobject = getEKBForDevice(leafID, md.netMd.vendor, md.netMd.product);
    final (chain, depth, sig) = ekbobject.getEKBDataForLeafId();
    await md.sendKeyData(ekbobject.getEKBID(), chain, depth, sig);
    final hostnonce = Uint8List(8);
    final rnd = Random.secure();
    for (var i = 0; i < 8; i++) {
      hostnonce[i] = rnd.nextInt(256);
    }
    final devnonce = await md.sessionKeyExchange(hostnonce);
    final nonce = concatUint8Lists([hostnonce, devnonce]);
    hexSessionKey = retailmac(ekbobject.getRootKey(), nonce);
  }

  /// netmd-js MDSession.close: forget the session key (best effort), then
  /// leave the secure session.
  Future<void> close() async {
    if (hexSessionKey != null) {
      try {
        await md.sessionKeyForget();
      } catch (_) {
        // netmd-js logs and continues.
      }
      hexSessionKey = null;
    }
    await md.leaveSecureSession();
  }

  /// netmd-js MDSession.downloadTrack (name kept for parity): uploads
  /// [trk], sets titles, commits. Returns [track, uuid, ccid].
  Future<List<Object>> downloadTrack(
    MDTrack trk, {
    void Function({required int totalBytes, required int writtenBytes})?
        progressCallback,
    int? discFormat,
  }) async {
    final key = hexSessionKey;
    if (key == null) throw NetMDError('Call init first!');
    final df = discFormat ?? kDiscForWire[trk.getDataFormat()]!;
    await md.setupDownload(trk.getContentID(), trk.getKEK(), key);
    final res = await md.sendTrack(
      trk.getDataFormat(),
      df,
      trk.getFrameCount(),
      trk.getTotalSize(),
      trk.getPacketWorkerIterator(),
      key,
      progressCallback: progressCallback,
    );
    final track = res[0] as int;
    await md.setTrackTitle(track, trk.title);
    final fw = trk.fullWidthTitle;
    if (fw != null) await md.setTrackTitle(track, fw, wchar: true);
    await md.commitTrack(track, key);
    return [track, res[1], res[2]];
  }
}