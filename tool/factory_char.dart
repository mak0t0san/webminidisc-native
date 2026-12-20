// Factory-mode characterization: which commands does the deck accept right
// now (normal commands verified OK; factory 1801/1812 rejected with `ef`).
// ignore_for_file: avoid_print

import 'package:webminidisc_native/netmd/factory.dart';
import 'package:webminidisc_native/netmd/netmd_interface.dart';
import 'package:webminidisc_native/netmd/query_format.dart';
import 'package:webminidisc_native/netmd/transport.dart';
import 'package:webminidisc_native/usb/usb_device.dart';

Future<void> tryQ(NetMDFactoryInterface f, String name, String q) async {
  try {
    final reply = await f.sendQuery(formatQuery(q));
    print('$name [$q] OK: '
        '${reply.map((b) => b.toRadixString(16).padLeft(2, '0')).join()}');
  } catch (e) {
    print('$name [$q] ERR: $e');
  }
}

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

  await tryQ(f, 'auth', '1801 ff0e 4e6574204d442057616c6b6d616e');
  await tryQ(f, 'deviceCode', '1812 ff');
  await tryQ(f, 'deviceVersion', '1813 ff');
  await tryQ(f, 'memState', '1820 ff 00 00000000 0000 00 01');
  await tryQ(f, 'read', '1821 ff 00 00000000 0000');
  await tryQ(f, 'setDisplayMode', '1851 00');
  await tryQ(f, 'stop', '18c5 ff 00000000');
  await tryQ(f, 'discSubunit', '1809 00 ff00 0000 0000');
  // Retry auth after everything, in case ordering matters.
  await tryQ(f, 'auth2', '1801 ff0e 4e6574204d442057616c6b6d616e');
  print('(iface used: ${iface.runtimeType})');

  await transport.finalize();
  manager.dispose();
}
