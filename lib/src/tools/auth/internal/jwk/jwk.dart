// Ported from: tools/auth/internal/jwk/jwk.go
//
// Some common utilities for interacting with JWKs (mostly used with OIDC providers).
import 'dart:convert';
import 'dart:typed_data';

import '../../../cast.dart';
import '../../../errors.dart';
import '../../../http_client.dart';
import '../../../security/jwt.dart';
import '../../../security/jwt_keys.dart';
import '../../oauth2.dart' show JSONObject, requestTimeout;

class JWK {
  const JWK({
    this.kty = '',
    this.kid = '',
    this.use = '',
    this.alg = '',
    this.e = '',
    this.n = '',
    this.crv = '',
    this.x = '',
  });

  JWK._(JSONObject json)
    : kty = json.string('kty'),
      kid = json.string('kid'),
      use = json.string('use'),
      alg = json.string('alg'),
      e = json.string('e'),
      n = json.string('n'),
      crv = json.string('crv'),
      x = json.string('x');

  final String kty;
  final String kid;
  final String use;
  final String alg;

  // RS256 (RSA)
  final String e;
  final String n;

  // Ed25519 (OKP)
  final String crv;
  final String x;

  Map<String, Object?> toJson() => <String, Object?>{
    'kty': kty,
    'kid': kid,
    'use': use,
    'alg': alg,
    'e': e,
    'n': n,
    'crv': crv,
    'x': x,
  };

  /// PublicKey reconstructs and returns the public key from the current JWK.
  JWTPublicKey publicKey() {
    switch (kty) {
      case 'RSA':
        // RFC 7518
        // https://datatracker.ietf.org/doc/html/rfc7518#section-6.3
        // https://datatracker.ietf.org/doc/html/rfc7517#appendix-A.1
        return RSAPublicKey(bigIntFromBytes(_decode(n)), bigIntFromBytes(_decode(e)));
      case 'OKP':
        // RFC 8037
        // https://datatracker.ietf.org/doc/html/rfc8037#section-2
        // https://datatracker.ietf.org/doc/html/rfc8037#appendix-A
        if (crv != 'Ed25519') {
          throw MessageException('unsupported OKP curve (must be Ed25519): ${goQuote(crv)}');
        }
        final Uint8List key = _decode(x);
        if (key.length != 32) {
          throw MessageException('invalid Ed25519 key length: ${key.length}');
        }
        return Ed25519PublicKey(key);
      default:
        throw MessageException('unsupported kty (must be RSA or OKP): ${goQuote(kty)}');
    }
  }

  static Uint8List _decode(String s) => base64Url.decode(base64Url.normalize(s.replaceFirst(RegExp(r'=+$'), '')));
}

/// Fetch retrieves the JSON Web Key Set located at jwksURL and returns
/// the first key that matches the specified kid.
Future<JWK> fetch(String jwksURL, String kid, [HTTPClient? client]) async {
  final Response res = await (client ?? defaultClient).send(
    Request('GET', Uri.parse(jwksURL), timeout: requestTimeout),
  );
  final String rawBody = await res.text();
  if (res.statusCode >= 400) {
    throw MessageException('failed to fetch JSON Web Key Set from $jwksURL (${res.statusCode}):\n$rawBody');
  }
  final List<JWK> keys = JSONObject.parse(rawBody).objects('keys').map(JWK._).toList();
  for (final JWK key in keys) {
    if (key.kid == kid && key.alg != '') return key;
  }
  throw MessageException('missing JWK with kid ${goQuote(kid)} and non-empty alg');
}

/// ValidateTokenSignature validates the signature of a token with the
/// public key retrieved from a remote JWKS.
Future<void> validateTokenSignature(String token, String jwksURL, [HTTPClient? client]) async {
  // extract the kid token header
  final JWT t = JWT.decode(token);
  final Object? kid = t.header['kid'];
  if (kid is! String || kid == '') {
    throw const MessageException('missing kid header value');
  }

  // fetch the public key set
  final JWK key = await fetch(jwksURL, kid, client);

  // verify the signature
  if (t.alg != key.alg) {
    throw JWTException('${JWTException.signatureInvalid}: signing method ${t.alg} is invalid');
  }
  key.publicKey().verify(t.alg, t.signedBytes, t.signature);
  t.validateSignedClaims();
}
