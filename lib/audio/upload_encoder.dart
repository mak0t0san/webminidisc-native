// Upload-side facade mirroring webminidisc redux/actions.ts upload flow:
// recording codec (SPS/SPM/AT3/A3+) -> transferCodecToExportCodec ->
// encoder selection -> transcode -> bytes ready for MDTrack.
//
// Encoder selection (native):
//   PCM (SP/SPM)  -> ffmpeg sidecar (s16be raw, device-side SP encode)
//   AT3 / A3+     -> Sony atrac3os shim sidecar (raw frames), or the HTTP
//                    remote encoder when [useRemote] is set.

import 'dart:typed_data';

import 'atrac3os_encoder.dart';
import 'encoder_api.dart';
import 'ffmpeg_encoder.dart';
import 'remote_encoder.dart';

/// Encode [source] for upload with the given recording codec.
///
/// [codec] is a recording-side codec family: 'SPS', 'SPM', 'AT3' or 'A3+'.
/// [bitrate] is the NetMD-exported bitrate (66/105/132 for AT3, one of
/// 48..352 for A3+). SP/SPM ignore [bitrate] (PCM@1411, device-side encode).
///
/// [useRemote] routes ATRAC exports through the HTTP remote encoder
/// (default: local Sony sidecar).
Future<Uint8List> encodeForUpload({
  required String codec,
  required int bitrate,
  required Uint8List source,
  required String fileName,
  bool? enableReplayGain,
  bool useRemote = false,
  TranscodeCallback? callback,
}) {
  final exportParams = AudioEncoderV1ExportParams(
    format: transferCodecToExportCodec(codec, bitrate),
    enableReplayGain: enableReplayGain,
  );
  final exportCodec = exportParams.format.codec;
  if (exportCodec == ExportCodec.pcm) {
    return FfmpegEncoder().transcode(source, fileName, exportParams,
        callback: callback);
  }
  if (useRemote) {
    return RemoteEncoder().transcode(source, fileName, exportParams,
        callback: callback);
  }
  return Atrac3osEncoder().transcode(source, fileName, exportParams,
      callback: callback);
}

/// Web parity helper: wireformat name used by netmd.ts WireformatDict.
/// 'SPS'/'SPM'->SP (mono via discFormat flag), AT3 bitrates -> LP2/LP105/LP4.
String recordingCodecToWireformatName(String codec, int bitrate) {
  switch (codec) {
    case CodecFamily.spm:
    case CodecFamily.sps:
      return 'SP';
    case ExportCodec.a3plus:
      return 'A3+';
    default:
      switch (bitrate) {
        case 132:
          return 'LP2';
        case 105:
          return 'LP105';
        case 66:
          return 'LP4';
        default:
          throw ArgumentError('Invalid AT3 bitrate $bitrate');
      }
  }
}