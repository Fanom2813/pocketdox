// Ported from: core/field_select_test.go

import 'package:pocketdox/src/core/field.dart';
import 'package:pocketdox/src/core/field_select.dart';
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

typedef _SelectFieldColumnType0 = ({
  String name,
  SelectField field,
  String expected,
});
typedef _SelectFieldIsMultiple0 = ({
  String name,
  SelectField field,
  bool expected,
});
typedef _SelectFieldPrepareValue0 = ({
  Object? raw,
  SelectField field,
  String expected,
});
typedef _SelectFieldDriverValue0 = ({
  Object? raw,
  SelectField field,
  String expected,
});
typedef _SelectFieldValidateValue0 = ({
  String name,
  SelectField field,
  Record Function() record,
  bool expectError,
});
typedef _SelectFieldValidateSettings0 = ({
  String name,
  SelectField Function() field,
  List<String> expectErrors,
});
typedef _SelectFieldFindSetter0 = ({
  String name,
  String key,
  Object? value,
  SelectField field,
  bool hasSetter,
  String expected,
});

void main() {
  group('SelectFieldBaseMethods', () {
    testFieldBaseMethods(fieldTypeSelect);
  });

  group('SelectFieldColumnType', () {
    final List<_SelectFieldColumnType0> scenarios = <_SelectFieldColumnType0>[
      (
        name: 'single (zero)',
        field: (SelectField()),
        expected: 'TEXT DEFAULT \'\' NOT NULL',
      ),
      (
        name: 'single',
        field: (SelectField()..maxSelect = 1),
        expected: 'TEXT DEFAULT \'\' NOT NULL',
      ),
      (
        name: 'multiple',
        field: (SelectField()..maxSelect = 2),
        expected: 'JSON DEFAULT \'[]\' NOT NULL',
      ),
    ];

    for (final _SelectFieldColumnType0 s in scenarios) {
      test(s.name, () async {
        final TestApp app = await newTestApp();
        addTearDown(app.cleanup);
        {
          final Object v = s.field.columnType(app);
          if (v != s.expected) {
            fail('Expected\n${s.expected}\ngot\n$v');
          }
        }
      });
    }
  });

  group('SelectFieldIsMultiple', () {
    final List<_SelectFieldIsMultiple0> scenarios = <_SelectFieldIsMultiple0>[
      (name: 'single (zero)', field: (SelectField()), expected: false),
      (name: 'single', field: (SelectField()..maxSelect = 1), expected: false),
      (
        name: 'multiple (>1)',
        field: (SelectField()..maxSelect = 2),
        expected: true,
      ),
    ];

    for (final _SelectFieldIsMultiple0 s in scenarios) {
      test(s.name, () async {
        {
          final Object v = s.field.isMultiple();
          if (v != s.expected) {
            fail('Expected ${s.expected}, got $v');
          }
        }
      });
    }
  });

  group('SelectFieldPrepareValue', () {
    final Record record = newRecord(newBaseCollection('test'));

    final List<_SelectFieldPrepareValue0>
    scenarios = <_SelectFieldPrepareValue0>[
      (raw: null, field: (SelectField()), expected: '""'),
      (raw: '', field: (SelectField()), expected: '""'),
      (raw: 123, field: (SelectField()), expected: '"123"'),
      (raw: 'a', field: (SelectField()), expected: '"a"'),
      (raw: '["a"]', field: (SelectField()), expected: '"a"'),
      (raw: <String>[], field: (SelectField()), expected: '""'),
      (raw: <String>['a', 'b'], field: (SelectField()), expected: '"b"'),
      (raw: null, field: (SelectField()..maxSelect = 2), expected: '[]'),
      (raw: '', field: (SelectField()..maxSelect = 2), expected: '[]'),
      (raw: 123, field: (SelectField()..maxSelect = 2), expected: '["123"]'),
      (raw: 'a', field: (SelectField()..maxSelect = 2), expected: '["a"]'),
      (raw: '["a"]', field: (SelectField()..maxSelect = 2), expected: '["a"]'),
      (raw: <String>[], field: (SelectField()..maxSelect = 2), expected: '[]'),
      (
        raw: <String>['a', 'b', 'c'],
        field: (SelectField()..maxSelect = 2),
        expected: '["a","b","c"]',
      ),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final _SelectFieldPrepareValue0 s = scenarios[i];
      test(sprintf_('%d_%#v_%v', i, s.raw, s.field.isMultiple()), () async {
        final Object? v = s.field.prepareValue(record, s.raw);

        final String vRaw = encodeJson(v);

        if (vRaw != s.expected) {
          fail('Expected ${s.expected}, got $vRaw');
        }
      });
    }
  });

  group('SelectFieldDriverValue', () {
    final List<_SelectFieldDriverValue0> scenarios = <_SelectFieldDriverValue0>[
      (raw: null, field: (SelectField()), expected: '""'),
      (raw: '', field: (SelectField()), expected: '""'),
      (raw: 123, field: (SelectField()), expected: '"123"'),
      (raw: 'a', field: (SelectField()), expected: '"a"'),
      (raw: '["a"]', field: (SelectField()), expected: '"a"'),
      (raw: <String>[], field: (SelectField()), expected: '""'),
      (raw: <String>['a', 'b'], field: (SelectField()), expected: '"b"'),
      (raw: null, field: (SelectField()..maxSelect = 2), expected: '[]'),
      (raw: '', field: (SelectField()..maxSelect = 2), expected: '[]'),
      (raw: 123, field: (SelectField()..maxSelect = 2), expected: '["123"]'),
      (raw: 'a', field: (SelectField()..maxSelect = 2), expected: '["a"]'),
      (raw: '["a"]', field: (SelectField()..maxSelect = 2), expected: '["a"]'),
      (raw: <String>[], field: (SelectField()..maxSelect = 2), expected: '[]'),
      (
        raw: <String>['a', 'b', 'c'],
        field: (SelectField()..maxSelect = 2),
        expected: '["a","b","c"]',
      ),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final _SelectFieldDriverValue0 s = scenarios[i];
      test(sprintf_('%d_%#v_%v', i, s.raw, s.field.isMultiple()), () async {
        final Record record = newRecord(newBaseCollection('test'));
        record.setRaw(s.field.name, s.raw);

        final Object? v = s.field.driverValue(record);

        if (s.field.isMultiple()) {
          // Go returns types.JSONArray[string] (marshaled by the db driver); the Dart driverValue is already the JSON text
          final bool ok = v is String;
          if (!ok) {
            fail('Expected types.JSONArray value, got $v');
          }
        } else {
          final bool ok = v is String;
          if (!ok) {
            fail('Expected string value, got $v');
          }
        }

        final String vRaw = s.field.isMultiple() ? v : encodeJson(v);

        if (vRaw != s.expected) {
          fail('Expected ${s.expected}, got $vRaw');
        }
      });
    }
  });

  group('SelectFieldValidateValue', () {
    final Collection collection = newBaseCollection('test_collection');

    final List<String> values = <String>['a', 'b', 'c'];

    final List<_SelectFieldValidateValue0> scenarios =
        <_SelectFieldValidateValue0>[
          (
            name: '[single] zero field value (not required)',
            field: (SelectField()
              ..name = 'test'
              ..values = values
              ..maxSelect = 1),
            record: () {
              final Record record = newRecord(collection);
              record.setRaw('test', '');
              return record;
            },
            expectError: false,
          ),
          (
            name: '[single] zero field value (required)',
            field: (SelectField()
              ..name = 'test'
              ..values = values
              ..maxSelect = 1
              ..required = true),
            record: () {
              final Record record = newRecord(collection);
              record.setRaw('test', '');
              return record;
            },
            expectError: true,
          ),
          (
            name: '[single] unknown value',
            field: (SelectField()
              ..name = 'test'
              ..values = values
              ..maxSelect = 1),
            record: () {
              final Record record = newRecord(collection);
              record.setRaw('test', 'unknown');
              return record;
            },
            expectError: true,
          ),
          (
            name: '[single] known value',
            field: (SelectField()
              ..name = 'test'
              ..values = values
              ..maxSelect = 1),
            record: () {
              final Record record = newRecord(collection);
              record.setRaw('test', 'a');
              return record;
            },
            expectError: false,
          ),
          (
            name: '[single] > MaxSelect',
            field: (SelectField()
              ..name = 'test'
              ..values = values
              ..maxSelect = 1),
            record: () {
              final Record record = newRecord(collection);
              record.setRaw('test', <String>['a', 'b']);
              return record;
            },
            expectError: true,
          ),
          (
            name: '[multiple] zero field value (not required)',
            field: (SelectField()
              ..name = 'test'
              ..values = values
              ..maxSelect = 2),
            record: () {
              final Record record = newRecord(collection);
              record.setRaw('test', <String>[]);
              return record;
            },
            expectError: false,
          ),
          (
            name: '[multiple] zero field value (required)',
            field: (SelectField()
              ..name = 'test'
              ..values = values
              ..maxSelect = 2
              ..required = true),
            record: () {
              final Record record = newRecord(collection);
              record.setRaw('test', <String>[]);
              return record;
            },
            expectError: true,
          ),
          (
            name: '[multiple] unknown value',
            field: (SelectField()
              ..name = 'test'
              ..values = values
              ..maxSelect = 2),
            record: () {
              final Record record = newRecord(collection);
              record.setRaw('test', <String>['a', 'unknown']);
              return record;
            },
            expectError: true,
          ),
          (
            name: '[multiple] known value',
            field: (SelectField()
              ..name = 'test'
              ..values = values
              ..maxSelect = 2),
            record: () {
              final Record record = newRecord(collection);
              record.setRaw('test', <String>['a', 'b']);
              return record;
            },
            expectError: false,
          ),
          (
            name: '[multiple] > MaxSelect',
            field: (SelectField()
              ..name = 'test'
              ..values = values
              ..maxSelect = 2),
            record: () {
              final Record record = newRecord(collection);
              record.setRaw('test', <String>['a', 'b', 'c']);
              return record;
            },
            expectError: true,
          ),
          (
            name: '[multiple] > MaxSelect (duplicated values)',
            field: (SelectField()
              ..name = 'test'
              ..values = values
              ..maxSelect = 2),
            record: () {
              final Record record = newRecord(collection);
              record.setRaw('test', <String>['a', 'b', 'b', 'a']);
              return record;
            },
            expectError: false,
          ),
        ];

    for (final _SelectFieldValidateValue0 s in scenarios) {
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

  group('SelectFieldValidateSettings', () {
    testDefaultFieldIdValidation(fieldTypeSelect);
    testDefaultFieldNameValidation(fieldTypeSelect);
    testDefaultFieldHelpValidation(fieldTypeSelect);

    final List<_SelectFieldValidateSettings0> scenarios =
        <_SelectFieldValidateSettings0>[
          (
            name: 'zero minimal',
            field: () {
              return (SelectField()
                ..id = 'test'
                ..name = 'test');
            },
            expectErrors: <String>['values'],
          ),
          (
            name: 'MaxSelect > Values length',
            field: () {
              return (SelectField()
                ..id = 'test'
                ..name = 'test'
                ..values = <String>['a', 'b']
                ..maxSelect = 3);
            },
            expectErrors: <String>['maxSelect'],
          ),
          (
            name: 'MaxSelect <= Values length',
            field: () {
              return (SelectField()
                ..id = 'test'
                ..name = 'test'
                ..values = <String>['a', 'b']
                ..maxSelect = 2);
            },
            expectErrors: <String>[],
          ),
        ];

    for (final _SelectFieldValidateSettings0 s in scenarios) {
      test(s.name, () async {
        final TestApp app = await newTestApp();
        addTearDown(app.cleanup);
        final SelectField field = s.field();

        final Collection collection = newBaseCollection('test_collection');
        collection.fields.add(field);

        final Object? errs = await errOf(
          () => field.validateSettings(app, collection),
        );

        testValidationErrors(errs, s.expectErrors);
      });
    }
  });

  group('SelectFieldFindSetter', () {
    final List<String> values = <String>['a', 'b', 'c', 'd'];

    final List<_SelectFieldFindSetter0> scenarios = <_SelectFieldFindSetter0>[
      (
        name: 'no match',
        key: 'example',
        value: 'b',
        field: (SelectField()
          ..name = 'test'
          ..maxSelect = 1
          ..values = values),
        hasSetter: false,
        expected: '',
      ),
      (
        name: 'exact match (single)',
        key: 'test',
        value: 'b',
        field: (SelectField()
          ..name = 'test'
          ..maxSelect = 1
          ..values = values),
        hasSetter: true,
        expected: '"b"',
      ),
      (
        name: 'exact match (multiple)',
        key: 'test',
        value: <String>['a', 'b'],
        field: (SelectField()
          ..name = 'test'
          ..maxSelect = 2
          ..values = values),
        hasSetter: true,
        expected: '["a","b"]',
      ),
      (
        name: 'append (single)',
        key: 'test+',
        value: 'b',
        field: (SelectField()
          ..name = 'test'
          ..maxSelect = 1
          ..values = values),
        hasSetter: true,
        expected: '"b"',
      ),
      (
        name: 'append (multiple)',
        key: 'test+',
        value: <String>['a'],
        field: (SelectField()
          ..name = 'test'
          ..maxSelect = 2
          ..values = values),
        hasSetter: true,
        expected: '["c","d","a"]',
      ),
      (
        name: 'prepend (single)',
        key: '+test',
        value: 'b',
        field: (SelectField()
          ..name = 'test'
          ..maxSelect = 1
          ..values = values),
        hasSetter: true,
        expected: '"d"',
      ),
      (
        name: 'prepend (multiple)',
        key: '+test',
        value: <String>['a'],
        field: (SelectField()
          ..name = 'test'
          ..maxSelect = 2
          ..values = values),
        hasSetter: true,
        expected: '["a","c","d"]',
      ),
      (
        name: 'subtract (single)',
        key: 'test-',
        value: 'd',
        field: (SelectField()
          ..name = 'test'
          ..maxSelect = 1
          ..values = values),
        hasSetter: true,
        expected: '"c"',
      ),
      (
        name: 'subtract (multiple)',
        key: 'test-',
        value: <String>['unknown', 'c'],
        field: (SelectField()
          ..name = 'test'
          ..maxSelect = 2
          ..values = values),
        hasSetter: true,
        expected: '["d"]',
      ),
    ];

    for (final _SelectFieldFindSetter0 s in scenarios) {
      test(s.name, () async {
        final Collection collection = newBaseCollection('test_collection');
        collection.fields.add(s.field);

        final SetterFunc? setter = s.field.findSetter(s.key);

        final bool hasSetter = setter != null;
        if (hasSetter != s.hasSetter) {
          fail('Expected hasSetter ${s.hasSetter}, got $hasSetter');
        }

        if (!hasSetter) {
          return;
        }

        final Record record = newRecord(collection);
        record.setRaw(s.field.name, <String>['c', 'd']);

        setter(record, s.value);

        final String raw = encodeJson(record.get(s.field.name));
        final String rawStr = raw;

        if (rawStr != s.expected) {
          fail('Expected ${s.expected}, got $rawStr');
        }
      });
    }
  });
}
