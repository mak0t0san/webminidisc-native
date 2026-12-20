// Factory-mode diagnostic: which command classes does the device accept?
// (normal status/TOC vs factory auth/device-code).
// ignore_for_file: avoid_print
// ignore_for_file: avoid_catches_without_on_clauses

import 'package:webminidisc_native/netmd/factory.dart';
import 'package:webminidisc_native/netmd/flows.dart';
import 'package:webminidisc_native/netmd/netmd_interface.dart';
import 'package:webminidisc_native/netmd/transport.dart';
import 'package:webminidisc_native/usb/usb_device.dart';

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
  final factory = NetMDFactoryInterface(transport);

  try {
    final status = await getDeviceStatus(iface);
    print('getDeviceStatus OK: disc=${status.discPresent} state=${status.state} '
        'track=${status.track}');
  } catch (e) {
    print('getDeviceStatus: $e');
  }

  try {
    final disc = await listContent(iface);
    print('listContent OK: disc="${disc.title}" tracks=${disc.trackCount}');
  } catch (e) {
    print('listContent: $e');
  }

  try {
    await iface.stop();
    print('stop sent');
  } catch (e) {
    print('stop: $e');
  }

  try {
    await factory.auth();
    print('auth OK');
  } catch (e) {
    print('auth: $e');
  }

  try {
    final dc = await factory.getDeviceCode();
    print('deviceCode OK: chipType=0x${dc.chipType.toRadixString(16)} '
        'hwid=0x${dc.hwid.toRadixString(16)} version=${dc.version}');
  } catch (e) {
    print('deviceCode: $e');
  }

  await transport.finalize();
  manager.dispose();
}
