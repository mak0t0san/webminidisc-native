// Real-device upload probe: full web-app lifecycle — prepareDownload,
// MDSession init/upload/close, iface.release, transport finalize — then
// title verify + erase.
// ignore_for_file: avoid_print

import 'dart:math';
import 'dart:typed_data';

import 'package:webminidisc_native/netmd/enums.dart';
import 'package:webminidisc_native/netmd/flows.dart';
import 'package:webminidisc_native/netmd/md_track.dart';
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

  await prepareDownload(iface);
  final session = MDSession(iface);
  try {
    await session.init();
    print('session key: ${session.hexSessionKey}');

    // 10 PCM frames (~20 KB) of 1 kHz sine.
    final frameSize = kFrameSize[Wireformat.pcm.value]!;
    final data = Uint8List(10 * frameSize);
    for (var i = 0; i < data.length; i += 2) {
      final s = (sin(2 * pi * 1000 * (i / 2) / 44100) * 12000).round();
      data[i] = s & 0xff;
      data[i + 1] = (s >> 8) & 0xff;
    }
    final trk =
        MDTrack('Native Upload Test', Wireformat.pcm.value, data, 0x100000);

    final res = await session.downloadTrack(
      trk,
      progressCallback: ({required totalBytes, required writtenBytes}) {
        print('upload: $writtenBytes/$totalBytes');
      },
    );
    final track = res[0] as int;
    print('uploaded: track=$track uuid=${res[1]} ccid=${res[2]}');

    final title = await iface.getTrackTitle(track);
    print('track title: "$title"');

    await iface.eraseTrack(track);
    print('erased track $track');
  } finally {
    await session.close();
    await iface.release();
    await transport.finalize();
  }

  manager.dispose();
}