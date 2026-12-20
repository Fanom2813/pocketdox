// Ported from: core/validators/string_test.go
import 'dart:async';
import 'dart:convert';

import 'package:pocketdox/src/core/validators/string.dart';
import 'package:test/test.dart';

/// hasError runs a validation rule and tells whether it failed.
Future<bool> _hasError(FutureOr<void> Function() rule) async {
  try {
    await rule();
    return false;
  } on Object {
    return true;
  }
}

void main() {
  group('IsRegex', () {
    final List<(String, bool)> scenarios = <(String, bool)>[
      ('', false),
      ('abc', false),
      (r'\w+', false),
      (r'\w*((abc+', true),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (String val, bool expectError) = scenarios[i];
      test('${i}_${jsonEncode(val)}', () async {
        expect(await _hasError(() => isRegex(val)), expectError);
      });
    }
  });

  group('IPOrSubnet', () {
    final List<(String, bool)> scenarios = <(String, bool)>[
      ('', false),
      ('invalid', true),
      ('127.0', true), // incomplete
      ('127.0.0.1', false),
      ('::1', false),
      ('0000:0000:0000:0000:0000:0000:0000:0001', false),
      ('127.0.0.1/24', false),
      ('::/128', false),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (String val, bool expectError) = scenarios[i];
      test('${i}_${jsonEncode(val)}', () async {
        expect(await _hasError(() => ipOrSubnet(val)), expectError);
      });
    }
  });
}
