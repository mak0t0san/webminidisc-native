// Sony's original ATRAC3/ATRAC3+ encoder on top of the native sidecar:
// ffmpeg -> WAV -> `atrac3os.exe -e -br N` -> raw ATRAC frames (the shim
// strips the 76-byte RIFF ATRAC-WAVE header, matching extra/atrac3os
// program.c output and what NetMD upload expects).
//
// Bitrate ladder (third_party/atrac3os/src/configs.c, stereo):
//   AT3:  66/105/132  -> frames 192/304/384 (== HiMDKBPSToFrameSize.atrac3)
//   A3+:  48/64/96/128/160/192/256/320/352 (== remote-encoder PLUS list)

import 'dart:io';
import 'dart:typed_data';

import 'encoder_api.dart';
import 'ffmpeg_encoder.dart';
import 'sidecar.dart';

class Atrac3osEncoder {
  Atrac3osEncoder({String? binaryPath}) : _binary = binaryPath;

  final String? _binary;
  final FfmpegEncoder ffmpeg = FfmpegEncoder();

  String get binaryPath =>
      _binary ??
      resolveSidecar('atrac3os', 'atrac3os') ??
      (throw StateError('atrac3os sidecar not found'));

  static const at3Bitrates = [66, 105, 132];
  static const a3plusBitrates = [48, 64, 96, 128, 160, 192, 256, 320, 352];

  Future<Uint8List> transcode(
    Uint8List source,
    String fileName,
    AudioEncoderV1ExportParams parameters, {
    TranscodeCallback? callback,
  }) async {
    if ([ExportCodec.pcm, ExportCodec.mp3].contains(parameters.format.codec)) {
      return ffmpeg.transcode(source, fileName, parameters,
          callback: callback);
    }
    final codec = parameters.format.codec;
    final bitrate = parameters.format.bitrate;
    if (codec == ExportCodec.at3 && !at3Bitrates.contains(bitrate)) {
      throw ArgumentError('Invalid AT3 bitrate $bitrate');
    }
    if (codec == ExportCodec.a3plus && !a3plusBitrates.contains(bitrate)) {
      throw ArgumentError('Invalid A3+ bitrate $bitrate');
    }

    callback?.call(stage: 'ffmpeg', progress: 0, total: 2);
    final wav = await ffmpeg.toWav(source, fileName, parameters);

    final work = Directory.systemTemp.createTempSync('wmd-atrac3os');
    try {
      final inWav = File('${work.path}/inWavFile.wav');
      inWav.writeAsBytesSync(wav);
      final outRaw = '${work.path}/outAt3File.raw';
      final proc = await Process.run(binaryPath, [
        '-e', '-br', '$bitrate', inWav.path, outRaw,
      ]);
      if (proc.exitCode != 0) {
        throw StateError('atrac3os failed: ${proc.stderr}');
      }
      callback?.call(stage: 'atrac', progress: 1, total: 2);
      return await File(outRaw).readAsBytes();
    } finally {
      work.deleteSync(recursive: true);
    }
  }

  static String? userFriendlyStageName(String stage) => switch (stage) {
        'ffmpeg' => 'Transcoding to PCM...',
        'atrac' => 'Transcoding to ATRAC...',
        _ => null,
      };

  static EncoderSupport supportFor(String codec) => switch (codec) {
        ExportCodec.at3 =>
          const EncoderSupport(
              state: 'perfect', gapless: false, bitrates: at3Bitrates),
        ExportCodec.a3plus =>
          const EncoderSupport(
              state: 'perfect', gapless: false, bitrates: a3plusBitrates),
        _ => const EncoderSupport(state: 'perfect', gapless: true),
      };
}