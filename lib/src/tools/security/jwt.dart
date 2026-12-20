// Ported from: tools/security/jwt.go
// The parts of github.com/golang-jwt/jwt/v5 that PocketBase uses are in this file
// (the public key algorithms are in jwt_keys.dart).
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as c;

import 'crypto.dart';

/// Why a token was refused. [message] has the texts of golang-jwt.
class JWTException implements Exception {
  const JWTException(this.message, [this.claims = const <String, dynamic>{}]);

  static const String malformed = 'token is malformed';
  static const String unverifiable = 'token is unverifiable';
  static const String signatureInvalid = 'token signature is invalid';
  static const String invalidClaims = 'token has invalid claims';
  static const String requiredClaimMissing = 'token is missing required claim';
  static const String expired = 'token is expired';
  static const String usedBeforeIssued = 'token used before issued';
  static const String notValidYet = 'token is not valid yet';
  static const String invalidAudience = 'token has invalid audience';
  static const String invalidIssuer = 'token has invalid issuer';
  static const String invalidType = 'invalid type for claim';

  final String message;

  /// The claims that could be read, also when they are not valid (like expired).
  final Map<String, dynamic> claims;

  @override
  String toString() => message;
}

final Converter<List<int>, Object?> _jsonDecoder = const Utf8Decoder(
  allowMalformed: true,
).fuse(const JsonDecoder());

/// The header of every token that PocketBase signs itself:
/// `{"alg":"HS256","typ":"JWT"}`.
const String _hs256Header = 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9';
const Map<String, dynamic> _hs256HeaderMap = <String, dynamic>{
  'alg': 'HS256',
  'typ': 'JWT',
};

/// A parsed token whose signature is not checked yet.
///
/// Auth checks need the claims first, to find the record whose secret signs the
/// token. [decode] once and then call [validate] and [verify], so the same
/// token is not decoded twice.
class JWT {
  JWT._(this._raw, this._signed, this.header, this.claims, this.signature);

  /// Reads a token. Throws a [JWTException] when it is malformed.
  factory JWT.decode(String token) {
    final int dot1 = token.indexOf('.');
    final int dot2 = dot1 < 0 ? -1 : token.indexOf('.', dot1 + 1);
    if (dot2 < 0 || token.indexOf('.', dot2 + 1) >= 0) {
      throw const JWTException(
        '${JWTException.malformed}: token contains an invalid number of segments',
      );
    }

    final Map<String, dynamic> header =
        dot1 == _hs256Header.length && token.startsWith(_hs256Header)
        ? _hs256HeaderMap
        : _decodeMap(token, 0, dot1, 'header');
    final Map<String, dynamic> claims = _decodeMap(
      token,
      dot1 + 1,
      dot2,
      'claim',
    );

    final Object? alg = header['alg'];
    if (alg is! String) {
      throw JWTException(
        '${JWTException.unverifiable}: signing method (alg) is unspecified',
        claims,
      );
    }
    if (!_methods.contains(alg)) {
      throw JWTException(
        '${JWTException.unverifiable}: signing method (alg) is unavailable',
        claims,
      );
    }

    final Uint8List? signature = _decodeSegment(token, dot2 + 1, token.length);
    if (signature == null) {
      throw JWTException(
        '${JWTException.malformed}: could not base64 decode signature',
        claims,
      );
    }
    return JWT._(token, dot2, header, claims, signature);
  }

  static const Set<String> _methods = <String>{
    'HS256', 'HS384', 'HS512', 'RS256', 'RS384', 'RS512', 'PS256', 'PS384', //
    'PS512', 'ES256', 'ES384', 'ES512', 'EdDSA', 'none',
  };

  final String _raw;
  final int _signed;
  final Map<String, dynamic> header;
  final Map<String, dynamic> claims;
  final Uint8List signature;

  String get alg => header['alg'] as String;

  /// The bytes the signature is made of (`header.claims`).
  Uint8List get signedBytes {
    final Uint8List out = Uint8List(_signed);
    for (int i = 0; i < _signed; i++) {
      out[i] = _raw.codeUnitAt(i);
    }
    return out;
  }

  /// Checks the exp, iat and nbf claims, like [parseUnverifiedJWT].
  void validate() => validateJWTClaims(claims, verifyIat: true);

  /// Checks the HS256 signature with [key] and the exp and nbf claims,
  /// like [parseJWT].
  void verify(String key) {
    if (alg != 'HS256') {
      throw JWTException(
        '${JWTException.signatureInvalid}: signing method $alg is invalid',
      );
    }
    final List<int> want = c.Hmac(
      c.sha256,
      utf8.encode(key),
    ).convert(signedBytes).bytes;
    if (!equalBytes(signature, want is Uint8List ? want : Uint8List.fromList(want))) {
      throw const JWTException(
        '${JWTException.signatureInvalid}: signature is invalid',
      );
    }
    validateSignedClaims();
  }

  /// Checks exp and nbf with the error text of a verified token.
  void validateSignedClaims() {
    try {
      validateJWTClaims(claims);
    } on JWTException catch (e) {
      throw JWTException('${JWTException.invalidClaims}: ${e.message}', claims);
    }
  }
}

Map<String, dynamic> _decodeMap(String s, int start, int end, String part) {
  final Uint8List? bytes = _decodeSegment(s, start, end);
  if (bytes == null) {
    throw JWTException(
      '${JWTException.malformed}: could not base64 decode $part',
    );
  }
  Object? value;
  try {
    value = _jsonDecoder.convert(bytes);
  } on FormatException catch (e) {
    throw JWTException(
      '${JWTException.malformed}: could not JSON decode $part: ${e.message}',
    );
  }
  if (value is Map<String, dynamic>) return value;
  if (value == null) return <String, dynamic>{};
  throw JWTException(
    '${JWTException.malformed}: could not JSON decode $part: '
    'json: cannot unmarshal into Go value of type map[string]interface {}',
  );
}

final Uint8List _base64Table = _makeTable();

Uint8List _makeTable() {
  final Uint8List t = Uint8List(128)..fillRange(0, 128, 0xff);
  const String chars =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';
  for (int i = 0; i < 64; i++) {
    t[chars.codeUnitAt(i)] = i;
  }
  return t;
}

/// Go's `base64.RawURLEncoding.DecodeString` of a part of [s], without
/// making a substring. Null when the part is not valid.
Uint8List? _decodeSegment(String s, int start, int end) {
  final int n = end - start;
  final Uint8List out = Uint8List(n * 3 ~/ 4);
  final Uint8List table = _base64Table;
  int bits = 0, count = 0, o = 0, skipped = 0;
  for (int i = start; i < end; i++) {
    final int ch = s.codeUnitAt(i);
    final int v = ch < 128 ? table[ch] : 0xff;
    if (v == 0xff) {
      if (ch == 0x0a || ch == 0x0d) {
        skipped++; // ignored by Go too
        continue;
      }
      return null;
    }
    bits = (bits << 6 | v) & 0xffffff;
    if (++count == 4) {
      out[o++] = bits >> 16;
      out[o++] = bits >> 8 & 0xff;
      out[o++] = bits & 0xff;
      count = 0;
    }
  }
  if (count == 1) return null;
  if (count >= 2) {
    bits <<= 6 * (4 - count);
    out[o++] = bits >> 16 & 0xff;
    if (count == 3) out[o++] = bits >> 8 & 0xff;
  }
  return skipped == 0 && o == out.length ? out : Uint8List.sublistView(out, 0, o);
}

/// Go's `jwt.Validator`: checks the registered claims and throws one
/// [JWTException] with all problems. exp, iat and nbf are optional by default,
/// but when they are there they must be numbers.
void validateJWTClaims(
  Map<String, dynamic> claims, {
  bool verifyIat = false,
  bool requireExp = false,
  Duration leeway = Duration.zero,
  List<String> audience = const <String>[],
  String issuer = '',
}) {
  List<String>? errors;
  final int now = DateTime.now().microsecondsSinceEpoch;

  num? date(String key) {
    final Object? v = claims[key];
    if (v == null && !claims.containsKey(key)) return null;
    // a zero date counts as missing; fractions of a second are dropped
    if (v is int) return v == 0 ? null : v * 1000000;
    if (v is double) return v == 0 ? null : v.truncateToDouble() * 1000000;
    (errors ??= <String>[]).add('${JWTException.invalidType}: $key is invalid');
    return null;
  }

  void missing(String key) => (errors ??= <String>[]).add(
    '${JWTException.requiredClaimMissing}: $key claim is required',
  );

  final int before = errors?.length ?? 0;
  final num? exp = date('exp');
  if (exp == null) {
    if (requireExp && (errors?.length ?? 0) == before) missing('exp');
  } else if (now >= exp + leeway.inMicroseconds) {
    (errors ??= <String>[]).add(JWTException.expired);
  }

  final num? nbf = date('nbf');
  if (nbf != null && now < nbf - leeway.inMicroseconds) {
    (errors ??= <String>[]).add(JWTException.notValidYet);
  }

  if (verifyIat) {
    final num? iat = date('iat');
    if (iat != null && now < iat - leeway.inMicroseconds) {
      (errors ??= <String>[]).add(JWTException.usedBeforeIssued);
    }
  }

  if (audience.isNotEmpty) {
    final Object? raw = claims['aud'];
    final List<Object?> aud = raw is String
        ? <Object?>[raw]
        : raw is List
        ? raw
        : const <Object?>[];
    if (aud.any((Object? a) => a is! String)) {
      (errors ??= <String>[]).add('${JWTException.invalidType}: aud is invalid');
    } else if (aud.isEmpty || (aud.length == 1 && aud.first == '')) {
      missing('aud');
    } else if (!aud.any(audience.contains)) {
      (errors ??= <String>[]).add(JWTException.invalidAudience);
    }
  }

  if (issuer != '') {
    final Object? iss = claims['iss'];
    if (iss is! String && claims.containsKey('iss')) {
      (errors ??= <String>[]).add('${JWTException.invalidType}: iss is invalid');
    } else if (iss == null || iss == '') {
      missing('iss');
    } else if (iss != issuer) {
      (errors ??= <String>[]).add(JWTException.invalidIssuer);
    }
  }

  final List<String>? all = errors;
  if (all != null) throw JWTException(all.join(', '), claims);
}

/// Parses a JWT and returns its claims but DOES NOT verify the signature.
///
/// It verifies only the exp, iat and nbf claims. When one of them is not valid,
/// the claims are in [JWTException.claims].
Map<String, dynamic> parseUnverifiedJWT(String token) {
  final JWT jwt = JWT.decode(token)..validate();
  return jwt.claims;
}

/// Verifies and parses a HS256 JWT and returns its claims.
Map<String, dynamic> parseJWT(String token, String verificationKey) {
  final JWT jwt = JWT.decode(token)..verify(verificationKey);
  return jwt.claims;
}

/// Generates and returns a new HS256 signed JWT.
///
/// An `exp` in [payload] wins over [duration].
String newJWT(
  Map<String, dynamic> payload,
  String signingKey,
  Duration duration,
) {
  final Map<String, dynamic> claims = <String, dynamic>{
    'exp': DateTime.now().add(duration).millisecondsSinceEpoch ~/ 1000,
    ...payload,
  };
  // Go writes map keys sorted
  final List<String> keys = claims.keys.toList()..sort();
  final String input =
      '$_hs256Header.${encodeJWTPart(<String, dynamic>{for (final String k in keys) k: claims[k]})}';
  final c.Digest mac = c.Hmac(
    c.sha256,
    utf8.encode(signingKey),
  ).convert(utf8.encode(input));
  return '$input.${rawUrlEncode(mac.bytes)}';
}

/// One JSON part of a token (header or claims) as base64url.
String encodeJWTPart(Object? value) =>
    rawUrlEncode(utf8.encode(jsonEncode(value)));
