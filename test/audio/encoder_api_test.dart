import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:webminidisc_native/audio/encoder_api.dart';

Uint8List _le16(int v) =>
    (Uint8List(2)..buffer.asByteData().setInt16(0, v, Endian.little));
Uint8List _le32(int v) =>
    (Uint8List(4)..buffer.asByteData().setInt32(0, v, Endian.little));

/// Minimal RIFF/WAVE header with an extra chunk before `data` so the
/// chunk-scan path is exercised. frameField = bytesPerFrame * 2.
Uint8List _atrackWav({required int frameField, required int wavType}) {
  final b = BytesBuilder();
  b.add('RIFF'.codeUnits);
  b.add(_le32(0)); // file size (unused by parser)
  b.add('WAVE'.codeUnits);
  b.add('fmt '.codeUnits);
  b.add(_le32(16));
  b.add(_le16(wavType));
  b.add(_le16(2)); // channels
  b.add(_le32(44100));
  b.add(_le32(0));
  b.add(_le16(frameField));
  b.add(_le16(0));
  b.add('LIST'.codeUnits); // pre-data chunk: skipped by the scan
  b.add(_le32(4));
  b.add('junk'.codeUnits);
  b.add('data'.codeUnits);
  b.add(_le32(6));
  b.add('PAYLOAD'.codeUnits);
  return b.toBytes();
}

/// Minimal EA3/OMA header: 'ea3' magic + tag, then 96-byte EA3 header.
/// codecInfo layout per getATRACOMAEncoding.
Uint8List _oma({
  required int codecType,
  required int frameSize,
  int jointStereo = 0,
  int sampleRateIndex = 1, // 441 = 44100
  bool withTag = true,
}) {
  final ea3 = Uint8List(96);
  ea3[0] = 0x45; // 'E'
  ea3[1] = 0x41; // 'A'
  ea3[2] = 0x33; // '3'
  ea3[3] = 0x01;
  ea3[5] = 96; // tag size
  ea3[6] = 0xff; // encryption 0xffff
  ea3[7] = 0xff;
  ea3[32] = codecType;
  final codecInfo = (sampleRateIndex << 13) | (jointStereo << 17) |
      ((frameSize ~/ 8) & 0x3ff);
  ea3[33] = (codecInfo >> 16) & 0xff;
  ea3[34] = (codecInfo >> 8) & 0xff;
  ea3[35] = codecInfo & 0xff;
  if (!withTag) return Uint8List.fromList(ea3);
  // 10-byte tag section with tagLength = 0: parser computes
  // ea3Offset = tagLength + 10 = 10, so the EA3 header follows the tag.
  final tag = Uint8List(10)
    ..[0] = 0x65 // 'e'
    ..[1] = 0x61 // 'a'
    ..[2] = 0x33; // '3'
  final out = BytesBuilder()
    ..add(tag)
    ..add(ea3);
  return out.toBytes();
}

void main() {
  group('getATRACWAVEncoding', () {
    test('AT3@132 (frame 384)', () {
      final enc = getATRACWAVEncoding(_atrackWav(frameField: 384, wavType: 0x270))!;
      expect(enc.codec, 'AT3');
      expect(enc.bitrate, 132);
      // 12 (RIFF) + 8+16 (fmt) + 8+4 (LIST) + 8 (data hdr) = 56
      expect(enc.headerLength, 56);
    });
    test('AT3@105 (frame 304) and AT3@66 (frame 192)', () {
      expect(getATRACWAVEncoding(_atrackWav(frameField: 304, wavType: 0x270))!.bitrate, 105);
      expect(getATRACWAVEncoding(_atrackWav(frameField: 192, wavType: 0x270))!.bitrate, 66);
    });
    test('A3+@64 (frame 376)', () {
      final enc = getATRACWAVEncoding(_atrackWav(frameField: 376, wavType: 0xfffe))!;
      expect(enc.codec, 'A3+');
      expect(enc.bitrate, 64);
    });
    test('rejects non-ATRAC wav / short data', () {
      expect(getATRACWAVEncoding(_atrackWav(frameField: 44, wavType: 1)), isNull);
      expect(getATRACWAVEncoding(Uint8List(10)), isNull);
    });
  });

  group('getATRACOMAEncoding', () {
    test('AT3@132 no tag', () {
      final r = getATRACOMAEncoding(
          _oma(codecType: 0, frameSize: 384, withTag: false))!;
      expect((r as AtracEncoding).codec, 'AT3');
      expect(r.bitrate, 132);
      expect(r.headerLength, 96);
    });
    test('AT3@66 joint stereo', () {
      final r = getATRACOMAEncoding(
          _oma(codecType: 0, frameSize: 192, jointStereo: 1))! as AtracEncoding;
      expect(r.bitrate, 66);
    });
    test('A3+@352 with ea3 tag', () {
      final r = getATRACOMAEncoding(
          _oma(codecType: 1, frameSize: 2040))! as AtracEncoding;
      expect(r.codec, 'A3+');
      expect(r.bitrate, 352);
      expect(r.headerLength, 106); // tag(10) + 96
    });
    test('encrypted -> ILLEGAL', () {
      final b = _oma(codecType: 0, frameSize: 384);
      b[10 + 6] = 0x00; // encryptionType != 0xffff/0xff80
      expect(getATRACOMAEncoding(b), 'ILLEGAL');
    });
    test('MP3 codecType -> null (ffmpeg)', () {
      expect(getATRACOMAEncoding(_oma(codecType: 3, frameSize: 384)), isNull);
    });
  });

  group('transferCodecToExportCodec', () {
    test('SPS/SPM -> PCM@1411', () {
      expect(transferCodecToExportCodec('SPS', 292),
          const ExportFormat(1411, 'PCM'));
      expect(transferCodecToExportCodec('SPM', 146),
          const ExportFormat(1411, 'PCM'));
    });
    test('AT3/A3+ pass through', () {
      expect(transferCodecToExportCodec('AT3', 132),
          const ExportFormat(132, 'AT3'));
      expect(transferCodecToExportCodec('A3+', 352),
          const ExportFormat(352, 'A3+'));
    });
  });
}