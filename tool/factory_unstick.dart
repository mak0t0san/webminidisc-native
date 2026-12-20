// Unstick probe: normal-framing stop/state-clearing commands, then retry
// factory auth/deviceCode. Tests whether the deck needs a normal-framing
// "stop" before factory framing is accepted again.
// ignore_for_file: avoid_print

import 'package:webminidisc_native/netmd/factory.dart';
import 'package:webminidisc_native/netmd/netmd_interface.dart';
import 'package:webminidisc_native/netmd/query_format.dart';
import 'package:webminidisc_native/netmd/transport.dart';
import 'package:webminidisc_native/usb/usb_device.dart';

String hx(List<int> b) =>
    b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

Future<void> main() async {
  final manager = UsbManager();
  final device = manager.firstNetMdDevice;
  if (device == null) {
    print('no netmd device');
    return;
  }
  final transport = NetMdTransport(manager, device);
  await transport.init();
  final iface = NetMDInterface(transport);
  final f = NetMDFactoryInterface(transport);

  // Normal-framing commands (0x80/0x81), print raw replies.
  for (final q in [
    '18c5 ff 00000000', // stop
    '1802 ff', // ?
    '1803 ff', // ?
  ]) {
    try {
      final reply = await iface.sendQuery(formatQuery(q));
      print('iface [$q] OK: ${hx(reply)}');
    } catch (e) {
      print('iface [$q] ERR: $e');
    }
  }

  // Factory auth retry.
  try {
    final reply =
        await f.sendQuery(formatQuery('1801 ff0e 4e6574204d442057616c6b6d616e'));
    print('factory auth OK: ${hx(reply)}');
  } catch (e) {
    print('factory auth ERR: $e');
  }
  try {
    final dc = await f.getDeviceCode();
    print('deviceCode OK: chip=0x${dc.chipType.toRadixString(16)} '
        'hwid=0x${dc.hwid.toRadixString(16)}');
  } catch (e) {
    print('deviceCode ERR: $e');
  }

  // Argument-echo test: does the deck echo a non-ff argument verbatim, or
  // always replace it with ef?
  for (final q in ['1851 01', '1851 00', '1812 00']) {
    try {
      final reply = await f.sendQuery(formatQuery(q));
      print('factory [$q] OK: ${hx(reply)}');
    } catch (e) {
      print('factory [$q] ERR: $e');
    }
  }

  // Framing test: same commands via NORMAL framing (0x80/0x81).
  for (final q in ['1812 ff', '1813 ff', '1851 01']) {
    try {
      final reply = await iface.sendQuery(formatQuery(q));
      print('iface [$q] OK: ${hx(reply)}');
    } catch (e) {
      print('iface [$q] ERR: $e');
    }
  }

  await transport.finalize();
  manager.dispose();
}
