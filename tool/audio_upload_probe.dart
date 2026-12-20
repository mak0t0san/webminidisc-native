// M2 audio probe: encode a test tone through every export path and upload
// to the real device — SP, SPM (spMono), LP2, LP4, remote AT3, plus an
// A3+ frame-size check (no NetMD wireformat for A3+; HiMD lands in M3).
// ignore_for_file: avoid_print

import 'dart:io';
import 'dart:typed_data';

import 'package:webminidisc_native/audio/encoder_api.dart';
import 'package:webminidisc_native/audio/upload_encoder.dart';
import 'package:webminidisc_native/netmd/enums.dart';
import 'package:webminidisc_native/netmd/flows.dart';
import 'package:webminidisc_native/netmd/md_track.dart';
import 'package:webminidisc_native/netmd/netmd_interface.dart';
import 'package:webminidisc_native/netmd/transport.dart';
import 'package:webminidisc_native/usb/usb_device.dart';

Future<Uint8List> makeTestWav(String path) async {
  final ffmpeg = 'third_party${Platform.pathSeparator}ffmpeg'
      '${Platform.pathSeparator}win${Platform.pathSeparator}ffmpeg.exe';
  final proc = await Process.run(ffmpeg, [
    '-y', '-f', 'lavfi', '-i', 'sine=frequency=440:duration=2',
    '-ar', '44100', '-ac', '2', path,
  ]);
  if (proc.exitCode != 0) throw StateError('ffmpeg: ${proc.stderr}');
  return File(path).readAsBytes();
}

Future<void> uploadCase(
  NetMDInterface iface,
  MDSession session,
  String title,
  Uint8List data,
  Wireformat wf, {
  int? discFormat,
}) async {
  final trk = MDTrack(title, wf.value, data, 0x400);
  final res = await session.downloadTrack(
    trk,
    discFormat: discFormat,
    progressCallback: ({required totalBytes, required writtenBytes}) {
      print('$title: $writtenBytes/$totalBytes');
    },
  );
  final track = res[0] as int;
  final readback = await iface.getTrackTitle(track);
  print('$title: uploaded track=$track title="$readback" '
      'bytes=${data.length}');
  await iface.eraseTrack(track);
  print('$title: erased track $track');
}

Future<void> main() async {
  final work = Directory.systemTemp.createTempSync('wmd-audio-probe');
  final wavPath = '${work.path}${Platform.pathSeparator}in.wav';
  final wav = await makeTestWav(wavPath);
  print('test wav: ${wav.length} bytes');

  // --- Encode every export path first (no device needed). ---
  // SP (PCM@1411, device-side encode) + ReplayGain on.
  final sp = await encodeForUpload(
    codec: 'SPS',
    bitrate: 292,
    source: wav,
    fileName: 'in.wav',
    enableReplayGain: true,
  );
  print('SP PCM: ${sp.length} bytes');

  // SPM (mono: spMono disc format).
  final spm = await encodeForUpload(
      codec: 'SPM', bitrate: 146, source: wav, fileName: 'in.wav');
  print('SPM PCM: ${spm.length} bytes');

  // LP2 / LP4 (Sony sidecar, raw ATRAC3 frames).
  final lp2 = await encodeForUpload(
      codec: 'AT3', bitrate: 132, source: wav, fileName: 'in.wav');
  print('LP2 AT3: ${lp2.length} bytes '
      '(frame mult 192: ${lp2.length % 192 == 0})');

  final lp4 = await encodeForUpload(
      codec: 'AT3', bitrate: 66, source: wav, fileName: 'in.wav');
  print('LP4 AT3: ${lp4.length} bytes '
      '(frame mult 96: ${lp4.length % 96 == 0})');

  // Remote encoder (ATRAC-WAVE stripped) — network-dependent.
  Uint8List? remote;
  try {
    remote = await encodeForUpload(
        codec: 'AT3',
        bitrate: 132,
        source: wav,
        fileName: 'in.wav',
        useRemote: true);
    print('remote LP2: ${remote.length} bytes');
  } catch (e) {
    print('remote LP2: FAILED ($e)');
  }

  // A3+@352 via Sony sidecar: frames must be 2048-byte multiples
  // (HiMDKBPSToFrameSize.atrac3plus[352]); upload lands in M3 (HiMD).
  final a3p = await encodeForUpload(
      codec: 'A3+', bitrate: 352, source: wav, fileName: 'in.wav');
  print('A3+@352: ${a3p.length} bytes '
      '(frame mult 2048: ${a3p.length % 2048 == 0}, '
      'expect ${kHiMDKbpsToFrameSize['atrac3plus']![352]})');

  // --- Upload to the real device, when present. ---
  final manager = UsbManager();
  final device = manager.firstNetMdDevice;
  if (device == null) {
    print('no netmd device — encode-only run');
    work.deleteSync(recursive: true);
    manager.dispose();
    return;
  }
  final transport = NetMdTransport(manager, device);
  await transport.init();
  final iface = NetMDInterface(transport);

  await prepareDownload(iface);
  final session = MDSession(iface);
  try {
    await session.init();

    await uploadCase(iface, session, 'Native SP', sp, Wireformat.pcm);
    try {
      await uploadCase(iface, session, 'Native SPM', spm, Wireformat.pcm,
          discFormat: DiscFormat.spMono.value);
    } catch (e) {
      // Web parity: SPM without nativeMonoUpload (NE410 has none) rides the
      // MonoSPUpload firmware patch exploit — netmd-exploits/M4 territory.
      print('Native SPM: rejected ($e) — needs MonoSPUpload exploit (M4)');
    }
    await uploadCase(iface, session, 'Native LP2', lp2, Wireformat.lp2);
    await uploadCase(iface, session, 'Native LP4', lp4, Wireformat.lp4);
    if (remote != null) {
      await uploadCase(
          iface, session, 'Remote LP2', remote, Wireformat.lp2);
    }
  } finally {
    await session.close();
    await iface.release();
    await transport.finalize();
  }

  work.deleteSync(recursive: true);
  manager.dispose();
}