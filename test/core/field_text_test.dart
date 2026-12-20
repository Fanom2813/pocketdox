// Ported from: core/field_text_test.go

import 'package:pocketdox/src/core/field_text.dart';
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/field.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:test/test.dart';

import '../support/request.dart';
import '../support/test_app.dart';
import '../support/validation_errors.dart';
import '../support/sprintf.dart';
import 'field_test.dart';

typedef _TextFieldPrepareValue0 = ({Object? raw, String expected});
typedef _TextFieldValidateValue0 = ({
  String name,
  TextField field,
  Record Function() record,
  bool expectError,
});
typedef _TextFieldValidateSettings0 = ({
  String name,
  TextField Function() field,
  List<String> expectErrors,
});
typedef _TextFieldAutogenerate0 = ({
  String name,
  String actionName,
  TextField field,
  Record Function() record,
  String expected,
});
typedef _TextFieldFindSetter0 = ({
  String name,
  String key,
  Object? value,
  TextField field,
  bool hasSetter,
  String expected,
});

void main() {
  group('TextFieldBaseMethods', () {
    testFieldBaseMethods(fieldTypeText);
  });

  test('TextFieldColumnType', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final TextField f = (TextField());

    final String expected = 'TEXT DEFAULT \'\' NOT NULL';

    {
      final Object v = f.columnType(app);
      if (v != expected) {
        fail('Expected\n$expected\ngot\n$v');
      }
    }
  });

  group('TextFieldPrepareValue', () {
    final TextField f = (TextField());
    final Record record = newRecord(newBaseCollection('test'));

    final List<_TextFieldPrepareValue0> scenarios = <_TextFieldPrepareValue0>[
      (raw: '', expected: ''),
      (raw: 'test', expected: 'test'),
      (raw: false, expected: 'false'),
      (raw: true, expected: 'true'),
      (raw: 123.456, expected: '123.456'),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final _TextFieldPrepareValue0 s = scenarios[i];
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

  group('TextFieldValidateValue', () {
    // Go creates the app before the table, here it is created before the first test of the group
    late final TestApp app;
    late final Collection collection;
    late final Record existingRecord;
    setUpAll(() async {
      app = await newTestApp();
      collection = app.findCollectionByNameOrId('demo1');
      existingRecord = app.findFirstRecordByFilter(collection, 'id != \'\'');
    });
    tearDownAll(() => app.cleanup());

    final List<_TextFieldValidateValue0> scenarios = <_TextFieldValidateValue0>[
      (
        name: 'invalid raw value',
        field: (TextField()..name = 'test'),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', 123);
          return record;
        },
        expectError: true,
      ),
      (
        name: 'zero field value (not required)',
        field: (TextField()
          ..name = 'test'
          ..pattern = '\\d+'
          ..min = 10
          ..max = 100),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', '');
          return record;
        },
        expectError: false,
      ),
      (
        name: 'zero field value (required)',
        field: (TextField()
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
        field: (TextField()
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
        name: 'special forbidden character / (non-primaryKey)',
        field: (TextField()
          ..name = 'test'
          ..primaryKey = false),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', 'abc/');
          return record;
        },
        expectError: false,
      ),
      (
        name: 'special forbidden character \\ (non-primaryKey)',
        field: (TextField()
          ..name = 'test'
          ..primaryKey = false),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', 'abc\\');
          return record;
        },
        expectError: false,
      ),
      (
        name: 'special forbidden character . (non-primaryKey)',
        field: (TextField()
          ..name = 'test'
          ..primaryKey = false),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', 'abc.');
          return record;
        },
        expectError: false,
      ),
      (
        name: 'special forbidden character \' \' (non-primaryKey)',
        field: (TextField()
          ..name = 'test'
          ..primaryKey = false),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', 'ab c');
          return record;
        },
        expectError: false,
      ),
      (
        name: 'special forbidden character * (non-primaryKey)',
        field: (TextField()
          ..name = 'test'
          ..primaryKey = false),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', 'abc*');
          return record;
        },
        expectError: false,
      ),
      (
        name: 'special forbidden character / (primaryKey)',
        field: (TextField()
          ..name = 'test'
          ..primaryKey = true),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', 'abc/');
          return record;
        },
        expectError: true,
      ),
      (
        name: 'special forbidden character \\ (primaryKey)',
        field: (TextField()
          ..name = 'test'
          ..primaryKey = true),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', 'abc\\');
          return record;
        },
        expectError: true,
      ),
      (
        name: 'special forbidden character . (primaryKey)',
        field: (TextField()
          ..name = 'test'
          ..primaryKey = true),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', 'abc.');
          return record;
        },
        expectError: true,
      ),
      (
        name: 'special forbidden character \' \' (primaryKey)',
        field: (TextField()
          ..name = 'test'
          ..primaryKey = true),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', 'ab c');
          return record;
        },
        expectError: true,
      ),
      (
        name: 'special forbidden character * (primaryKey; used in the realtime events too)',
        field: (TextField()
          ..name = 'test'
          ..primaryKey = true),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', 'abc*');
          return record;
        },
        expectError: true,
      ),
      (
        name: 'reserved pk literal (non-primaryKey)',
        field: (TextField()
          ..name = 'test'
          ..primaryKey = false),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', 'aUx');
          return record;
        },
        expectError: false,
      ),
      (
        name: 'reserved pk literal (primaryKey)',
        field: (TextField()
          ..name = 'test'
          ..primaryKey = true),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', 'aUx');
          return record;
        },
        expectError: true,
      ),
      (
        name: 'reserved pk literal (non-exact match, primaryKey)',
        field: (TextField()
          ..name = 'test'
          ..primaryKey = true),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', 'aUx-');
          return record;
        },
        expectError: false,
      ),
      (
        name: 'zero field value (primaryKey)',
        field: (TextField()
          ..name = 'test'
          ..primaryKey = true),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', '');
          return record;
        },
        expectError: true,
      ),
      (
        name: 'non-zero field value (primaryKey)',
        field: (TextField()
          ..name = 'test'
          ..primaryKey = true),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', 'abcd');
          return record;
        },
        expectError: false,
      ),
      (
        name: 'case-insensitive duplicated primary key check',
        field: (TextField()
          ..name = 'test'
          ..primaryKey = true),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', existingRecord.id.toUpperCase());
          return record;
        },
        expectError: true,
      ),
      (
        name: '< min',
        field: (TextField()
          ..name = 'test'
          ..min = 4),
        record: () {
          final Record record = newRecord(collection);

          record.setRaw('test', 'абв');
          return record;
        },
        expectError: true,
      ),
      (
        name: '>= min',
        field: (TextField()
          ..name = 'test'
          ..min = 3),
        record: () {
          final Record record = newRecord(collection);

          record.setRaw('test', 'абв');
          return record;
        },
        expectError: false,
      ),
      (
        name: '> default max',
        field: (TextField()..name = 'test'),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', ('a' * (5001)));
          return record;
        },
        expectError: true,
      ),
      (
        name: '<= default max',
        field: (TextField()..name = 'test'),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', ('a' * (500)));
          return record;
        },
        expectError: false,
      ),
      (
        name: '> max',
        field: (TextField()
          ..name = 'test'
          ..max = 2),
        record: () {
          final Record record = newRecord(collection);

          record.setRaw('test', 'абв');
          return record;
        },
        expectError: true,
      ),
      (
        name: '<= max',
        field: (TextField()
          ..name = 'test'
          ..min = 3),
        record: () {
          final Record record = newRecord(collection);

          record.setRaw('test', 'абв');
          return record;
        },
        expectError: false,
      ),
      (
        name: 'mismatched pattern',
        field: (TextField()
          ..name = 'test'
          ..pattern = '\\d+'),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', 'abc');
          return record;
        },
        expectError: true,
      ),
      (
        name: 'matched pattern',
        field: (TextField()
          ..name = 'test'
          ..pattern = '\\d+'),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', '123');
          return record;
        },
        expectError: false,
      ),
    ];

    for (final _TextFieldValidateValue0 s in scenarios) {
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

  group('TextFieldValidateSettings', () {
    testDefaultFieldIdValidation(fieldTypeText);
    testDefaultFieldNameValidation(fieldTypeText);
    testDefaultFieldHelpValidation(fieldTypeText);

    final List<_TextFieldValidateSettings0> scenarios =
        <_TextFieldValidateSettings0>[
          (
            name: 'zero minimal',
            field: () {
              return (TextField()
                ..id = 'test'
                ..name = 'test');
            },
            expectErrors: <String>[],
          ),
          (
            name: 'primaryKey without required',
            field: () {
              return (TextField()
                ..id = 'test'
                ..name = 'id'
                ..primaryKey = true
                ..pattern = '\\d+');
            },
            expectErrors: <String>['required'],
          ),
          (
            name: 'primaryKey without pattern',
            field: () {
              return (TextField()
                ..id = 'test'
                ..name = 'id'
                ..primaryKey = true
                ..required = true);
            },
            expectErrors: <String>['pattern'],
          ),
          (
            name: 'primaryKey with hidden',
            field: () {
              return (TextField()
                ..id = 'test'
                ..name = 'id'
                ..required = true
                ..primaryKey = true
                ..hidden = true
                ..pattern = '\\d+');
            },
            expectErrors: <String>['hidden'],
          ),
          (
            name: 'primaryKey with name != id',
            field: () {
              return (TextField()
                ..id = 'test'
                ..name = 'test'
                ..primaryKey = true
                ..required = true
                ..pattern = '\\d+');
            },
            expectErrors: <String>['name'],
          ),
          (
            name: 'multiple primaryKey fields',
            field: () {
              return (TextField()
                ..id = 'test2'
                ..name = 'id'
                ..primaryKey = true
                ..pattern = '\\d+'
                ..required = true);
            },
            expectErrors: <String>['primaryKey'],
          ),
          (
            name: 'invalid pattern',
            field: () {
              return (TextField()
                ..id = 'test2'
                ..name = 'id'
                ..pattern = '(invalid');
            },
            expectErrors: <String>['pattern'],
          ),
          (
            name: 'valid pattern',
            field: () {
              return (TextField()
                ..id = 'test2'
                ..name = 'id'
                ..pattern = '\\d+');
            },
            expectErrors: <String>[],
          ),
          (
            name: 'invalid autogeneratePattern',
            field: () {
              return (TextField()
                ..id = 'test2'
                ..name = 'id'
                ..autogeneratePattern = '(invalid');
            },
            expectErrors: <String>['autogeneratePattern'],
          ),
          (
            name: 'valid autogeneratePattern',
            field: () {
              return (TextField()
                ..id = 'test2'
                ..name = 'id'
                ..autogeneratePattern = '[a-z]+');
            },
            expectErrors: <String>[],
          ),
          (
            name: 'conflicting pattern and autogeneratePattern',
            field: () {
              return (TextField()
                ..id = 'test2'
                ..name = 'id'
                ..pattern = '\\d+'
                ..autogeneratePattern = '[a-z]+');
            },
            expectErrors: <String>['autogeneratePattern'],
          ),
          (
            name: 'Max > safe json int',
            field: () {
              return (TextField()
                ..id = 'test'
                ..name = 'test'
                ..max = 1 << 53);
            },
            expectErrors: <String>['max'],
          ),
          (
            name: 'Max < 0',
            field: () {
              return (TextField()
                ..id = 'test'
                ..name = 'test'
                ..max = -1);
            },
            expectErrors: <String>['max'],
          ),
          (
            name: 'Min > safe json int',
            field: () {
              return (TextField()
                ..id = 'test'
                ..name = 'test'
                ..min = 1 << 53);
            },
            expectErrors: <String>['min'],
          ),
          (
            name: 'Min < 0',
            field: () {
              return (TextField()
                ..id = 'test'
                ..name = 'test'
                ..min = -1);
            },
            expectErrors: <String>['min'],
          ),
        ];

    for (final _TextFieldValidateSettings0 s in scenarios) {
      test(s.name, () async {
        final TestApp app = await newTestApp();
        addTearDown(app.cleanup);
        final TextField field = s.field();

        final Collection collection = newBaseCollection('test_collection');
        // set a dummy known id so that it can be replaced
        collection.fields.getByName('id')!.id = 'test';
        collection.fields.add(field);

        final Object? errs = await errOf(
          () => field.validateSettings(app, collection),
        );

        testValidationErrors(errs, s.expectErrors);
      });
    }
  });

  group('TextFieldAutogenerate', () {
    final Collection collection = newBaseCollection('test_collection');

    final List<_TextFieldAutogenerate0> scenarios = <_TextFieldAutogenerate0>[
      (
        name: 'non-matching action',
        actionName: interceptorActionUpdate,
        field: (TextField()
          ..name = 'test'
          ..autogeneratePattern = 'abc'),
        record: () {
          return newRecord(collection);
        },
        expected: '',
      ),
      (
        name: 'matching action (create)',
        actionName: interceptorActionCreate,
        field: (TextField()
          ..name = 'test'
          ..autogeneratePattern = 'abc'),
        record: () {
          return newRecord(collection);
        },
        expected: 'abc',
      ),
      (
        name: 'matching action (validate)',
        actionName: interceptorActionValidate,
        field: (TextField()
          ..name = 'test'
          ..autogeneratePattern = 'abc'),
        record: () {
          return newRecord(collection);
        },
        expected: 'abc',
      ),
      (
        name: 'existing non-zero value',
        actionName: interceptorActionCreate,
        field: (TextField()
          ..name = 'test'
          ..autogeneratePattern = 'abc'),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', '123');
          return record;
        },
        expected: '123',
      ),
      (
        name: 'non-new record',
        actionName: interceptorActionValidate,
        field: (TextField()
          ..name = 'test'
          ..autogeneratePattern = 'abc'),
        record: () {
          final Record record = newRecord(collection);
          record.id = 'test';
          record.postScan();
          return record;
        },
        expected: '',
      ),
    ];

    for (final _TextFieldAutogenerate0 s in scenarios) {
      test(s.name, () async {
        final TestApp app = await newTestApp();
        addTearDown(app.cleanup);
        int actionCalls = 0;
        final Record record = s.record();

        s.field.intercept(app, record, s.actionName, () async {
          actionCalls++;
          return;
        });

        if (actionCalls != 1) {
          fail('Expected actionCalls 1, got $actionCalls');
        }

        final String v = record.getString(s.field.name);
        if (v != s.expected) {
          fail('Expected value ${s.expected}, got $v');
        }
      });
    }
  });

  group('TextFieldFindSetter', () {
    final List<_TextFieldFindSetter0> scenarios = <_TextFieldFindSetter0>[
      (
        name: 'no match',
        key: 'example',
        value: 'abc',
        field: (TextField()
          ..name = 'test'
          ..autogeneratePattern = 'test'),
        hasSetter: false,
        expected: '',
      ),
      (
        name: 'exact match',
        key: 'test',
        value: 'abc',
        field: (TextField()
          ..name = 'test'
          ..autogeneratePattern = 'test'),
        hasSetter: true,
        expected: 'abc',
      ),
      (
        name: 'autogenerate modifier',
        key: 'test:autogenerate',
        value: 'abc',
        field: (TextField()
          ..name = 'test'
          ..autogeneratePattern = 'test'),
        hasSetter: true,
        expected: 'abctest',
      ),
      (
        name: 'autogenerate modifier without AutogeneratePattern option',
        key: 'test:autogenerate',
        value: 'abc',
        field: (TextField()..name = 'test'),
        hasSetter: true,
        expected: 'abc',
      ),
    ];

    for (final _TextFieldFindSetter0 s in scenarios) {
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

        setter(record, s.value);

        final String result = record.getString(s.field.name);

        if (result != s.expected) {
          fail('Expected ${s.expected}, got $result');
        }
      });
    }
  });
}
