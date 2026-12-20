// Partial port of: tools/security/encrypt.go (missing: 16 and 24 byte keys. The native AES of Dox is AES-256, and PocketBase asks for 32 characters)
import 'dart:convert';
import 'dart:typed_data';

import 'package:dox_http_native/dox_http_native.dart' show AesGcm;

final Uint8List _noAad = Uint8List(0);

Uint8List _key(String key) {
  final Uint8List bytes = utf8.encode(key);
  if (bytes.length != AesGcm.keyLength) {
    throw FormatException('crypto/aes: invalid key size ${bytes.length}');
  }
  return bytes;
}

/// Encrypts [data] with [key] (must be a valid 32 char AES key).
///
/// This method uses the AES-256-GCM block cypher mode. The result is
/// base64(nonce + ciphertext + tag), the same layout as in Go.
String encrypt(List<int> data, String key) => base64.encode(
  AesGcm.seal(
    _key(key),
    data is Uint8List ? data : Uint8List.fromList(data),
    _noAad,
  ),
);

/// Decrypts encrypted text with [key] (must be a valid 32 chars AES key).
///
/// This method uses the AES-256-GCM block cypher mode.
Uint8List decrypt(String cipherText, String key) {
  final Uint8List k = _key(key);
  final Uint8List? plain = AesGcm.open(k, base64.decode(cipherText), _noAad);
  if (plain == null) {
    throw const FormatException('cipher: message authentication failed');
  }
  return plain;
}
