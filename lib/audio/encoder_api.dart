// Port of netmd-js/himd-js encoder API v1 (webminidisc src/services/audio/
// apiv1/external-interface.ts) + ATRAC container parsers (src/utils.ts) +
// HiMDKBPSToFrameSize (himd-js codecs.js).

import 'dart:typed_data';

/// Export codecs (AudioEncoderV1ExportCodec).
class ExportCodec {
  static const at3 = 'AT3';
  static const a3plus = 'A3+';
  static const pcm = 'PCM';
  static const mp3 = 'MP3';
}

class ExportFormat {
  const ExportFormat(this.bitrate, this.codec);
  final int bitrate;
  final String codec;

  @override
  bool operator ==(Object other) =>
      other is ExportFormat &&
      other.bitrate == bitrate &&
      other.codec == codec;

  @override
  int get hashCode => Object.hash(bitrate, codec);
}

class AudioEncoderV1ExportParams {
  const AudioEncoderV1ExportParams({
    required this.format,
    this.enableReplayGain,
    this.writeGapless = false,
  });
  final ExportFormat format;
  final bool? enableReplayGain;
  final bool writeGapless;
}

/// Recording-side codec families (netmd.ts CodecFamily).
class CodecFamily {
  static const sps = 'SPS';
  static const spm = 'SPM';
}

/// netmd-js transferCodecToExportCodec: SPS/SPM/PCM record as PCM@1411.
ExportFormat transferCodecToExportCodec(String codec, int bitrate) {
  switch (codec) {
    case CodecFamily.spm:
    case CodecFamily.sps:
    case ExportCodec.pcm:
      return const ExportFormat(1411, ExportCodec.pcm);
    default:
      return ExportFormat(bitrate, codec);
  }
}

class EncoderSupport {
  const EncoderSupport({
    required this.state,
    required this.gapless,
    this.bitrates,
  });
  /// 'perfect' | 'poor' | 'unsupported'.
  final String state;
  final bool gapless;
  final List<int>? bitrates;
}

class EncoderMetadata {
  const EncoderMetadata({
    required this.encoderId,
    required this.userFriendlyName,
    required this.description,
    this.encoderDependencies = const [],
    required this.version,
    this.apiVersion = '1',
  });
  final String encoderId;
  final String userFriendlyName;
  final String description;
  final List<String> encoderDependencies;
  final String version;
  final String apiVersion;
}

/// himd-js HiMDKBPSToFrameSize.
const Map<String, Map<int, int>> kHiMDKbpsToFrameSize = {
  'atrac3': {66: 192, 105: 304, 132: 384},
  'atrac3plus': {
    32: 192,
    48: 280,
    64: 376,
    192: 1120,
    256: 1488,
    352: 2048,
  },
};

class AtracEncoding {
  const AtracEncoding(this.codec, this.bitrate, this.headerLength);
  final String codec; // 'AT3' | 'A3+'
  final int bitrate;
  final int headerLength;
}

int _u16le(Uint8List d, int off) => d[off] | (d[off + 1] << 8);
int _u32le(Uint8List d, int off) =>
    d[off] | (d[off + 1] << 8) | (d[off + 2] << 16) | (d[off + 3] << 24);
bool _ascii(Uint8List d, int off, String s) {
  if (off + s.length > d.length) return false;
  for (var i = 0; i < s.length; i++) {
    if (d[off + i] != s.codeUnitAt(i)) return false;
  }
  return true;
}

/// netmd-js utils getATRACWAVEncoding: ATRAC-in-WAV (RIFF) container.
/// Returns null when not ATRAC-WAV; headerLength = offset of payload.
AtracEncoding? getATRACWAVEncoding(Uint8List fileData) {
  if (fileData.length < 44) return null; // Too short to be a WAV
  if (!_ascii(fileData, 0, 'RIFF')) return null; // Missing header part 1
  if (!_ascii(fileData, 8, 'WAVEfmt ')) return null; // Missing header part 2

  final wavType = _u16le(fileData, 20);
  final channels = _u16le(fileData, 22);
  if ((wavType != 0x270 && wavType != 0xfffe) || channels != 2) return null;

  var headerLength = 12;
  while (headerLength < fileData.length) {
    final chunkType = String.fromCharCodes(fileData.sublist(
        headerLength,
        (headerLength + 4).clamp(0, fileData.length)));
    final chunkSize = _u32le(fileData, headerLength + 4);
    if (chunkType == 'data') {
      headerLength = headerLength + 8;
      break;
    } else {
      headerLength = headerLength + chunkSize + 8;
    }
  }

  final sampleRate = _u32le(fileData, 24);
  final bytesPerFrame = _u16le(fileData, 32) ~/ 2;
  if (sampleRate != 44100) return null;
  switch (bytesPerFrame) {
    case 192:
      return AtracEncoding(ExportCodec.at3, 132, headerLength);
    case 152:
      return AtracEncoding(ExportCodec.at3, 105, headerLength);
    case 96:
      return AtracEncoding(ExportCodec.at3, 66, headerLength);
  }
  for (final entry in kHiMDKbpsToFrameSize['atrac3plus']!.entries) {
    if (entry.value == bytesPerFrame * 2 && channels == 2) {
      return AtracEncoding(ExportCodec.a3plus, entry.key, headerLength);
    }
  }
  return null;
}

/// netmd-js utils getATRACOMAEncoding: OMA (EA3) container.
/// Returns null when not OMA; the string 'ILLEGAL' when OMA but encrypted /
/// unknown / non-44.1k; otherwise the encoding + headerLength.
Object? getATRACOMAEncoding(Uint8List fileData) {
  if (fileData.length < 96) return null; // Too short to be an OMA

  var ea3Offset = 0;
  if (_ascii(fileData, 0, 'ea3')) {
    final tagLength = ((fileData[6] & 0x7f) << 21) |
        ((fileData[7] & 0x7f) << 14) |
        ((fileData[8] & 0x7f) << 7) |
        (fileData[9] & 0x7f);
    ea3Offset = tagLength + 10;
    if ((fileData[5] & 0x10) != 0) ea3Offset += 10;
  }
  final ea3Header =
      fileData.sublist(ea3Offset, (ea3Offset + 96).clamp(0, fileData.length));
  final headerLength = ea3Offset + 96;

  if (!_ascii(ea3Header, 0, 'EA3\x01')) return null; // invalid EA3 header
  if (ea3Header[5] != 96) return null; // invalid EA3 tag size
  final encryptionType = (ea3Header[6] << 8) | ea3Header[7];
  if (encryptionType != 0xffff && encryptionType != 0xff80) {
    return 'ILLEGAL'; // OMA, but encrypted.
  }
  final codecInfo =
      (ea3Header[33] << 16) | (ea3Header[34] << 8) | ea3Header[35];
  final codecType = ea3Header[32];
  if ([3, 4, 5].contains(codecType)) return null; // MP3/LPCM/WMA -> ffmpeg.
  if (codecType != 0 && codecType != 1) return 'ILLEGAL';
  // OMA is known to be ATRAC3.

  const sampleRateTable = [320, 441, 480, 882, 960, 0];
  final sampleRate = sampleRateTable[(codecInfo >> 13) & 7] * 100;
  if (sampleRate != 44100) return 'ILLEGAL';
  final frameSize = (codecInfo & 0x3ff) * 8;
  final jointStereo = (codecInfo >> 17) & 1;

  if (codecType == 0) {
    if (frameSize == 384 && jointStereo == 0) {
      return AtracEncoding(ExportCodec.at3, 132, headerLength);
    }
    if (frameSize == 304 && jointStereo == 0) {
      return AtracEncoding(ExportCodec.at3, 105, headerLength);
    }
    if (frameSize == 192 && jointStereo == 1) {
      return AtracEncoding(ExportCodec.at3, 66, headerLength);
    }
    return 'ILLEGAL';
  }
  for (final entry in kHiMDKbpsToFrameSize['atrac3plus']!.entries) {
    if (entry.value == frameSize + 8 && jointStereo == 0) {
      return AtracEncoding(ExportCodec.a3plus, entry.key, headerLength);
    }
  }
  return 'ILLEGAL';
}