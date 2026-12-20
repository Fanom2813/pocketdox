// Ported from: forms/apple_client_secret_create_test.go
import 'dart:convert';

import 'package:pocketdox/src/forms/apple_client_secret_create.dart';
import 'package:test/test.dart';

import '../support/ec_key.dart';
import '../support/test_app.dart';

void main() {
  test('AppleClientSecretCreateValidateAndSubmit', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    // Go generates a P-256 key at runtime (ecdsa.GenerateKey), so does this test (PKCS #8, see test/support/ec_key.dart)
    final String privatePem = newPKCS8PrivateKeyPem();

    final List<({String name, Map<String, Object?> formData, bool expectError})> scenarios =
        <({String name, Map<String, Object?> formData, bool expectError})>[
      (name: 'empty data', formData: <String, Object?>{}, expectError: true),
      (
        name: 'invalid data',
        formData: <String, Object?>{
          'clientId': '',
          'teamId': '123456789',
          'keyId': '123456789',
          'privateKey': '-----BEGIN PRIVATE KEY----- invalid -----END PRIVATE KEY-----',
          'duration': -1,
        },
        expectError: true,
      ),
      (
        name: 'valid data',
        formData: <String, Object?>{
          'clientId': '123',
          'teamId': '1234567890',
          'keyId': '1234567891',
          'privateKey': privatePem,
          'duration': 1,
        },
        expectError: false,
      ),
    ];

    for (final ({String name, Map<String, Object?> formData, bool expectError}) s in scenarios) {
      final AppleClientSecretCreate form = AppleClientSecretCreate(app);

      // load data (Go: json.Unmarshal(json.Marshal(data), form))
      form.load(jsonDecode(jsonEncode(s.formData)) as Map<String, Object?>);

      String secret = '';
      Object? err;
      try {
        secret = await form.submit();
      } on Exception catch (e) {
        err = e;
      }

      final bool hasErr = err != null;
      expect(hasErr, s.expectError, reason: '[${s.name}] Expected hasErr ${s.expectError}, got $hasErr ($err)');

      if (hasErr) continue;

      expect(secret, isNotEmpty, reason: '[${s.name}] Expected non-empty secret');

      // jwt.ParseUnverified: read the header of the token
      final List<String> parts = secret.split('.');
      final Map<String, Object?> header =
          jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(parts[0])))) as Map<String, Object?>;

      expect(header['alg'], 'ES256', reason: '[${s.name}] Expected "ES256" alg header, got ${header['alg']}');
      expect(header['kid'], form.keyId, reason: '[${s.name}] Expected "${form.keyId}" kid header, got ${header['kid']}');
    }
  });
}
