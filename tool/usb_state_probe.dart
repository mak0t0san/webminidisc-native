// ignore_for_file: avoid_print
import 'package:webminidisc_native/netmd/enums.dart';
import 'package:webminidisc_native/netmd/netmd_interface.dart';
import 'package:webminidisc_native/netmd/transport.dart';
import 'package:webminidisc_native/netmd/utils.dart';
import 'package:webminidisc_native/usb/usb_device.dart';

Future<void> main() async {
  final manager = UsbManager();
  final device = manager.firstNetMdDevice;
  if (device == null) return;
  final transport = NetMdTransport(manager, device);
  await transport.init();
  final iface = NetMDInterface(transport);

  Future<void> dump(String label) async {
    try {
      final ps2 = await iface.getPlaybackStatus2();
      final word = (ps2[4] << 8) | ps2[5];
      print('$label: raw=${ps2.map((b) => b.toRadixString(16).padLeft(2, '0')).join()} '
          'word=$word mapped=${kOperatingStatus[word]}');
    } catch (e) {
      print('$label: $e');
    }
  }

  await dump('before');
  transport.handle.reset();
  await sleepMs(2000);
  transport.handle.setConfiguration(1);
  print('reclaim: ${transport.handle.claimInterface(0)}');
  await dump('after-reset');
  try {
    await iface.sessionKeyForget();
    print('sessionKeyForget ok');
  } catch (e) {
    print('sessionKeyForget: $e');
  }
  try {
    await iface.leaveSecureSession();
    print('leaveSecureSession ok');
  } catch (e) {
    print('leaveSecureSession: $e');
  }
  await dump('after-leave');
  await transport.finalize();
  manager.dispose();
}