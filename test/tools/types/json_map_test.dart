// Ported from: tools/types/json_map_test.go
//
// The Dart JSONMap is a plain Map: encodeJson (what dbx writes) replaces
// MarshalJSON/String/Value, map access replaces Get/Set and parseJsonMap is the
// Go Scan method.
import 'dart:convert';
import 'dart:typed_data';

import 'package:pocketdox/src/tools/types/json_map.dart';
import 'package:pocketdox/src/tools/types/json_raw.dart';
import 'package:test/test.dart';

void main() {
  group('JSONMapMarshalJSON', () {
    final List<(Map<String, Object?>, String)> scenarios = <(Map<String, Object?>, String)>[
      (<String, Object?>{}, '{}'), // Go nil map
      (<String, Object?>{}, '{}'),
      (<String, Object?>{'test': <int>[1, 2, 3]}, '{"test":[1,2,3]}'),
      // Go uses "lorem\xc3" (invalid utf8 mangled to U+FFFD); a Dart String cannot hold invalid utf8.
      (<String, Object?>{'test1': 123, 'test2': 'lorem\uFFFD'}, '{"test1":123,"test2":"lorem\uFFFD"}'),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (Map<String, Object?> json, String expected) = scenarios[i];
      test('${i}_${jsonEncode(expected)}', () {
        expect(encodeJson(json), expected);
      });
    }
  });

  group('JSONMapMarshalString', () {
    final List<(Map<String, Object?>, String)> scenarios = <(Map<String, Object?>, String)>[
      (<String, Object?>{}, '{}'),
      (<String, Object?>{}, '{}'),
      (<String, Object?>{'test1': 123, 'test2': 'lorem'}, '{"test1":123,"test2":"lorem"}'),
      (<String, Object?>{'test': <int>[1, 2, 3]}, '{"test":[1,2,3]}'),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (Map<String, Object?> json, String expected) = scenarios[i];
      test('${i}_${jsonEncode(expected)}', () {
        expect(encodeJson(json), expected);
      });
    }
  });

  group('JSONMapGet', () {
    final List<(Map<String, Object?>, String, Object?)> scenarios = <(Map<String, Object?>, String, Object?)>[
      (<String, Object?>{}, 'test', null),
      (<String, Object?>{'test': 123}, 'test', 123),
      (<String, Object?>{'test': 123}, 'missing', null),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (Map<String, Object?> json, String key, Object? expected) = scenarios[i];
      test('${i}_$key', () {
        expect(json[key], expected);
      });
    }
  });

  group('JSONMapSet', () {
    final List<(String, Object?)> scenarios = <(String, Object?)>[
      ('a', null),
      ('a', 123),
      ('b', 'test'),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (String key, Object? value) = scenarios[i];
      test('${i}_$key', () {
        final Map<String, Object?> j = <String, Object?>{};

        j[key] = value;

        expect(j[key], value);
      });
    }
  });

  group('JSONMapValue', () {
    final List<(Map<String, Object?>, Object?)> scenarios = <(Map<String, Object?>, Object?)>[
      (<String, Object?>{}, '{}'),
      (<String, Object?>{}, '{}'),
      (<String, Object?>{'test1': 123, 'test2': 'lorem'}, '{"test1":123,"test2":"lorem"}'),
      (<String, Object?>{'test': <int>[1, 2, 3]}, '{"test":[1,2,3]}'),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (Map<String, Object?> json, Object? expected) = scenarios[i];
      test('${i}_${jsonEncode(expected)}', () {
        // the value a map gets in the database is its JSON text
        expect(JsonRaw(encodeJson(json)).value(), expected);
      });
    }
  });

  group('JSONArrayMapScan', () {
    final List<(Object?, bool, String)> scenarios = <(Object?, bool, String)>[
      ('', false, '{}'),
      (null, false, '{}'),
      (Uint8List(0), false, '{}'),
      ('{}', false, '{}'),
      (123, true, '{}'),
      ('""', true, '{}'),
      ('invalid_json', true, '{}'),
      ('"test"', true, '{}'),
      ('1,2,3', true, '{}'),
      ('{"test": 1', true, '{}'),
      ('{"test": 1}', false, '{"test":1}'),
      (Uint8List.fromList(utf8.encode('{"test": 1}')), false, '{"test":1}'),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (Object? value, bool expectError, String expectJSON) = scenarios[i];
      test('${i}_$value', () {
        Map<String, Object?> arr = <String, Object?>{};

        bool hasErr = false;
        try {
          arr = parseJsonMap<Object?>(value);
        } on Object {
          hasErr = true;
        }

        expect(hasErr, expectError, reason: 'Expected $expectError, got $hasErr');
        expect(encodeJson(arr), expectJSON);
      });
    }
  });
}
