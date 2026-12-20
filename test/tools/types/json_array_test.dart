// Ported from: tools/types/json_array_test.go
//
// The Dart JSONArray is a plain List: encodeJson (what dbx writes) replaces
// MarshalJSON/String/Value and parseJsonArray is the Go Scan method.
import 'dart:convert';
import 'dart:typed_data';

import 'package:pocketdox/src/tools/types/json_array.dart';
import 'package:pocketdox/src/tools/types/json_raw.dart';
import 'package:test/test.dart';

void main() {
  group('JSONArrayMarshalJSON', () {
    final List<(List<Object?>, String)> scenarios = <(List<Object?>, String)>[
      (<Object?>[], '[]'),
      (<Object?>[], '[]'),
      (<int>[1, 2, 3], '[1,2,3]'),
      (<String>['test1', 'test2', 'test3'], '["test1","test2","test3"]'),
      // Go uses "test\xc3" (invalid utf8 mangled to U+FFFD); a Dart String cannot hold invalid utf8,
      // so the replacement character is used directly.
      (<Object?>[1, 'test\uFFFD'], '[1,"test\uFFFD"]'),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (List<Object?> json, String expected) = scenarios[i];
      test('${i}_${jsonEncode(expected)}', () {
        expect(encodeJson(json), expected);
      });
    }
  });

  group('JSONArrayString', () {
    final List<(List<Object?>, String)> scenarios = <(List<Object?>, String)>[
      (<Object?>[], '[]'),
      (<Object?>[], '[]'),
      (<int>[1, 2, 3], '[1,2,3]'),
      (<String>['test1', 'test2', 'test3'], '["test1","test2","test3"]'),
      (<Object?>[1, 'test'], '[1,"test"]'),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (List<Object?> json, String expected) = scenarios[i];
      test('${i}_${jsonEncode(expected)}', () {
        expect(encodeJson(json), expected);
      });
    }
  });

  group('JSONArrayValue', () {
    final List<(List<Object?>, Object?)> scenarios = <(List<Object?>, Object?)>[
      (<Object?>[], '[]'),
      (<Object?>[], '[]'),
      (<int>[1, 2, 3], '[1,2,3]'),
      (<String>['test1', 'test2', 'test3'], '["test1","test2","test3"]'),
      (<Object?>[1, 'test'], '[1,"test"]'),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (List<Object?> json, Object? expected) = scenarios[i];
      test('${i}_${jsonEncode(expected)}', () {
        // the value a list gets in the database is its JSON text
        expect(JsonRaw(encodeJson(json)).value(), expected);
      });
    }
  });

  group('JSONArrayScan', () {
    final List<(Object?, bool, String)> scenarios = <(Object?, bool, String)>[
      ('', false, '[]'),
      (Uint8List(0), false, '[]'),
      (null, false, '[]'),
      (123, true, '[]'),
      ('""', true, '[]'),
      ('invalid_json', true, '[]'),
      ('"test"', true, '[]'),
      ('1,2,3', true, '[]'),
      ('[1, 2, 3', true, '[]'),
      ('[1, 2, 3]', false, '[1,2,3]'),
      (Uint8List.fromList(utf8.encode('[1, 2, 3]')), false, '[1,2,3]'),
      ('[1, "test"]', false, '[1,"test"]'),
      ('[]', false, '[]'),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (Object? value, bool expectError, String expectJSON) = scenarios[i];
      test('$i', () {
        List<Object?> arr = <Object?>[];

        bool hasErr = false;
        try {
          arr = parseJsonArray<Object?>(value);
        } on Object {
          hasErr = true;
        }

        expect(hasErr, expectError, reason: '($i) Expected $expectError, got $hasErr');
        expect(encodeJson(arr), expectJSON);
      });
    }
  });
}
