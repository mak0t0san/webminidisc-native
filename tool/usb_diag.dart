// Diagnostic: dump NetMD config descriptors + probe control/bulk transfers
// with varying timeouts and interface indices.
// ignore_for_file: avoid_print

import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:webminidisc_native/netmd/query_format.dart';
import 'package:webminidisc_native/usb/libusb_bindings.dart';
import 'package:webminidisc_native/usb/usb_device.dart';

typedef _GetConfigNative = Int32 Function(
    Pointer<Void>, Uint8, Pointer<Pointer<Void>>);
typedef _GetConfig = int Function(
    Pointer<Void>, int, Pointer<Pointer<Void>>);

int _getConfig(LibusbBindings lib, Pointer<Void> dev, int index,
    Pointer<Pointer<Void>> out) {
  final f = lib.nativeLibrary
      .lookupFunction<_GetConfigNative, _GetConfig>(
          'libusb_get_config_descriptor');
  return f(dev, index, out);
}

Future<void> main() async {
  final lib = LibusbBindings.open();
  final manager = UsbManager();
  final device = manager.firstNetMdDevice;
  if (device == null) {
    print('no netmd device');
    return;
  }
  print('device: $device');

  // Config descriptor via libusb_get_config_descriptor.
  final cfgOut = calloc<Pointer<Void>>();
  final rc = _getConfig(
      lib, device.device, 0, cfgOut);
  print('get_config_descriptor(0): $rc');
  if (rc == 0) {
    final cfg = cfgOut.value.cast<Uint8>();
    // struct libusb_config_descriptor: bLength(1) bDescType(1) wTotalLength(2)
    // bNumInterfaces(1) bConfigValue(1) iConfig(1) bmAttributes(1) MaxPower(1)
    // then interface** array (8 bytes each), then extra endpoint descs.
    final numIfaces = cfg[4];
    print('  numInterfaces: $numIfaces');
    // cfg+16 (x64 pointer alignment): array of libusb_interface
    // { altsetting*, num_altsetting } (16B each).
    final ifacesPtr = cfg.address + 16;
    for (var i = 0; i < numIfaces; i++) {
      final ifc = Pointer<Uint8>.fromAddress(ifacesPtr + 16 * i);
      final desc = Pointer<Pointer<Uint8>>.fromAddress(ifc.address)[0];
      final numAlt = Pointer<Int32>.fromAddress(ifc.address + 8).value;
      print('  iface $i: altsettings=$numAlt');
      for (var a = 0; a < numAlt; a++) {
        final d = a == 0 ? desc : desc; // single altsetting expected
        final numEps = d[4];
        print('    alt$a: class=${d[5]} sub=${d[6]} proto=${d[7]} '
            'endpoints=$numEps');
        for (var e = 0; e < numEps; e++) {
          final ep = Pointer<Uint8>.fromAddress(d.address + 9 + 9 * e);
          print('      ep ${ep[2].toRadixString(16)} '
              'attrs=${ep[3].toRadixString(16)}');
        }
      }
    }
  }

  final handle = manager.openDevice(device);
  handle.setConfiguration(1);
  final rcClaim = handle.claimInterface(0);
  print('claim iface 0: $rcClaim');
  if (rcClaim == 0) {
    // Standard device descriptor IN — sanity-check the control channel.
    try {
      final data = handle.controlIn(
          requestType: 0x80,
          request: 0x06,
          value: 0x0100,
          index: 0,
          length: 18,
          timeoutMs: 5000);
      print('  std GET_DESCRIPTOR(device): ${data.toList()}');
    } catch (e) {
      print('  std GET_DESCRIPTOR(device): $e');
    }
    for (final timeout in [1000, 10000]) {
      try {
        final data = handle.controlIn(
            requestType: 0xC0,
            request: 0x01,
            value: 0,
            index: 0,
            length: 4,
            timeoutMs: timeout);
        print('  controlIn 0x01 len4 t=$timeout: ${data.toList()}');
      } catch (e) {
        print('  controlIn 0x01 len4 t=$timeout: $e');
      }
    }
    // Vendor OUT (a real command: open-read disc title TD) then IN.
    try {
      final q = _fq('1808 10 1801 01 00');
      handle.controlOut(
          requestType: 0x41, request: 0x80, value: 0, index: 0, data: q);
      print('  controlOut 0x80 (open-read discTitleTD): ok');
      final reply = handle.controlIn(
          requestType: 0xC1, request: 0x81, value: 0, index: 0, length: 64,
          timeoutMs: 5000);
      print('  controlIn 0x81: ${_hex(reply)}');
    } catch (e) {
      print('  command roundtrip: $e');
    }
    // Battery: status byte of every command the read path uses.
    Future<void> cmd(String label, String fmt, [List<Object?> args = const []]) async {
      final q = formatQuery(fmt, args);
      try {
        handle.controlOut(
            requestType: 0x41, request: 0x80, value: 0, index: 0, data: q);
        final lenR = handle.controlIn(
            requestType: 0xC1, request: 0x01, value: 0, index: 0, length: 4,
            timeoutMs: 5000);
        final len = lenR.length > 2 ? lenR[2] : 0;
        final reply = handle.controlIn(
            requestType: 0xC1, request: 0x81, value: 0, index: 0,
            length: len == 0 ? 64 : len, timeoutMs: 5000);
        print('  $label: len=$len ${_hex(reply)}');
      } catch (e) {
        print('  $label: $e');
      }
    }

    await cmd('openRead discTitleTD', '1808 10 1801 01 00');
    await cmd('titleChunk0', '1806 02201801 0000 3000 0a00 ff00 0000 0000');
    await cmd('openRead audioContentsTD', '1808 10 1001 01 00');
    await cmd('trackCount', '1806 02101001 3000 1000 ff00 00000000');
    await cmd('openRead rootTD', '1808 10 1000 01 00');
    await cmd('discFlags', '1806 01101000 ff00 0001000b');
    await cmd('capacity', '1806 02101000 3080 0300 ff00 00000000');
    await cmd('openRead opStatus', '1808 80 00 01 00');
    await cmd('getStatus(0230)', '1809 8001 0230 8800 0030 8804 00 ff00 00000000');
    await cmd('playbackStatus2(0330)', '1809 8001 0330 8802 0030 8805 0030 8806 00 ff00 00000000');
    await cmd('position(0430)', '1809 8001 0430 8802 0030 8805 0030 0003 0030 0002 00 ff00 00000000');
    await cmd('trackTitle0', '1806 02201802 0000 3000 0a00 ff00 00000000');
    handle.releaseInterface(0);
  }
  handle.close();
  manager.dispose();
}

String _hex(Uint8List b) =>
    b.map((n) => n.toRadixString(16).padLeft(2, '0')).join(' ');

Uint8List _fq(String format) {
  // minimal local formatQuery for literals only
  final out = <int>[];
  String? half;
  for (final c in format.codeUnits) {
    final ch = String.fromCharCode(c);
    if (ch == ' ') continue;
    if (half == null) {
      half = ch;
    } else {
      out.add(int.parse('$half$ch', radix: 16));
      half = null;
    }
  }
  return Uint8List.fromList(out);
}