// Partial port of: tools/auth/internal/jwk/jwk_test.go (the keys and tokens are fixed fixtures)
//
// Go generates a RSA and an Ed25519 key pair per run and signs the tokens with golang-jwt. Dart has no key
// generator in its dependencies, so the pair of each type and the tokens (signed with the Go crypto packages,
// RS256 with a 1024 bit key and EdDSA) are constants below.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:pocketdox/src/tools/auth/internal/jwk/jwk.dart' as jwk;
import 'package:pocketdox/src/tools/security/jwt_keys.dart';
import 'package:test/test.dart';

const String _rsaN = 'yTuYNR_-wVAC7cRDOIVfZw8dLOoUSDCkFWTqkoooTiWO7kwPiKlvZOKimTiEl6W0HFB0dNkQy1w3TlHKoyk2qV_KsQxgRPAXQ-S0dSa48BdJDVnq1Du8HbaxH0iMlA0yBtrtHQU-DUWSH7znMt6-FUKpZBoCB8D8Wy8maYzf25k';
const String _rsaE = 'AQAB';
const String _edX = 'IQTuqXsnCKXF18EMmBkWspLdBFtgTWSGK4tdvED7u-I';

// the "kid" header of the tokens
const String _nonmatchingKidToken = 'eyJhbGciOiJFZERTQSIsImtpZCI6Im1pc3NpbmciLCJ0eXAiOiJKV1QifQ.e30.DH3Bhk9GZTK2FlYca8T7-Sf4OWWyo_amFl7ru5rB0oTXhCaX5ZCWvQdSBhn0xquYXsKOo3l0eHlYqsWi8MfwBw';
const String _key1Token = 'eyJhbGciOiJFZERTQSIsImtpZCI6ImtleTEiLCJ0eXAiOiJKV1QifQ.e30.FqqlBel1WITV3gmZiU9_KiCqq4bQMDx-9oqsm3Q2OOA3elXy0a00yEeLppqJcBUUiTG-RNSY-OD-QkHjziryBQ'; // EdDSA
const String _key2Token = 'eyJhbGciOiJSUzI1NiIsImtpZCI6ImtleTIiLCJ0eXAiOiJKV1QifQ.e30.J_B9Le5g57SULHb2mRRaBMfLTzp_qrZrJ58HljbYahSq98n21kwA24q_FM-EZgtfTN0WC4iqmqsllUR1Jta9KX9xsgVSwU30yRk1B2gfRsYL0UcXcoRzjccgaiG5PY3heouKqEHPPzQzmthU1R2dr4iRZn0Sp9JvD2hG4Lo_LVM'; // RS256

Uint8List _decode(String s) => base64Url.decode(base64Url.normalize(s));

BigInt _bigInt(Uint8List b) => b.fold(BigInt.zero, (BigInt acc, int v) => (acc << 8) | BigInt.from(v));

void main() {
  group('JWK.publicKey', () {
    final Uint8List aKey = Uint8List.fromList(List<int>.filled(32, 0x61)); // strings.Repeat("a", 32)

    final List<(String, jwk.JWK, bool, JWTPublicKey?)> scenarios = <(String, jwk.JWK, bool, JWTPublicKey?)>[
      ('empty', const jwk.JWK(), true, null),
      ('invalid kty', const jwk.JWK(kty: 'invalid', alg: 'RS256', e: _rsaE, n: _rsaN), true, null),
      (
        'RSA',
        const jwk.JWK(kty: 'RSA', alg: 'RS256', e: _rsaE, n: _rsaN),
        false,
        RSAPublicKey(_bigInt(_decode(_rsaN)), _bigInt(_decode(_rsaE))),
      ),
      (
        'OKP with unsupported curve',
        jwk.JWK(kty: 'OKP', crv: 'invalid', x: base64Url.encode(aKey).replaceAll('=', '')),
        true,
        null,
      ),
      (
        'OKP with invalid public key length',
        jwk.JWK(kty: 'OKP', crv: 'Ed25519', x: base64Url.encode(aKey.sublist(1)).replaceAll('=', '')),
        true,
        null,
      ),
      (
        'valid OKP',
        jwk.JWK(kty: 'OKP', crv: 'Ed25519', x: base64Url.encode(aKey).replaceAll('=', '')),
        false,
        Ed25519PublicKey(aKey),
      ),
    ];

    for (final (String name, jwk.JWK key, bool expectError, JWTPublicKey? expectKey) in scenarios) {
      test(name, () {
        Object? err;
        JWTPublicKey? result;
        try {
          result = key.publicKey();
        } on Object catch (e) {
          err = e;
        }

        expect(err != null, expectError, reason: '$err');

        if (err != null) return;

        if (expectKey is RSAPublicKey) {
          final RSAPublicKey k = result! as RSAPublicKey;
          expect(k.n, expectKey.n);
          expect(k.e, expectKey.e);
        } else if (expectKey is Ed25519PublicKey) {
          expect((result! as Ed25519PublicKey).bytes, expectKey.bytes);
        }
      });
    }
  });

  group('Fetch', () {
    late HttpServer server;

    setUpAll(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((HttpRequest req) async {
        if (req.uri.queryParameters.containsKey('error')) req.response.statusCode = 400;
        req.response.write('''{
			"keys": [
				{
					"kid": "abc",
					"kty": "OKP",
					"crv": "Ed25519",
					"x":   "test_x"
				},
				{
					"kid": "def",
					"kty": "RSA",
					"alg": "RS256",
					"n":   "test_n",
					"e":   "test_e"
				}
			]
		}''');
        await req.response.close();
      });
    });

    tearDownAll(() => server.close(force: true));

    final List<(String, String, bool, List<String>)> scenarios = <(String, String, bool, List<String>)>[
      ('error response', 'def', true, <String>[]),
      ('non-matching kid', 'missing', true, <String>[]),
      ('matching kid (no alg)', 'abc', true, <String>[]),
      ('matching kid', 'def', false, <String>[
        '"kid":"def"',
        '"kty":"RSA"',
        '"alg":"RS256"',
        '"n":"test_n"',
        '"e":"test_e"',
      ]),
    ];

    for (final (String name, String kid, bool expectError, List<String> substrings) in scenarios) {
      test(name, () async {
        String url = 'http://127.0.0.1:${server.port}';
        if (expectError) url += '?error';

        Object? err;
        jwk.JWK? key;
        try {
          key = await jwk.fetch(url, kid);
        } on Object catch (e) {
          err = e;
        }

        expect(err != null, expectError, reason: '$err');

        if (key == null) return;

        final String rawStr = jsonEncode(key.toJson());
        for (final String substr in substrings) {
          expect(rawStr, contains(substr));
        }
      });
    }
  });

  group('ValidateTokenSignature', () {
    late HttpServer server;

    setUpAll(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((HttpRequest req) async {
        req.response.write(
          jsonEncode(<String, Object?>{
            'keys': <Map<String, Object?>>[
              jwk.JWK(kid: 'key1', kty: 'OKP', alg: 'EdDSA', crv: 'Ed25519', x: _edX).toJson(),
              jwk.JWK(kid: 'key2', kty: 'RSA', alg: 'RS256', e: _rsaE, n: _rsaN).toJson(),
            ],
          }),
        );
        await req.response.close();
      });
    });

    tearDownAll(() => server.close(force: true));

    final List<(String, String, bool)> scenarios = <(String, String, bool)>[
      ('empty token', '', true),
      ('invalid token', 'abc', true),
      ('no matching kid', _nonmatchingKidToken, true),
      ('valid Ed25519 token', _key1Token, false),
      ('valid RSA token', _key2Token, false),
    ];

    for (final (String name, String token, bool expectError) in scenarios) {
      test(name, () async {
        Object? err;
        try {
          await jwk.validateTokenSignature(token, 'http://127.0.0.1:${server.port}');
        } on Object catch (e) {
          err = e;
        }

        expect(err != null, expectError, reason: '$err');
      });
    }
  });
}
