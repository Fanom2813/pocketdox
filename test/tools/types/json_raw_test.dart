// Ported from: tools/types/json_raw_test.go
import 'dart:convert';
import 'dart:typed_data';

import 'package:pocketdox/src/tools/types/json_raw.dart';
import 'package:test/test.dart';

Uint8List _bytes(String s) => Uint8List.fromList(utf8.encode(s));

void main() {
  group('ParseJsonRaw', () {
    final List<(Object?, bool, String)> scenarios = <(Object?, bool, String)>[
      (null, false, 'null'),
      ('', false, 'null'),
      (Uint8List(0), false, 'null'),
      (JsonRaw(), false, 'null'),
      ('{}', false, '{}'),
      ('[]', false, '[]'),
      (123, false, '123'),
      ('""', false, '""'),
      ('test', false, 'test'),
      ('{"invalid"', false, '{"invalid"'), // treated as a byte casted string
      ('{"test":1}', false, '{"test":1}'),
      (_bytes('[1,2,3]'), false, '[1,2,3]'),
      (<int>[1, 2, 3], false, '[1,2,3]'),
      (<String, int>{'test': 1}, false, '{"test":1}'),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (Object? value, bool expectError, String expectJSON) = scenarios[i];
      test('${i}_$value', () {
        JsonRaw raw = JsonRaw();
        bool hasErr = false;
        try {
          raw = parseJsonRaw(value);
        } on Object {
          hasErr = true;
        }

        expect(hasErr, expectError);
        expect(raw.toString(), expectJSON);
      });
    }
  });

  group('JsonRawString', () {
    final List<(JsonRaw, String)> scenarios = <(JsonRaw, String)>[
      (JsonRaw(), 'null'),
      (JsonRaw(), 'null'),
      (JsonRaw('123'), '123'),
      (JsonRaw('{"demo":123}'), '{"demo":123}'),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (JsonRaw json, String expected) = scenarios[i];
      test('${i}_$expected', () {
        expect(json.toString(), expected);
      });
    }
  });

  group('JsonRawMarshalJSON', () {
    final List<(JsonRaw, String)> scenarios = <(JsonRaw, String)>[
      (JsonRaw(), 'null'),
      (JsonRaw(), 'null'),
      (JsonRaw('123'), '123'),
      (JsonRaw('{"demo":123}'), '{"demo":123}'),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (JsonRaw json, String expected) = scenarios[i];
      test('${i}_$expected', () {
        expect(json.toString(), expected);
      });
    }
  });

  group('JsonRawUnmarshalJSON', () {
    final List<(Uint8List?, String)> scenarios = <(Uint8List?, String)>[
      (null, 'null'),
      (Uint8List.fromList(<int>[0, 1, 2]), '\x00\x01\x02'),
      (_bytes('123'), '123'),
      (_bytes('test'), 'test'),
      (_bytes('{"test":123}'), '{"test":123}'),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (Uint8List? json, String expectString) = scenarios[i];
      test('${i}_$expectString', () {
        // Go UnmarshalJSON copies the bytes: JsonRaw is immutable, the text is its constructor argument
        final JsonRaw raw = json == null ? JsonRaw() : JsonRaw(utf8.decode(json));

        expect(raw.toString(), expectString);
      });
    }
  });

  group('JsonRawValue', () {
    final List<(JsonRaw, Object?)> scenarios = <(JsonRaw, Object?)>[
      (JsonRaw(), null),
      (JsonRaw(), null),
      (JsonRaw(''), null),
      (JsonRaw('test'), 'test'),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (JsonRaw json, Object? expected) = scenarios[i];
      test('${i}_${json.toString()}', () {
        expect(json.value(), expected);
      });
    }
  });

  group('JsonRawScan', () {
    final List<(Object?, bool, String)> scenarios = <(Object?, bool, String)>[
      (null, false, 'null'),
      ('', false, 'null'),
      (Uint8List(0), false, 'null'),
      (JsonRaw(), false, 'null'),
      (JsonRaw('test'), false, 'test'),
      ('{}', false, '{}'),
      ('[]', false, '[]'),
      (123, false, '123'),
      ('""', false, '""'),
      ('test', false, 'test'),
      ('{"invalid"', false, '{"invalid"'), // treated as a byte casted string
      ('{"test":1}', false, '{"test":1}'),
      (_bytes('[1,2,3]'), false, '[1,2,3]'),
      (<int>[1, 2, 3], false, '[1,2,3]'),
      // Go uses "a\xc3" (invalid utf8 mangled to U+FFFD); a Dart String cannot hold invalid utf8.
      (<String, String>{'test': 'a\uFFFD'}, false, '{"test":"a\uFFFD"}'),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (Object? value, bool expectError, String expectJSON) = scenarios[i];
      test('${i}_$value', () {
        // Go Scan: parseJsonRaw is the Dart way to read a value (JsonRaw is immutable)
        JsonRaw raw = JsonRaw();

        bool hasErr = false;
        try {
          raw = parseJsonRaw(value);
        } on Object {
          hasErr = true;
        }

        expect(hasErr, expectError);
        expect(raw.toString(), expectJSON);
      });
    }
  });
}
