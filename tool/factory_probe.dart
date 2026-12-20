// Factory command set probe: auth, device code → versionCode, UTOC sector
// read, RAM read at the patch peripheral base.
// ignore_for_file: avoid_print

import 'package:webminidisc_native/netmd/factory.dart';
import 'package:webminidisc_native/netmd/netmd_interface.dart';
import 'package:webminidisc_native/netmd/tocmanip.dart';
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

  await factory.auth();
  print('auth: ok');

  final code = await factory.getDeviceCode();
  print('device code: chipType=0x${code.chipType.toRadixString(16)} '
      'hwid=0x${code.hwid.toRadixString(16)} '
      'version=${code.version} subversion=0x${code.subversion.toRadixString(16)}');
  print('versionCode: ${getDescriptiveDeviceCode(code)}');

  try {
    final version = await factory.getDeviceVersion();
    print('device version (BCD): $version');
  } catch (e) {
    print('device version: rejected ($e)');
  }

  final sector0 = await readUTOCSector(factory, 0);
  print('UTOC sector 0: ${sector0.length} bytes '
      'head=${sector0.take(16).map((b) => b.toRadixString(16).padLeft(2, '0')).join()}');
  final sector1 = await readUTOCSector(factory, 1);
  final toc = parseTOC(sector0, sector1);
  print('TOC: signature=0x${toc.deviceSignature.toRadixString(16)} '
      '(${signatures[toc.deviceSignature]}) nTracks=${toc.nTracks} '
      'track1="${getTitleByTrackNumber(toc, 1)}"');

  final ram = await cleanRead(factory, PatchPeripheralBase.netmd, 16,
      MemoryType.mapped.value);
  print('patch base RAM: ${ram.map((b) => b.toRadixString(16).padLeft(2, '0')).join()}');

  final ifaceLevel = await iface.getNetMDLevel();
  print('netmd level: $ifaceLevel');

  await transport.finalize();
  manager.dispose();
}