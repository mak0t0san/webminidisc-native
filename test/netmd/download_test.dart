import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:webminidisc_native/audio/encoder_api.dart';
import 'package:webminidisc_native/netmd/enums.dart';
import 'package:webminidisc_native/netmd/utils.dart';

int _le32(Uint8List d, int off) =>
    d[off] | (d[off + 1] << 8) | (d[off + 2] << 16) | (d[off + 3] << 24);
int _le16(Uint8List d, int off) => d[off] | (d[off + 1] << 8);

void main() {
  group('createAeaHeader', () {
    test('layout + padding', () {
      final h = createAeaHeader(
          name: 'Track One', channels: 2, soundgroups: 165);
      expect(h.length, 2048);
      expect(_le32(h, 0), 2048); // meta size
      expect(utf8.decode(h.sublist(4, 13)), 'Track One');
      expect(h.sublist(13, 260).every((b) => b == 0), isTrue);
      expect(_le32(h, 260), 165); // soundgroups
      expect(h[264], 2); // channels
      expect(h[265], 0);
      expect(h.sublist(266, 298).every((b) => b == 0), isTrue); // flags
      expect(_le32(h, 298), 0);
      expect(_le32(h, 302), 0); // encrypted
      expect(_le32(h, 306), 0); // groupstart
      expect(h.sublist(310).every((b) => b == 0), isTrue);
    });
    test('mono + encrypted + groupstart', () {
      final h = createAeaHeader(
          channels: 1, encrypted: 1, groupstart: 7, flags: [1, 2, 3, 4, 5, 6, 7, 8]);
      expect(h[264], 1);
      expect(_le32(h, 302), 1);
      expect(_le32(h, 306), 7);
      expect(_le32(h, 266), 1);
      expect(_le32(h, 294), 8);
    });
  });

  group('createWavHeader', () {
    test('lp2: 60 bytes, round-trips through getATRACWAVEncoding', () {
      const n = 33792;
      final h = createWavHeader(DiscFormat.lp2.value, n);
      expect(h.length, 60);
      expect(String.fromCharCodes(h.sublist(0, 4)), 'RIFF');
      expect(_le32(h, 4), n + 60);
      expect(String.fromCharCodes(h.sublist(8, 16)), 'WAVEfmt ');
      expect(_le32(h, 16), 32);
      expect(_le16(h, 20), 0x270);
      expect(_le16(h, 22), 2);
      expect(_le32(h, 24), 44100);
      expect(_le32(h, 28), (192 * 44100 / 512).toInt());
      expect(_le16(h, 32), 384); // blockAlign
      expect(String.fromCharCodes(h.sublist(52, 56)), 'data');
      expect(_le32(h, 56), n);

      final full = concatUint8Lists([h, Uint8List(n)]);
      final enc = getATRACWAVEncoding(full)!;
      expect(enc.codec, 'AT3');
      expect(enc.bitrate, 132);
      expect(enc.headerLength, 60);
    });
    test('lp4: joint stereo, round-trips as AT3@66', () {
      const n = 16896;
      final h = createWavHeader(DiscFormat.lp4.value, n);
      expect(_le16(h, 32), 192); // blockAlign
      final full = concatUint8Lists([h, Uint8List(n)]);
      final enc = getATRACWAVEncoding(full)!;
      expect(enc.codec, 'AT3');
      expect(enc.bitrate, 66);
      expect(enc.headerLength, 60);
    });
    test('sp format throws', () {
      expect(() => createWavHeader(DiscFormat.spStereo.value, 100),
          throwsA(isA<ArgumentError>()));
    });
  });
}