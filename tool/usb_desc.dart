// USB descriptor dump: device/class/configs/interfaces — check whether the
// deck re-enumerated differently after the wedge recovery (interface order,
// classes, current configuration).
// ignore_for_file: avoid_print

import 'package:webminidisc_native/usb/usb_device.dart';

String hex(List<int> b) =>
    b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

Future<void> main() async {
  final manager = UsbManager();
  final d = manager.firstNetMdDevice;
  if (d == null) {
    print('no netmd device');
    return;
  }
  final handle = manager.openDevice(d);

  final dd = handle.controlIn(
      requestType: 0x80, request: 0x06, value: 0x0100, index: 0, length: 18);
  print('device desc: vid=${hex([dd[8], dd[9]])} pid=${hex([dd[10], dd[11]])} '
      'class=0x${dd[0].toRadixString(16)} subclass=0x${dd[1].toRadixString(16)} '
      'numCfg=${dd[17]} iProduct=${dd[15]} iSerial=${dd[16]}');
  print('currentConfiguration=${handle.currentConfiguration}');

  final cfg9 = handle.controlIn(
      requestType: 0x80, request: 0x06, value: 0x0200, index: 0, length: 9);
  final total = cfg9[2] | (cfg9[3] << 8);
  print('cfg9 raw: ${hex(cfg9)}');
  print('config desc: bLength=${cfg9[0]} wTotalLength=$total '
      'bNumInterfaces=${cfg9[4]} bConfigValue=${cfg9[5]} '
      'iConfig=${cfg9[6]} bmAttr=0x${cfg9[7].toRadixString(16)} '
      'maxPower=${cfg9[8] * 2}mA');

  final cfg = handle.controlIn(
      requestType: 0x80, request: 0x06, value: 0x0200, index: 0, length: total);
  print('cfg raw: ${hex(cfg)}');
  var off = cfg9[0]; // skip config descriptor (bLength)
  var ifCount = 0;
  while (off + 9 <= cfg.length && ifCount < cfg9[4] + 4) {
    final bLength = cfg[off];
    if (bLength < 2) break;
    if (cfg[off] == 0x04) {
      // interface descriptor
      print('iface #${cfg[off + 2]} alt=${cfg[off + 3]} '
          'class=0x${cfg[off + 4].toRadixString(16)} '
          'sub=0x${cfg[off + 5].toRadixString(16)} '
          'proto=0x${cfg[off + 6].toRadixString(16)} '
          'iInterface=${cfg[off + 8]} nEps=${cfg[off + 7]}');
      ifCount += 1;
      off += bLength;
      // endpoint descriptors
      final nEps = cfg[off - 2];
      for (var e = 0; e < nEps; e++) {
        if (off + 7 > cfg.length) break;
        final epLen = cfg[off];
        if (epLen < 5) break;
        print('  ep 0x${cfg[off + 2].toRadixString(16)} '
            'attr=0x${cfg[off + 3].toRadixString(16)} '
            'maxPacket=${cfg[off + 4] | (cfg[off + 5] << 8)} '
            'interval=${cfg[off + 6]}');
        off += epLen;
      }
    } else {
      off += bLength;
    }
  }

  // product/serial strings
  if (dd[15] != 0) {
    final iProduct = handle.controlIn(
        requestType: 0x80, request: 0x06, value: 0x0300 | dd[15], index: 0,
        length: 2);
    final len = iProduct[0];
    final s = handle.controlIn(
        requestType: 0x80, request: 0x06, value: 0x0300 | dd[15], index: 0,
        length: len);
    final chars = <int>[];
    for (var i = 2; i + 1 < s.length; i += 2) {
      chars.add(s[i] | (s[i + 1] << 8));
    }
    print('iProduct(${dd[15]}): '
        '${String.fromCharCodes(chars)}');
  }

  manager.dispose();
}
