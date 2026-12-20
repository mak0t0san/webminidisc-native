// Port of webminidisc FfmpegAudioEncoder (src/services/audio/ffmpeg/
// ffmpeg-audio-export.ts) on top of a native ffmpeg sidecar process.

import 'dart:io';
import 'dart:typed_data';

import 'encoder_api.dart';
import 'sidecar.dart';

typedef TranscodeCallback = void Function(
    {required String stage, required int progress, required int total});

class FfmpegEncoder {
  FfmpegEncoder({String? binaryPath}) : _binary = binaryPath;

  final String? _binary;

  String get binaryPath =>
      _binary ??
      resolveSidecar('ffmpeg', 'ffmpeg') ??
      (throw StateError('ffmpeg sidecar not found'));

  /// netmd-js createFfmpegParams.
  static String createFfmpegParams(
    AudioEncoderV1ExportParams parameters,
    String outputFormat, [
    String? moreParams,
  ]) {
    var additionalCommands = '';
    const commonFormatting = '-ac 2 -ar 44100';
    if (parameters.enableReplayGain == true) {
      additionalCommands += '-af volume=replaygain=track';
    }
    return '$additionalCommands $commonFormatting ${moreParams ?? ''} '
        '-f $outputFormat';
  }

  static String _extOf(String fileName) {
    final dot = fileName.lastIndexOf('.') + 1;
    return dot > 0 ? fileName.substring(dot) : 'unknown';
  }

  /// Split a createFfmpegParams command string, dropping empty tokens
  /// (the TS version is shell-split by the WASM wrapper).
  static List<String> _splitCmd(String cmd) =>
      cmd.split(' ').where((s) => s.isNotEmpty).toList();

  static double? _parseMaxVolume(String stderr) {
    final re = RegExp(r'max_volume: ((-)?[\d]*\.[\d]*) dB');
    double? maxVolume;
    for (final m in re.allMatches(stderr)) {
      maxVolume = double.parse(m.group(1)!);
    }
    return maxVolume;
  }

  /// netmd-js volumeDetect: `-af volumedetect -f null`, parse max_volume.
  Future<double> volumeDetect(Uint8List source, String fileName) async {
    final work = Directory.systemTemp.createTempSync('wmd-voldetect');
    try {
      final inFile = File('${work.path}/inAudioFile.${_extOf(fileName)}');
      inFile.writeAsBytesSync(source);
      final proc = await Process.run(binaryPath, [
        '-i', inFile.path, '-af', 'volumedetect', '-f', 'null', '-',
      ]);
      return _parseMaxVolume(proc.stderr.toString()) ?? 0;
    } finally {
      work.deleteSync(recursive: true);
    }
  }

  /// netmd-js transcode: PCM (s16be raw) or MP3 export.
  Future<Uint8List> transcode(
    Uint8List source,
    String fileName,
    AudioEncoderV1ExportParams parameters, {
    TranscodeCallback? callback,
  }) async {
    final work = Directory.systemTemp.createTempSync('wmd-ffmpeg');
    try {
      final inFile = File('${work.path}/inAudioFile.${_extOf(fileName)}');
      inFile.writeAsBytesSync(source);
      final fmt = parameters.format.codec;
      String outName;
      List<String> args;
      if (fmt == ExportCodec.pcm) {
        outName = 'outAudioFile.raw';
        args = [
          '-i', inFile.path,
          ..._splitCmd(createFfmpegParams(parameters, 's16be')),
          '-y', '${work.path}/$outName',
        ];
      } else if (fmt == ExportCodec.mp3) {
        outName = 'outAudioFile.mp3';
        args = [
          '-i', inFile.path,
          ..._splitCmd(createFfmpegParams(
              parameters,
              'mp3',
              '-map 0:a:0 -c:a libmp3lame '
              '-b:a ${parameters.format.bitrate}k')),
          '-y', '${work.path}/$outName',
        ];
      } else {
        throw ArgumentError('Invalid format $fmt');
      }
      callback?.call(stage: 'encoding', progress: 0, total: 1);
      final proc = await Process.run(binaryPath, args);
      if (proc.exitCode != 0) {
        throw StateError('ffmpeg failed: ${proc.stderr}');
      }
      callback?.call(stage: 'encoding', progress: 1, total: 1);
      return await File('${work.path}/$outName').readAsBytes();
    } finally {
      work.deleteSync(recursive: true);
    }
  }

  /// WAV export used as input for the ATRAC sidecar encoders
  /// (createFfmpegParams(params, 'wav')).
  Future<Uint8List> toWav(
    Uint8List source,
    String fileName,
    AudioEncoderV1ExportParams parameters,
  ) async {
    final work = Directory.systemTemp.createTempSync('wmd-ffmpeg-wav');
    try {
      final inFile = File('${work.path}/inAudioFile.${_extOf(fileName)}');
      inFile.writeAsBytesSync(source);
      final outFile = '${work.path}/outAudioFile.wav';
      final proc = await Process.run(binaryPath, [
        '-i', inFile.path,
        ..._splitCmd(createFfmpegParams(parameters, 'wav')),
        '-y', outFile,
      ]);
      if (proc.exitCode != 0) {
        throw StateError('ffmpeg failed: ${proc.stderr}');
      }
      return await File(outFile).readAsBytes();
    } finally {
      work.deleteSync(recursive: true);
    }
  }

  static EncoderSupport supportFor(String codec) => switch (codec) {
        ExportCodec.at3 =>
          const EncoderSupport(state: 'unsupported', gapless: false),
        ExportCodec.a3plus =>
          const EncoderSupport(state: 'unsupported', gapless: false),
        ExportCodec.mp3 =>
          const EncoderSupport(state: 'perfect', gapless: true),
        _ => const EncoderSupport(state: 'perfect', gapless: true),
      };

  static String? userFriendlyStageName(String stage) =>
      stage == 'encoding' ? 'Transcoding...' : null;
}