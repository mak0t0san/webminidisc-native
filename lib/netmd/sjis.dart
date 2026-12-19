// Shift-JIS codec byte-exact with webminidisc's jconv (via generated tables).
//
// jconv rules (mirrored exactly, quirks included):
//   encode: cp < 0x80            -> 1 byte cp
//           0xFF61..0xFF9F       -> 1 byte (cp - 0xFEC0)  (halfwidth katakana)
//           else                 -> 2 bytes BE, table lookup, fallback 128
//   decode: b < 0x80             -> cp = b
//           0xA0..0xDF           -> cp = b + 0xFEC0  (note: off-by-one low end)
//           else                 -> cp = table[(b << 8) | next], fallback 0xFFFD

import 'dart:typed_data';

import 'sjis_tables.dart';

const int kUnknownCodePoint = 0xFFFD;

Uint8List encodeToSJIS(String input) {
  final out = Uint8List(input.length * 2);
  var offset = 0;
  for (final unicode in input.runes) {
    if (unicode < 0x80) {
      out[offset++] = unicode;
    } else if (0xFF61 <= unicode && unicode <= 0xFF9F) {
      out[offset++] = unicode - 0xFEC0;
    } else {
      final code = unicodeToSjisCode[unicode] ?? sjisFallbackCode;
      out[offset++] = code >> 8;
      out[offset++] = code & 0xFF;
    }
  }
  return Uint8List.sublistView(out, 0, offset);
}

String decodeFromSJIS(List<int> bytes) {
  final sb = StringBuffer();
  var i = 0;
  while (i < bytes.length) {
    final buf1 = bytes[i++];
    int unicode;
    if (buf1 < 0x80) {
      unicode = buf1;
    } else if (0xA0 <= buf1 && buf1 <= 0xDF) {
      unicode = buf1 + 0xFEC0;
    } else {
      final code = (buf1 << 8) + (i < bytes.length ? bytes[i++] : 0);
      unicode = sjisCodeToUnicode[code] ?? kUnknownCodePoint;
    }
    sb.writeCharCode(unicode);
  }
  return sb.toString();
}

int getLengthAfterEncodingToSJIS(String input) =>
    encodeToSJIS(input).length;