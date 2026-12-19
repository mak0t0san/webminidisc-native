// M1 real-device probe: open the NetMD device, print status + full TOC.
//
//   dart run tool/netmd_probe.dart
// ignore_for_file: avoid_print
//
// Windows: libusb-1.0.dll must be reachable (see lib/usb/libusb_bindings.dart
// candidate paths); device bound to WinUSB via Zadig.

import 'package:webminidisc_native/netmd/enums.dart';
import 'package:webminidisc_native/netmd/flows.dart';
import 'package:webminidisc_native/netmd/netmd_interface.dart';
import 'package:webminidisc_native/netmd/transport.dart';
import 'package:webminidisc_native/netmd/utils.dart';
import 'package:webminidisc_native/usb/usb_device.dart';

Future<void> main() async {
  final manager = UsbManager();
  final device = manager.firstNetMdDevice;
  if (device == null) {
    print('No NetMD device visible to libusb (check Zadig/WinUSB on Windows).');
    manager.dispose();
    return;
  }
  print('Device: $device (${device.productName})');

  final transport = NetMdTransport(manager, device);
  await transport.init();
  final iface = NetMDInterface(transport);

  final status = await getDeviceStatus(iface);
  final timeStr = status.time != null
      ? formatTimeFromFrames(timeToFrames([
          0,
          status.time!.minute,
          status.time!.second,
          status.time!.frame
        ]))
      : '-';
  print('Status: discPresent=${status.discPresent} state=${status.state} '
      'track=${status.track} time=$timeStr');
  print('NetMD level: ${await iface.getNetMDLevel()}');

  if (!status.discPresent) {
    print('No disc — TOC listing skipped.');
    await transport.finalize();
    manager.dispose();
    return;
  }

  final disc = await listContent(iface);
  print('Disc: "${disc.title}" (fw: "${disc.fullWidthTitle}") '
      'writable=${disc.writable} writeProtected=${disc.writeProtected} '
      'tracks=${disc.trackCount} '
      'frames=${disc.usedFrames}/${disc.totalFrames}');
  for (final g in disc.groups) {
    print('Group ${g.index}: "${g.title ?? ''}" '
        '(fw: "${g.fullWidthTitle ?? ''}")');
    for (final t in g.tracks) {
      final dur = formatTimeFromFrames(t.durationFrames);
      print('  #${t.index + 1} "${t.title}" (fw: "${t.fullWidthTitle}") '
          '${Encoding.values.firstWhere((e) => e.value == t.encoding.value).name} '
          '${t.channel.name} $dur protected=${t.isProtected}');
    }
  }

  final capacity = await iface.getDiscCapacity();
  print('Capacity raw: ${capacity.map((c) => c.toString()).join(' ')}');

  await transport.finalize();
  manager.dispose();
  print('Probe OK');
}