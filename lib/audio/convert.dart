// Port of webminidisc convertToWAV / ffmpegTranscode (src/utils.ts):
// downloaded AEA (ATRAC1) or WAV → WAV via the ffmpeg sidecar. AEA input
// forces `-f aea` (the demuxer doesn't infer from the extension).

import 'dart:io';
import 'dart:typed_data';

import 'ffmpeg_encoder.dart';

Future<Uint8List> convertToWav(Uint8List data, String extension) async {
  final work = Directory.systemTemp.createTempSync('wmd-convert');
  try {
    final inFile = File('${work.path}/audio.$extension');
    inFile.writeAsBytesSync(data);
    final outFile = '${work.path}/raw';
    final args = <String>[
      if (extension == 'aea') ...['-f', 'aea'],
      '-i', inFile.path,
      '-f', 'wav',
      '-y', outFile,
    ];
    final proc = await Process.run(FfmpegEncoder().binaryPath, args);
    if (proc.exitCode != 0) {
      throw StateError('ffmpeg convert failed: ${proc.stderr}');
    }
    return await File(outFile).readAsBytes();
  } finally {
    work.deleteSync(recursive: true);
  }
}