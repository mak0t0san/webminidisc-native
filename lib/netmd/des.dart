// DES/3DES helpers with crypto-js semantics, verified against
// crypto-js-wasm + OpenSSL vectors (2026-12-19):
// - crypto-js DES uses the FIRST 8 BYTES when the key material is longer
//   (16-byte session keys behave as single DES of key[0:8]).
// - Encrypt pads PKCS7 (crypto-js default).
// - Decrypt unpads crypto-js style: the last byte is subtracted verbatim
//   (0x00 keeps the full plaintext — pointycastle's validating PKCS7 and
//   last-block drop don't match, so decrypt is done manually).
// - TripleDES with a 16-byte key = 2-key EDE (K1,K2,K1) — pass as-is;
//   pointycastle DESedeEngine with 16 bytes is exactly that.

import 'dart:typed_data';

import 'package:pointycastle/export.dart';

Uint8List _doubled(Uint8List key8) =>
    Uint8List.fromList([...key8, ...key8]);

/// Single DES key: first 8 bytes doubled => DESedeEngine K1==K2.
Uint8List _desKey(Uint8List key) => _doubled(key.sublist(0, 8));

/// Raw multi-block decryption through a block cipher (no padding).
Uint8List _rawDecrypt(BlockCipher cipher, Uint8List data) {
  final out = Uint8List((data.length ~/ 8) * 8);
  for (var off = 0; off + 8 <= data.length; off += 8) {
    cipher.processBlock(data, off, out, off);
  }
  return out;
}

/// crypto-js Pkcs7 unpad: last byte subtracted verbatim (0 keeps all);
/// negative sigBytes (n > length) yields an empty buffer, like
/// crypto-js WordArray + toString(Utf8).
Uint8List _cryptoJsUnpad(Uint8List data) {
  final n = data[data.length - 1];
  if (n == 0) return data;
  if (n > data.length) return Uint8List(0);
  return data.sublist(0, data.length - n);
}

Uint8List desEcb(Uint8List key, Uint8List data,
    {required bool forEncryption, bool pkcs7 = true}) {
  final engine = DESedeEngine();
  if (!pkcs7) {
    // Full-block behavior (MDTrack key derivation: sigBytes = 8).
    engine.init(forEncryption, KeyParameter(_desKey(key)));
    final out = Uint8List(data.length);
    for (var off = 0; off + 8 <= data.length; off += 8) {
      engine.processBlock(data, off, out, off);
    }
    return out;
  }
  if (!forEncryption) {
    engine.init(false, KeyParameter(_desKey(key)));
    return _cryptoJsUnpad(_rawDecrypt(engine, data));
  }
  final cipher = PaddedBlockCipherImpl(PKCS7Padding(), engine);
  cipher.init(
      true, PaddedBlockCipherParameters(KeyParameter(_desKey(key)), null));
  return cipher.process(data);
}

Uint8List desCbc(Uint8List key, Uint8List iv, Uint8List data,
    {required bool forEncryption, bool pkcs7 = true}) {
  final cbc = CBCBlockCipher(DESedeEngine());
  if (!pkcs7) {
    cbc.init(forEncryption, ParametersWithIV(KeyParameter(_desKey(key)), iv));
    final out = Uint8List(data.length);
    for (var off = 0; off + 8 <= data.length; off += 8) {
      cbc.processBlock(data, off, out, off);
    }
    return out;
  }
  if (!forEncryption) {
    cbc.init(false, ParametersWithIV(KeyParameter(_desKey(key)), iv));
    return _cryptoJsUnpad(_rawDecrypt(cbc, data));
  }
  final cipher = PaddedBlockCipherImpl(PKCS7Padding(), cbc);
  cipher.init(true,
      PaddedBlockCipherParameters(ParametersWithIV(KeyParameter(_desKey(key)), iv), null));
  return cipher.process(data);
}

/// 2-key 3DES-CBC (crypto-js TripleDES with 16-byte key).
Uint8List tdesCbc(Uint8List key16, Uint8List iv, Uint8List data,
    {required bool forEncryption}) {
  final cipher =
      PaddedBlockCipherImpl(PKCS7Padding(), CBCBlockCipher(DESedeEngine()));
  cipher.init(
      forEncryption,
      PaddedBlockCipherParameters(ParametersWithIV(KeyParameter(key16), iv),
          null));
  return cipher.process(data);
}

/// crypto-js `enc.Hex.parse` equivalent for session keys.
Uint8List hexToBytes(String hex) {
  final out = Uint8List(hex.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    out[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return out;
}