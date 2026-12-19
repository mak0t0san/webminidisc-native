// Port-parity tests for the netmd-js layers (query format, SJIS, utils).

import 'dart:typed_data';

import 'package:webminidisc_native/netmd/des.dart';
import 'package:webminidisc_native/netmd/ekb.dart';
import 'package:webminidisc_native/netmd/enums.dart';
import 'package:webminidisc_native/netmd/md_track.dart';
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

  group('des (crypto-js parity vectors)', () {
    final root = Uint8List.fromList(const [
      0x12, 0x34, 0x56, 0x78, 0x9a, 0xbc, 0xde, 0xf0,
      0x0f, 0xed, 0xcb, 0xa9, 0x87, 0x65, 0x43, 0x21,
    ]);
    final kek = Uint8List.fromList(
        const [0x14, 0xe3, 0x83, 0x4e, 0xe2, 0xd3, 0xcc, 0xa5]);
    String hexOf(Uint8List b) =>
        b.map((n) => n.toRadixString(16).padLeft(2, '0')).join();

    test('commitTrack auth: DES-ECB zeros8 with 16-byte key', () {
      final out = desEcb(root, Uint8List(8), forEncryption: true);
      expect(hexOf(out), '948a43f98a834f7efdf2e174492922f8');
    });

    test('setupDownload: DES-CBC 32 bytes with 16-byte key', () {
      final msg =
          Uint8List.fromList([for (var i = 0; i < 32; i++) (i * 7 + 3) & 0xff]);
      final out = desCbc(root, Uint8List(8), msg, forEncryption: true);
      expect(out.length, 40); // PKCS7
      expect(hexOf(out),
          'cbf522d69c34dc0d7dabec9d25b9f59ef96cc0063cad64decd7a8747825'
          '1dc274b803c1d752977da');
    });

    test('MDTrack key derivation: full-block ECB decrypt', () {
      final rawKey =
          Uint8List.fromList([for (var i = 0; i < 8; i++) 0xa0 + i]);
      final out = desEcb(kek, rawKey, forEncryption: false, pkcs7: false);
      expect(hexOf(out), '5c74316558b16517');
    });

    test('packet encryption: DES-CBC 24 bytes', () {
      final rawKey =
          Uint8List.fromList([for (var i = 0; i < 8; i++) 0xa0 + i]);
      final chunk =
          Uint8List.fromList([for (var i = 0; i < 24; i++) (i * 11) & 0xff]);
      final out = desCbc(rawKey, Uint8List(8), chunk, forEncryption: true);
      expect(out.length, 32); // PKCS7
      expect(hexOf(out),
          '2072709002433b9389790dff4d14281d78367d3c3f5757b3991f3f6a4416d853');
    });
  });

  group('md_track', () {
    test('retailmac vector (EKBOpenSource root, sequential nonce)', () {
      final root = Uint8List.fromList(const [
        0x12, 0x34, 0x56, 0x78, 0x9a, 0xbc, 0xde, 0xf0,
        0x0f, 0xed, 0xcb, 0xa9, 0x87, 0x65, 0x43, 0x21,
      ]);
      final nonce = Uint8List.fromList([for (var i = 0; i < 16; i++) i]);
      expect(retailmac(root, nonce), '4eaf5da7593ae4d6');
    });

    test('MDTrack sizes round to frames', () {
      final trk = MDTrack('t', Wireformat.pcm.value, Uint8List(100), 0x100000);
      expect(trk.getFrameSize(), kFrameSize[Wireformat.pcm.value]);
      expect(trk.getTotalSize(), 2048);
      expect(trk.getFrameCount(), 1);
      expect(trk.getContentID().length, 20);
      expect(trk.getKEK().length, 8);
    });

    test('getPacketIterator chunks: first packet 24 bytes smaller', () async {
      final data = Uint8List(0x100000 + 100); // pads to 2 frames
      final trk = MDTrack('t', Wireformat.pcm.value, data, 0x100000);
      final packets = await trk.getPacketIterator().toList();
      expect(packets.length, 2);
      expect(packets[0].key.length, 8);
      expect(packets[0].iv.length, 8);
      expect(packets[0].data.length, 0x100000 - 24);
      final padded =
          ((data.length + trk.getFrameSize() - 1) ~/ trk.getFrameSize()) *
              trk.getFrameSize();
      expect(packets[1].data.length, padded - (0x100000 - 24));
      expect(
          packets[1].iv,
          packets[0].data
              .sublist(packets[0].data.length - 8));
    });
  });

  group('ekb', () {
    test('corrupted-deck EKB matches Sony JB980-class decks', () {
      final allFF = Uint8List.fromList(List.filled(24, 0xFF));
      expect(getEKBForDevice(allFF, 0x054c, 0x0081).getEKBID(), 0x13371337);
      expect(getEKBForDevice(allFF, 0x054c, 0x00ca).getEKBID(), 0x26422642);
      expect(getEKBForDevice(Uint8List(24), 0x04dd, 0x0001).getEKBID(),
          0x26422642);
    });
  });
}