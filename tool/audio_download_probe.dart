// M3 download probe: download track 1 from the real disc, verify the AEA
// container (SP) + convertToWAV round-trip, print sizes for web-app diff.
// ignore_for_file: avoid_print

import 'dart:io';

import 'package:webminidisc_native/audio/convert.dart';
import 'package:webminidisc_native/audio/encoder_api.dart';
import 'package:webminidisc_native/netmd/enums.dart';
import 'package:webminidisc_native/netmd/flows.dart';
import 'package:webminidisc_native/netmd/netmd_interface.dart';
import 'package:webminidisc_native/netmd/transport.dart';
import 'package:webminidisc_native/usb/usb_device.dart';

void main() async {
  final manager = UsbManager();
  final device = manager.firstNetMdDevice;
  if (device == null) {
    print('no netmd device');
    return;
  }
  final transport = NetMdTransport(manager, device);
  await transport.init();
  final iface = NetMDInterface(transport);

  final disc = await listContent(iface);
  final tracks = disc.groups
      .expand((g) => g.tracks)
      .toList();
  print('disc: ${disc.title} (${tracks.length} tracks)');
  if (tracks.isEmpty) {
    await transport.finalize();
    manager.dispose();
    return;
  }

  final track = tracks.first;
  print('downloading track ${track.index + 1}: "${track.title}" '
      '(${track.encoding.name})');

  final (format, data) = await download(iface, track.index,
      progress: (total, done) {
        if (done % (total ~/ 10) == 0) print('  $done/$total');
      });
  final ext = format == DiscFormat.spMono.value ||
          format == DiscFormat.spStereo.value
      ? 'aea'
      : 'wav';
  print('format=${DiscFormat.values.firstWhere((f) => f.value == format).name} '
      'ext=$ext bytes=${data.length}');
  print('name: ${createDownloadTrackName(track, ext)}');

  if (ext == 'aea') {
    // AEA header parity: meta size 2048 LE32, channels byte @264.
    print('AEA meta=${data[0] | (data[1] << 8) | (data[2] << 16) | (data[3] << 24)} '
        'channels=${data[264]}');
    final wav = await convertToWav(data, ext);
    print('converted WAV: ${wav.length} bytes '
        '(RIFF=${String.fromCharCodes(wav.sublist(0, 4))})');
    final out = File('tool/audio_download_probe_out.wav');
    out.writeAsBytesSync(wav);
    print('wrote ${out.path}');
  } else {
    final enc = getATRACWAVEncoding(data);
    print('ATRAC-WAVE: ${enc?.codec}@${enc?.bitrate} '
        'header=${enc?.headerLength}');
  }

  await transport.finalize();
  manager.dispose();
}