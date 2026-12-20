// Ported from: core/field_editor_test.go

import 'package:pocketdox/src/core/field_editor.dart';
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/collection_model.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:test/test.dart';

import '../support/request.dart';
import '../support/test_app.dart';
import '../support/validation_errors.dart';
import '../support/sprintf.dart';
import 'field_test.dart';

typedef _EditorFieldPrepareValue0 = ({Object? raw, String expected});
typedef _EditorFieldValidateValue0 = ({
  String name,
  EditorField field,
  Record Function() record,
  bool expectError,
});
typedef _EditorFieldValidateSettings0 = ({
  String name,
  EditorField Function() field,
  List<String> expectErrors,
});
typedef _EditorFieldCalculateMaxBodySize0 = ({EditorField field, int expected});

void main() {
  group('EditorFieldBaseMethods', () {
    testFieldBaseMethods(fieldTypeEditor);
  });

  test('EditorFieldColumnType', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final EditorField f = (EditorField());

    final String expected = 'TEXT DEFAULT \'\' NOT NULL';

    {
      final Object v = f.columnType(app);
      if (v != expected) {
        fail('Expected\n$expected\ngot\n$v');
      }
    }
  });

  group('EditorFieldPrepareValue', () {
    final EditorField f = (EditorField());
    final Record record = newRecord(newBaseCollection('test'));

    final List<_EditorFieldPrepareValue0> scenarios =
        <_EditorFieldPrepareValue0>[
          (raw: '', expected: ''),
          (raw: 'test', expected: 'test'),
          (raw: false, expected: 'false'),
          (raw: true, expected: 'true'),
          (raw: 123.456, expected: '123.456'),
        ];

    for (int i = 0; i < scenarios.length; i++) {
      final _EditorFieldPrepareValue0 s = scenarios[i];
      test(sprintf_('%d_%#v', i, s.raw), () async {
        final Object? v = f.prepareValue(record, s.raw);

        final Object? vStr = v;
        final bool ok = vStr is String;
        if (!ok) {
          fail('Expected string instance, got $v');
        }

        if (vStr != s.expected) {
          fail('Expected ${s.expected}, got $v');
        }
      });
    }
  });

  group('EditorFieldValidateValue', () {
    final Collection collection = newBaseCollection('test_collection');

    final List<_EditorFieldValidateValue0> scenarios =
        <_EditorFieldValidateValue0>[
          (
            name: 'invalid raw value',
            field: (EditorField()..name = 'test'),
            record: () {
              final Record record = newRecord(collection);
              record.setRaw('test', 123);
              return record;
            },
            expectError: true,
          ),
          (
            name: 'zero field value (not required)',
            field: (EditorField()..name = 'test'),
            record: () {
              final Record record = newRecord(collection);
              record.setRaw('test', '');
              return record;
            },
            expectError: false,
          ),
          (
            name: 'zero field value (required)',
            field: (EditorField()
              ..name = 'test'
              ..required = true),
            record: () {
              final Record record = newRecord(collection);
              record.setRaw('test', '');
              return record;
            },
            expectError: true,
          ),
          (
            name: 'non-zero field value (required)',
            field: (EditorField()
              ..name = 'test'
              ..required = true),
            record: () {
              final Record record = newRecord(collection);
              record.setRaw('test', 'abc');
              return record;
            },
            expectError: false,
          ),
          (
            name: '> default MaxSize',
            field: (EditorField()
              ..name = 'test'
              ..required = true),
            record: () {
              final Record record = newRecord(collection);
              record.setRaw('test', ('a' * (1 + (5 << 20))));
              return record;
            },
            expectError: true,
          ),
          (
            name: '> MaxSize',
            field: (EditorField()
              ..name = 'test'
              ..required = true
              ..maxSize = 5),
            record: () {
              final Record record = newRecord(collection);
              record.setRaw('test', 'abcdef');
              return record;
            },
            expectError: true,
          ),
          (
            name: '<= MaxSize',
            field: (EditorField()
              ..name = 'test'
              ..required = true
              ..maxSize = 5),
            record: () {
              final Record record = newRecord(collection);
              record.setRaw('test', 'abcde');
              return record;
            },
            expectError: false,
          ),
        ];

    for (final _EditorFieldValidateValue0 s in scenarios) {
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

  group('EditorFieldValidateSettings', () {
    testDefaultFieldIdValidation(fieldTypeEditor);
    testDefaultFieldNameValidation(fieldTypeEditor);
    testDefaultFieldHelpValidation(fieldTypeEditor);

    final Collection collection = newBaseCollection('test_collection');

    final List<_EditorFieldValidateSettings0> scenarios =
        <_EditorFieldValidateSettings0>[
          (
            name: '< 0 MaxSize',
            field: () {
              return (EditorField()
                ..id = 'test'
                ..name = 'test'
                ..maxSize = -1);
            },
            expectErrors: <String>['maxSize'],
          ),
          (
            name: '= 0 MaxSize',
            field: () {
              return (EditorField()
                ..id = 'test'
                ..name = 'test');
            },
            expectErrors: <String>[],
          ),
          (
            name: '> 0 MaxSize',
            field: () {
              return (EditorField()
                ..id = 'test'
                ..name = 'test'
                ..maxSize = 1);
            },
            expectErrors: <String>[],
          ),
          (
            name: 'MaxSize > safe json int',
            field: () {
              return (EditorField()
                ..id = 'test'
                ..name = 'test'
                ..maxSize = 1 << 53);
            },
            expectErrors: <String>['maxSize'],
          ),
        ];

    for (final _EditorFieldValidateSettings0 s in scenarios) {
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

  group('EditorFieldCalculateMaxBodySize', () {
    final List<_EditorFieldCalculateMaxBodySize0> scenarios =
        <_EditorFieldCalculateMaxBodySize0>[
          (field: (EditorField()), expected: defaultEditorFieldMaxSize),
          (field: (EditorField()..maxSize = 10), expected: 10),
        ];

    for (int i = 0; i < scenarios.length; i++) {
      final _EditorFieldCalculateMaxBodySize0 s = scenarios[i];
      test(sprintf_('%d_%d', i, s.field.maxSize), () async {
        final int result = s.field.calculateMaxBodySize();

        if (result != s.expected) {
          fail('Expected ${s.expected}, got $result');
        }
      });
    }
  });
}
