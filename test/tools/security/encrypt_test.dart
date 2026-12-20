// Ported from: tools/security/encrypt_test.go
import 'dart:convert';

import 'package:pocketdox/src/tools/security/encrypt.dart';
import 'package:test/test.dart';

void main() {
  group('Encrypt', () {
    final List<(String, String, bool)> scenarios = <(String, String, bool)>[
      ('', '', true),
      ('123', 'test', true), // key must be valid 32 char aes string
      ('123', 'abcdabcdabcdabcdabcdabcdabcdabcd', false),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (String data, String key, bool expectError) = scenarios[i];
      test('${i}_$data', () {
        String result = '';
        bool hasErr = false;
        try {
          result = encrypt(utf8.encode(data), key);
        } on Object {
          hasErr = true;
        }

        expect(hasErr, expectError);

        if (hasErr) {
          expect(result, '', reason: 'Expected empty Encrypt result on error');
          return;
        }

        // try to decrypt
        final List<int> decrypted = decrypt(result, key);
        expect(utf8.decode(decrypted), data, reason: 'Expected decrypted value to match with the data input');
      });
    }
  });

  group('Decrypt', () {
    final List<(String, String, bool, String)> scenarios = <(String, String, bool, String)>[
      ('', '', true, ''),
      ('123', 'test', true, ''), // key must be valid 32 char aes string
      ('8kcEqilvvYKYcfnSr0aSC54gmnQCsB02SaB8ATlnA==', 'abcdabcdabcdabcdabcdabcdabcdabcd', true, ''), // illegal base64 encoded cipherText
      ('8kcEqilvv+YKYcfnSr0aSC54gmnQCsB02SaB8ATlnA==', 'abcdabcdabcdabcdabcdabcdabcdabcd', false, '123'),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (String cipher, String key, bool expectError, String expectedData) = scenarios[i];
      test('${i}_$key', () {
        List<int> result = <int>[];
        bool hasErr = false;
        try {
          result = decrypt(cipher, key);
        } on Object {
          hasErr = true;
        }

        expect(hasErr, expectError);

        if (hasErr) {
          return;
        }

        expect(utf8.decode(result), expectedData);
      });
    }
  });
}
