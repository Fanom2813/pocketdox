// Ported from: tools/security/jwt_test.go
import 'package:pocketdox/src/tools/security/jwt.dart';
import 'package:test/test.dart';

Object? _throws(void Function() fn) {
  try {
    fn();
  } on Object catch (e) {
    return e;
  }
  return null;
}

void main() {
  test('ParseUnverifiedJWT', () {
    // invalid formatted JWT
    Map<String, Object?> result1 = <String, Object?>{};
    final Object? err1 = _throws(() {
      result1 = parseUnverifiedJWT('eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJuYW1lIjoidGVzdCJ9');
    });
    expect(err1, isNotNull, reason: 'Expected error got nil');
    expect(result1, isEmpty, reason: 'Expected no parsed claims, got $result1');

    // properly formatted JWT with INVALID claims
    // {"name": "test", "exp":1516239022}
    final Object? err2 = _throws(() {
      parseUnverifiedJWT(
        'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJuYW1lIjoidGVzdCIsImV4cCI6MTUxNjIzOTAyMn0.xYHirwESfSEW3Cq2BL47CEASvD_p_ps3QCA54XtNktU',
      );
    });
    expect(err2, isA<JWTException>(), reason: 'Expected error got nil');
    // Go returns the claims together with the error: Dart has them in JWTException.claims
    final Map<String, Object?> result2 = (err2! as JWTException).claims;
    expect(result2.length, 2, reason: 'Expected to have 2 claims, got $result2');
    expect(result2['name'], 'test');

    // properly formatted JWT with VALID claims (missing exp)
    // {"name": "test"}
    final Map<String, Object?> result3 = parseUnverifiedJWT(
      'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJuYW1lIjoidGVzdCJ9.ml0QsTms3K9wMygTu41ZhKlTyjmW9zHQtoS8FUsCCjU',
    );
    expect(result3.length, 1, reason: 'Expected to have 1 claim, got $result3');
    expect(result3['name'], 'test');

    // properly formatted JWT with VALID claims (valid exp)
    // {"name": "test", "exp": 2524604461}
    final Map<String, Object?> result4 = parseUnverifiedJWT(
      'eyJ0eXAiOiJKV1QiLCJhbGciOiJIUzI1NiJ9.eyJuYW1lIjoidGVzdCIsImV4cCI6MjUyNDYwNDQ2MX0.VIEO73GP5QRQOSfHgQhaqeuYqcx59vL3xlxmFP-fytQ',
    );
    expect(result4.length, 2, reason: 'Expected to have 2 claims, got $result4');
    expect(result4['name'], 'test');
  });

  group('ParseJWT', () {
    const String invalidClaimsToken =
        'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJuYW1lIjoidGVzdCIsImV4cCI6MTUxNjIzOTAyMn0.xYHirwESfSEW3Cq2BL47CEASvD_p_ps3QCA54XtNktU';
    const String validExpToken =
        'eyJ0eXAiOiJKV1QiLCJhbGciOiJIUzI1NiJ9.eyJuYW1lIjoidGVzdCIsImV4cCI6MjUyNDYwNDQ2MX0.VIEO73GP5QRQOSfHgQhaqeuYqcx59vL3xlxmFP-fytQ';

    final List<(String, String, String, bool, Map<String, Object?>)> scenarios = <(String, String, String, bool, Map<String, Object?>)>[
      ('invalid formatted JWT', 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJuYW1lIjoidGVzdCJ9', 'test', true, <String, Object?>{}),
      ('properly formatted JWT with INVALID claims and INVALID secret', invalidClaimsToken, 'invalid', true, <String, Object?>{}),
      ('properly formatted JWT with INVALID claims and VALID secret', invalidClaimsToken, 'test', true, <String, Object?>{}),
      ('properly formatted JWT with VALID claims and INVALID secret', validExpToken, 'invalid', true, <String, Object?>{}),
      (
        'properly formatted JWT with VALID claims and VALID secret',
        validExpToken,
        'test',
        false,
        <String, Object?>{'name': 'test', 'exp': 2524604461.0},
      ),
      (
        'properly formatted JWT with VALID claims (without exp) and VALID secret',
        'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJuYW1lIjoidGVzdCJ9.ml0QsTms3K9wMygTu41ZhKlTyjmW9zHQtoS8FUsCCjU',
        'test',
        false,
        <String, Object?>{'name': 'test'},
      ),
    ];

    for (final (String name, String token, String secret, bool expectError, Map<String, Object?> expectClaims) in scenarios) {
      test(name, () {
        Map<String, Object?> result = <String, Object?>{};
        bool hasErr = false;
        try {
          result = parseJWT(token, secret);
        } on Object {
          hasErr = true;
        }

        expect(hasErr, expectError);
        expect(result.length, expectClaims.length, reason: 'Expected $expectClaims claims got $result');

        expectClaims.forEach((String k, Object? v) {
          expect(result.containsKey(k), isTrue, reason: 'Missing expected claim "$k"');
          expect(result[k], v, reason: 'Expected $v for "$k" claim, got ${result[k]}');
        });
      });
    }
  });

  group('NewJWT', () {
    final List<(String, Map<String, Object?>, String, Duration, bool)> scenarios = <(String, Map<String, Object?>, String, Duration, bool)>[
      ('empty, zero duration', <String, Object?>{}, '', Duration.zero, true),
      ('empty, 10 seconds duration', <String, Object?>{}, '', const Duration(seconds: 10), false),
      ('non-empty, 10 seconds duration', <String, Object?>{'name': 'test'}, 'test', const Duration(seconds: 10), false),
    ];

    for (final (String name, Map<String, Object?> sClaims, String key, Duration duration, bool expectError) in scenarios) {
      test(name, () {
        final String token = newJWT(Map<String, Object?>.of(sClaims), key, duration);

        Map<String, Object?> claims = <String, Object?>{};
        bool hasParseErr = false;
        try {
          claims = parseJWT(token, key);
        } on Object {
          hasParseErr = true;
        }

        expect(hasParseErr, expectError);

        if (expectError) {
          return;
        }

        expect(claims.containsKey('exp'), isTrue, reason: 'Missing required claim exp, got $claims');

        // clear exp claim to match with the scenario ones
        claims.remove('exp');

        expect(claims.length, sClaims.length, reason: 'Expected $sClaims claims, got $claims');

        claims.forEach((String k, Object? v) {
          expect(v, sClaims[k], reason: 'Expected ${sClaims[k]} for "$k" claim, got $v');
        });
      });
    }
  });
}
