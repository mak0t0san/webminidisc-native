// DES helpers mirroring crypto-js usage in netmd-js (no-padding ECB/CBC).

import 'dart:typed_data';

import 'package:pointycastle/export.dart';

// pointycastle v4 has no single-DES engine; DESedeEngine with a 16-byte
// key (K1==K2) is exactly single DES.
Uint8List _doubled(Uint8List key8) =>
    Uint8List.fromList([...key8, ...key8]);

Uint8List desEcb(Uint8List key, Uint8List data, {required bool forEncryption}) {
  final cipher = ECBBlockCipher(DESedeEngine())
    ..init(forEncryption, KeyParameter(_doubled(key)));
  return cipher.process(data);
}

Uint8List desCbc(Uint8List key, Uint8List iv, Uint8List data,
    {required bool forEncryption}) {
  final cipher = CBCBlockCipher(DESedeEngine())
    ..init(forEncryption, ParametersWithIV(KeyParameter(_doubled(key)), iv));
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