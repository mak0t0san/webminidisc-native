// Micro-probe: fresh handle, each command issued as the FIRST command.
// ignore_for_file: avoid_print

import 'dart:typed_data';

import 'package:webminidisc_native/netmd/query_format.dart';
import 'package:webminidisc_native/usb/usb_device.dart';

String _hex(Uint8List b) =>
    b.map((n) => n.toRadixString(16).padLeft(2, '0')).join(' ');

Future<void> main(List<String> args) async {
  final manager = UsbManager();
  final device = manager.firstNetMdDevice;
  if (device == null) return;
  final handle = manager.openDevice(device);
  handle.setConfiguration(1);
  handle.claimInterface(0);

  Future<void> first(String label, String fmt,
      [List<Object?> a = const []]) async {
    // NetMDInterface.sendCommand prepends the Status.control byte.
    final q = Uint8List.fromList([0x00, ...formatQuery(fmt, a)]);
    handle.controlOut(
        requestType: 0x41, request: 0x80, value: 0, index: 0, data: q);
    final lenR = handle.controlIn(
        requestType: 0xC1, request: 0x01, value: 0, index: 0, length: 4,
        timeoutMs: 5000);
    final len = lenR.length > 2 ? lenR[2] : 0;
    final reply = handle.controlIn(
        requestType: 0xC1, request: 0x81, value: 0, index: 0,
        length: len == 0 ? 64 : len, timeoutMs: 5000);
    print('$label: len=$len ${_hex(reply)}');
  }

  final which = args.isEmpty ? 'all' : args.first;
  final prepeek = args.contains('prepeek');
  final verbose = args.contains('verbose');

  Uint8List peek(int t) => handle.controlIn(
      requestType: 0xC1, request: 0x01, value: 0, index: 0, length: 4,
      timeoutMs: t);
  Uint8List read(int len, int t) => handle.controlIn(
      requestType: 0xC1, request: 0x81, value: 0, index: 0, length: len,
      timeoutMs: t);

  if (verbose) {
    // Full FIFO walk: peek+read pairs until an empty peek twice in a row.
    for (var i = 0; i < 6; i++) {
      final lenR = peek(5000);
      final len = lenR.length > 2 ? lenR[2] : 0;
      print('walk#$i peek: ${_hex(lenR)} len=$len');
      if (len == 0) break;
      final reply = read(len, 5000);
      print('walk#$i read: ${_hex(reply)}');
    }
  }
  if (prepeek) {
    final lenR = peek(5000);
    print('prepeek: ${_hex(lenR)}');
  }
  if (which == 'all' || which == 'discflags') {
    await first('discFlags', '1806 01101000 ff00 0001000b');
  }
  if (which == 'all' || which == 'getstatus') {
    await first('getStatus', '1809 8001 0230 8800 0030 8804 00 ff00 00000000');
  }
  if (which == 'all' || which == 'pb2') {
    await first('playbackStatus2',
        '1809 8001 0330 %w 0030 8805 0030 %w 00 ff00 00000000',
        [0x8802, 0x8806]);
  }
  if (which == 'all' || which == 'title') {
    await first('discTitleTDopen', '1808 10 1801 01 00');
    await first('titleChunk0',
        '1806 02201801 0000 3000 0a00 ff00 0000 0000');
  }
  if (which == 'all' || which == 'count') {
    await first('trackCount', '1806 02101001 3000 1000 ff00 00000000');
  }
  handle.close();
  manager.dispose();
}