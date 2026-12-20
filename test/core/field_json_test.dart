// Ported from: core/field_json_test.go

import 'package:pocketdox/src/core/field_json.dart';
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/collection_model.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/tools/types/types.dart';
import 'package:test/test.dart';

import '../support/request.dart';
import '../support/test_app.dart';
import '../support/validation_errors.dart';
import '../support/sprintf.dart';
import 'field_test.dart';

typedef _JSONFieldPrepareValue0 = ({Object? raw, String expected});
typedef _JSONFieldValidateValue0 = ({
  String name,
  JSONField field,
  Record Function() record,
  bool expectError,
});
typedef _JSONFieldValidateSettings0 = ({
  String name,
  JSONField Function() field,
  List<String> expectErrors,
});
typedef _JSONFieldCalculateMaxBodySize0 = ({JSONField field, int expected});

void main() {
  group('JSONFieldBaseMethods', () {
    testFieldBaseMethods(fieldTypeJSON);
  });

  test('JSONFieldColumnType', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final JSONField f = (JSONField());

    final String expected = 'JSON DEFAULT NULL';

    {
      final Object v = f.columnType(app);
      if (v != expected) {
        fail('Expected\n$expected\ngot\n$v');
      }
    }
  });

  group('JSONFieldPrepareValue', () {
    final JSONField f = (JSONField());
    final Record record = newRecord(newBaseCollection('test'));

    final List<_JSONFieldPrepareValue0> scenarios = <_JSONFieldPrepareValue0>[
      (raw: 'null', expected: 'null'),
      (raw: '', expected: '""'),
      (raw: 'true', expected: 'true'),
      (raw: 'false', expected: 'false'),
      (raw: 'test', expected: '"test"'),
      (raw: '123', expected: '123'),
      (raw: '-456', expected: '-456'),
      (raw: '[1,2,3]', expected: '[1,2,3]'),
      (raw: '[1,2,3', expected: '"[1,2,3"'),
      (raw: '{"a":1,"b":2}', expected: '{"a":1,"b":2}'),
      (raw: '{"a":1,"b":2', expected: '"{\\"a\\":1,\\"b\\":2"'),
      (raw: <int>[1, 2, 3], expected: '[1,2,3]'),
      (raw: <String, int>{'a': 1, 'b': 2}, expected: '{"a":1,"b":2}'),
      (raw: null, expected: 'null'),
      (raw: false, expected: 'false'),
      (raw: true, expected: 'true'),
      (raw: -78, expected: '-78'),
      (raw: 123.456, expected: '123.456'),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final _JSONFieldPrepareValue0 s = scenarios[i];
      test(sprintf_('%d_%#v', i, s.raw), () async {
        final Object? v = f.prepareValue(record, s.raw);

        final Object? raw = v;
        final bool ok = raw is JsonRaw;
        if (!ok) {
          fail('Expected string instance, got $v');
        }
        final String rawStr = raw.toString();

        if (rawStr != s.expected) {
          fail('Expected\n${s.expected}\ngot\n$rawStr');
        }
      });
    }
  });

  group('JSONFieldValidateValue', () {
    final Collection collection = newBaseCollection('test_collection');

    final List<_JSONFieldValidateValue0> scenarios = <_JSONFieldValidateValue0>[
      (
        name: 'invalid raw value',
        field: (JSONField()..name = 'test'),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', 123);
          return record;
        },
        expectError: true,
      ),
      (
        name: 'invalid raw value (v2 semantics)',
        field: (JSONField()..name = 'test'),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', JsonRaw('{"a": 1, "a": 2}'));
          return record;
        },
        expectError: true,
      ),
      (
        name: 'zero field value (not required)',
        field: (JSONField()..name = 'test'),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', JsonRaw());
          return record;
        },
        expectError: false,
      ),
      (
        name: 'zero field value (required)',
        field: (JSONField()
          ..name = 'test'
          ..required = true),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', JsonRaw());
          return record;
        },
        expectError: true,
      ),
      (
        name: 'non-zero field value (required)',
        field: (JSONField()
          ..name = 'test'
          ..required = true),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', JsonRaw('[1,2,3]'));
          return record;
        },
        expectError: false,
      ),
      (
        name: 'non-zero field value (required)',
        field: (JSONField()
          ..name = 'test'
          ..required = true),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', JsonRaw('"aaa"'));
          return record;
        },
        expectError: false,
      ),
      (
        name: '> default MaxSize',
        field: (JSONField()..name = 'test'),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', JsonRaw('"${'a' * ((1 << 20))}"'));
          return record;
        },
        expectError: true,
      ),
      (
        name: '> MaxSize',
        field: (JSONField()
          ..name = 'test'
          ..maxSize = 5),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', JsonRaw('"aaaa"'));
          return record;
        },
        expectError: true,
      ),
      (
        name: '<= MaxSize',
        field: (JSONField()
          ..name = 'test'
          ..maxSize = 5),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', JsonRaw('"aaa"'));
          return record;
        },
        expectError: false,
      ),
    ];

    for (final _JSONFieldValidateValue0 s in scenarios) {
      test(s.name, () async {
        final TestApp app = await newTestApp();
        addTearDown(app.cleanup);
        Object? err = await errOf(() => s.field.validateValue(app, s.record()));

        final bool hasErr = err != null;
        if (hasErr != s.expectError) {
          fail('Expected hasErr ${s.expectError}, got $hasErr ($err)');
        }
      });
    }
  });

  group('JSONFieldValidateSettings', () {
    testDefaultFieldIdValidation(fieldTypeJSON);
    testDefaultFieldNameValidation(fieldTypeJSON);
    testDefaultFieldHelpValidation(fieldTypeJSON);

    final Collection collection = newBaseCollection('test_collection');

    final List<_JSONFieldValidateSettings0> scenarios =
        <_JSONFieldValidateSettings0>[
          (
            name: 'MaxSize < 0',
            field: () {
              return (JSONField()
                ..id = 'test'
                ..name = 'test'
                ..maxSize = -1);
            },
            expectErrors: <String>['maxSize'],
          ),
          (
            name: 'MaxSize = 0',
            field: () {
              return (JSONField()
                ..id = 'test'
                ..name = 'test');
            },
            expectErrors: <String>[],
          ),
          (
            name: 'MaxSize > 0',
            field: () {
              return (JSONField()
                ..id = 'test'
                ..name = 'test'
                ..maxSize = 1);
            },
            expectErrors: <String>[],
          ),
          (
            name: 'MaxSize > safe json int',
            field: () {
              return (JSONField()
                ..id = 'test'
                ..name = 'test'
                ..maxSize = 1 << 53);
            },
            expectErrors: <String>['maxSize'],
          ),
        ];

    for (final _JSONFieldValidateSettings0 s in scenarios) {
      test(s.name, () async {
        final TestApp app = await newTestApp();
        addTearDown(app.cleanup);
        final Object? errs = await errOf(
          () => s.field().validateSettings(app, collection),
        );

        testValidationErrors(errs, s.expectErrors);
      });
    }
  });

  group('JSONFieldCalculateMaxBodySize', () {
    final List<_JSONFieldCalculateMaxBodySize0> scenarios =
        <_JSONFieldCalculateMaxBodySize0>[
          (field: (JSONField()), expected: defaultJSONFieldMaxSize),
          (field: (JSONField()..maxSize = 10), expected: 10),
        ];

    for (int i = 0; i < scenarios.length; i++) {
      final _JSONFieldCalculateMaxBodySize0 s = scenarios[i];
      test(sprintf_('%d_%d', i, s.field.maxSize), () async {
        final int result = s.field.calculateMaxBodySize();

        if (result != s.expected) {
          fail('Expected ${s.expected}, got $result');
        }
      });
    }
  });
}
