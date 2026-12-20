// Ported from: core/field_email_test.go

import 'package:pocketdox/src/core/field_email.dart';
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/collection_model.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:test/test.dart';

import '../support/request.dart';
import '../support/test_app.dart';
import '../support/validation_errors.dart';
import '../support/sprintf.dart';
import 'field_test.dart';

typedef _EmailFieldPrepareValue0 = ({Object? raw, String expected});
typedef _EmailFieldValidateValue0 = ({
  String name,
  EmailField field,
  Record Function() record,
  bool expectError,
});
typedef _EmailFieldValidateSettings0 = ({
  String name,
  EmailField Function() field,
  List<String> expectErrors,
});

void main() {
  group('EmailFieldBaseMethods', () {
    testFieldBaseMethods(fieldTypeEmail);
  });

  test('EmailFieldColumnType', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final EmailField f = (EmailField());

    final String expected = 'TEXT DEFAULT \'\' NOT NULL';

    {
      final Object v = f.columnType(app);
      if (v != expected) {
        fail('Expected\n$expected\ngot\n$v');
      }
    }
  });

  group('EmailFieldPrepareValue', () {
    final EmailField f = (EmailField());
    final Record record = newRecord(newBaseCollection('test'));

    final List<_EmailFieldPrepareValue0> scenarios = <_EmailFieldPrepareValue0>[
      (raw: '', expected: ''),
      (raw: 'test', expected: 'test'),
      (raw: false, expected: 'false'),
      (raw: true, expected: 'true'),
      (raw: 123.456, expected: '123.456'),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final _EmailFieldPrepareValue0 s = scenarios[i];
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

  group('EmailFieldValidateValue', () {
    final Collection collection = newBaseCollection('test_collection');

    final List<_EmailFieldValidateValue0> scenarios =
        <_EmailFieldValidateValue0>[
          (
            name: 'invalid raw value',
            field: (EmailField()..name = 'test'),
            record: () {
              final Record record = newRecord(collection);
              record.setRaw('test', 123);
              return record;
            },
            expectError: true,
          ),
          (
            name: 'zero field value (not required)',
            field: (EmailField()..name = 'test'),
            record: () {
              final Record record = newRecord(collection);
              record.setRaw('test', '');
              return record;
            },
            expectError: false,
          ),
          (
            name: 'zero field value (required)',
            field: (EmailField()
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
            field: (EmailField()
              ..name = 'test'
              ..required = true),
            record: () {
              final Record record = newRecord(collection);
              record.setRaw('test', 'test@example.com');
              return record;
            },
            expectError: false,
          ),
          (
            name: 'invalid email',
            field: (EmailField()..name = 'test'),
            record: () {
              final Record record = newRecord(collection);
              record.setRaw('test', 'invalid');
              return record;
            },
            expectError: true,
          ),
          (
            name: 'failed onlyDomains',
            field: (EmailField()
              ..name = 'test'
              ..onlyDomains = <String>['example.org', 'example.net']),
            record: () {
              final Record record = newRecord(collection);
              record.setRaw('test', 'test@example.com');
              return record;
            },
            expectError: true,
          ),
          (
            name: 'success onlyDomains',
            field: (EmailField()
              ..name = 'test'
              ..onlyDomains = <String>['example.org', 'example.com']),
            record: () {
              final Record record = newRecord(collection);
              record.setRaw('test', 'test@example.com');
              return record;
            },
            expectError: false,
          ),
          (
            name: 'failed exceptDomains',
            field: (EmailField()
              ..name = 'test'
              ..exceptDomains = <String>['example.org', 'example.com']),
            record: () {
              final Record record = newRecord(collection);
              record.setRaw('test', 'test@example.com');
              return record;
            },
            expectError: true,
          ),
          (
            name: 'success exceptDomains',
            field: (EmailField()
              ..name = 'test'
              ..exceptDomains = <String>['example.org', 'example.net']),
            record: () {
              final Record record = newRecord(collection);
              record.setRaw('test', 'test@example.com');
              return record;
            },
            expectError: false,
          ),
        ];

    for (final _EmailFieldValidateValue0 s in scenarios) {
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

  group('EmailFieldValidateSettings', () {
    testDefaultFieldIdValidation(fieldTypeEmail);
    testDefaultFieldNameValidation(fieldTypeEmail);
    testDefaultFieldHelpValidation(fieldTypeEmail);

    final Collection collection = newBaseCollection('test_collection');

    final List<_EmailFieldValidateSettings0> scenarios =
        <_EmailFieldValidateSettings0>[
          (
            name: 'zero minimal',
            field: () {
              return (EmailField()
                ..id = 'test'
                ..name = 'test');
            },
            expectErrors: <String>[],
          ),
          (
            name: 'both onlyDomains and exceptDomains',
            field: () {
              return (EmailField()
                ..id = 'test'
                ..name = 'test'
                ..onlyDomains = <String>['example.com']
                ..exceptDomains = <String>['example.org']);
            },
            expectErrors: <String>['onlyDomains', 'exceptDomains'],
          ),
          (
            name: 'invalid onlyDomains',
            field: () {
              return (EmailField()
                ..id = 'test'
                ..name = 'test'
                ..onlyDomains = <String>['example.com', 'invalid']);
            },
            expectErrors: <String>['onlyDomains'],
          ),
          (
            name: 'valid onlyDomains',
            field: () {
              return (EmailField()
                ..id = 'test'
                ..name = 'test'
                ..onlyDomains = <String>['example.com', 'example.org']);
            },
            expectErrors: <String>[],
          ),
          (
            name: 'invalid exceptDomains',
            field: () {
              return (EmailField()
                ..id = 'test'
                ..name = 'test'
                ..exceptDomains = <String>['example.com', 'invalid']);
            },
            expectErrors: <String>['exceptDomains'],
          ),
          (
            name: 'valid exceptDomains',
            field: () {
              return (EmailField()
                ..id = 'test'
                ..name = 'test'
                ..exceptDomains = <String>['example.com', 'example.org']);
            },
            expectErrors: <String>[],
          ),
        ];

    for (final _EmailFieldValidateSettings0 s in scenarios) {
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
}
