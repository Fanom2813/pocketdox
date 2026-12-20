// Ported from: tools/security/crypto.go
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as c;

/// Creates a base64 encoded sha256 challenge string derived from [code],
/// without padding (RFC 7636).
String s256Challenge(String code) =>
    rawUrlEncode(c.sha256.convert(utf8.encode(code)).bytes);

/// The base64url text of [bytes] without padding (Go's `RawURLEncoding`).
String rawUrlEncode(List<int> bytes) {
  final String s = base64Url.encode(bytes);
  int end = s.length;
  while (end > 0 && s.codeUnitAt(end - 1) == 0x3d) {
    end--;
  }
  return end == s.length ? s : s.substring(0, end);
}

/// The md5 hash of [text], in hex.
String md5(String text) => c.md5.convert(utf8.encode(text)).toString();

/// The sha256 hash of [text], in hex.
String sha256(String text) => c.sha256.convert(utf8.encode(text)).toString();

/// The sha512 hash of [text], in hex.
String sha512(String text) => c.sha512.convert(utf8.encode(text)).toString();

/// The HMAC hash of [text] with sha256, in hex.
String hs256(String text, String secret) =>
    c.Hmac(c.sha256, utf8.encode(secret)).convert(utf8.encode(text)).toString();

/// The HMAC hash of [text] with sha512, in hex.
String hs512(String text, String secret) =>
    c.Hmac(c.sha512, utf8.encode(secret)).convert(utf8.encode(text)).toString();

/// Compares two hash strings without leaking timing information.
bool equal(String hash1, String hash2) =>
    equalBytes(utf8.encode(hash1), utf8.encode(hash2));

/// Compares two byte lists without leaking timing information
/// (Go's `subtle.ConstantTimeCompare`).
bool equalBytes(Uint8List a, Uint8List b) {
  if (a.length != b.length) return false;
  int diff = 0;
  for (int i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}
