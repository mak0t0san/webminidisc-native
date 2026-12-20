// Debug: fresh session per case — isolate bulk-out -7 by (data size,
// chunk size). Cases: 20KB@0x400 (M1 data, small packets), 20KB@0x100000
// (M1 exact), 350KB@0x100000, 350KB@0x400.
// ignore_for_file: avoid_print

import 'dart:io';
import 'dart:typed_data';

import 'package:webminidisc_native/audio/upload_encoder.dart';
import 'package:webminidisc_native/netmd/enums.dart';
import 'package:webminidisc_native/netmd/flows.dart';
import 'package:webminidisc_native/netmd/md_track.dart';
import 'package:webminidisc_native/netmd/netmd_interface.dart';
import 'package:webminidisc_native/netmd/transport.dart';
import 'package:webminidisc_native/netmd/utils.dart' show sleepMs;
import 'package:webminidisc_native/usb/usb_device.dart';

Future<Uint8List> makeTestWav(String path) async {
  final proc = await Process.run(
      'third_party/ffmpeg/win/ffmpeg.exe',
      [
        '-y', '-f', 'lavfi', '-i', 'sine=frequency=440:duration=2',
        '-ar', '44100', '-ac', '2', path,
      ]);
  if (proc.exitCode != 0) throw StateError('ffmpeg: ${proc.stderr}');
  return File(path).readAsBytes();
}

Future<void> tryCase(NetMDInterface iface, Uint8List data, int chunk,
    String label) async {
  await prepareDownload(iface);
  final session = MDSession(iface);
  try {
    await session.init();
    final trk = MDTrack(label, Wireformat.pcm.value, data, chunk);
    final res = await session.downloadTrack(trk,
        progressCallback: ({required totalBytes, required writtenBytes}) {
          print('$label: $writtenBytes/$totalBytes');
        });
    final track = res[0] as int;
    print('$label: OK track=$track');
    await iface.eraseTrack(track);
  } catch (e) {
    print('$label: FAILED ($e)');
  } finally {
    await session.close();
    await iface.release();
  }
}

Future<void> main() async {
  final manager = UsbManager();
  final device = manager.firstNetMdDevice;
  if (device == null) {
    print('no netmd device');
    return;
  }
  var transport = NetMdTransport(manager, device);
  try {
    await transport.init();
  } catch (_) {
    // Wedged device: reset, release, reopen on a fresh transport (M1 guide:
    // reset alone may not clear state — retry init once).
    try {
      transport.handle.reset();
      transport.handle.releaseInterface(0);
      transport.handle.close();
    } catch (_) {}
    await sleepMs(500);
    transport = NetMdTransport(manager, device);
    await transport.init();
  }
  final iface = NetMDInterface(transport);

  final work = Directory.systemTemp.createTempSync('wmd-chunk');
  final wavPath = '${work.path}/in.wav';
  final wav = await makeTestWav(wavPath);
  final sp = await encodeForUpload(
      codec: 'SPS', bitrate: 292, source: wav, fileName: 'in.wav');
  print('SP PCM: ${sp.length} bytes');

  try {
    for (final kb in [64, 128, 192, 256, 320, 350, 350]) {
      final n = (kb * 1024 ~/ 2048) * 2048;
      await tryCase(
          iface, Uint8List.sublistView(sp, 0, n), 0x100000, '${kb}K');
    }
  } finally {
    await transport.finalize();
  }
  work.deleteSync(recursive: true);
  manager.dispose();
}