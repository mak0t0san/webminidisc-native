// Port-parity tests for the netmd-js layers (query format, SJIS, utils).

import 'dart:typed_data';

import 'package:webminidisc_native/netmd/query_format.dart';
import 'package:webminidisc_native/netmd/sjis.dart';
import 'package:webminidisc_native/netmd/utils.dart';
import 'package:test/test.dart';

void main() {
  group('query_format', () {
    test('formatQuery encodes hex literals and %w/%b', () {
      final out = formatQuery('1806 %w %b', [0x0102, 0x03]);
      expect(out, Uint8List.fromList([0x18, 0x06, 0x01, 0x02, 0x03]));
    });

    test('formatQuery round-trips through scanQuery', () {
      final query = formatQuery('1809 8001 %w %b %x', [
        0x8802,
        0x40,
        Uint8List.fromList([1, 2, 3]),
      ]);
      final res = scanQuery(query, '1809 8001 %w %b %x');
      expect(res[0], 0x8802);
      expect(res[1], 0x40);
      expect(res[2], Uint8List.fromList([1, 2, 3]));
    });

    test('endianness override', () {
      final out = formatQuery('%<w', [0x0102]);
      expect(out, Uint8List.fromList([0x02, 0x01]));
      final outBe = formatQuery('%>w', [0x0102]);
      expect(outBe, Uint8List.fromList([0x01, 0x02]));
    });

    test('BCD', () {
      final out = formatQuery('%B%B', [1, 2]);
      expect(out, Uint8List.fromList([0x01, 0x02]));
      // netmd-js %W always pushes the high byte (0 for small values).
      final outW = formatQuery('%W', [12]);
      expect(outW, Uint8List.fromList([0x00, 0x12]));
      expect(bcd2int(0x12), 12);
      expect(int2bcd(34), 0x34);
    });

    test('scan mismatch throws', () {
      expect(
          () => scanQuery([0x18, 0x07], '1806'),
          throwsA(isA<FormatException>()));
    });

    test('scan %? skips and %# consumes rest', () {
      final query = Uint8List.fromList([0xAA, 0x01, 0x02, 0x03]);
      final res = scanQuery(query, '%? %w %#');
      expect(res[0], 0x0102);
      expect(res[1], Uint8List.fromList([0x03]));
    });
  });

  group('sjis', () {
    test('kanji round-trip', () {
      expect(encodeToSJIS('あ'), Uint8List.fromList([0x82, 0xA0]));
      expect(decodeFromSJIS([0x82, 0xA0]), 'あ');
    });

    test('halfwidth katakana encode (FF61..FF9F -> -FEC0)', () {
      expect(encodeToSJIS('ｱ'), Uint8List.fromList([0xB1]));
    });

    test('ascii passthrough', () {
      expect(encodeToSJIS('A'), Uint8List.fromList([0x41]));
      expect(getLengthAfterEncodingToSJIS('ABあ'), 4);
    });
  });

  group('utils', () {
    test('timeToFrames / formatTimeFromFrames', () {
      expect(timeToFrames([0, 1, 0, 0]), 512 * 60);
      expect(formatTimeFromFrames(512 * 60, frames: false), '00:01:00');
      expect(formatTimeFromFrames(512 * 60 + 7), '00:01:00+007');
    });

    test('halfWidthToFullWidthRange', () {
      expect(halfWidthToFullWidthRange('1-3'), '１－３');
    });

    test('sanitizeFullWidthTitle round-trips SJIS-able text', () {
      expect(sanitizeFullWidthTitle('あ'), 'あ');
      expect(sanitizeFullWidthTitle('A'), 'Ａ');
    });

    test('sanitizeHalfWidthTitle maps fullwidth kana', () {
      expect(sanitizeHalfWidthTitle('ｱ'), 'ｱ');
      expect(sanitizeHalfWidthTitle('Ａ'), 'A');
    });
  });
}