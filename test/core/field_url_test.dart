// Ported from: core/field_url_test.go

import 'package:pocketdox/src/core/field_url.dart';
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/collection_model.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:test/test.dart';

import '../support/request.dart';
import '../support/test_app.dart';
import '../support/validation_errors.dart';
import '../support/sprintf.dart';
import 'field_test.dart';

typedef _URLFieldPrepareValue0 = ({Object? raw, String expected});
typedef _URLFieldValidateValue0 = ({
  String name,
  URLField field,
  Record Function() record,
  bool expectError,
});
typedef _URLFieldValidateSettings0 = ({
  String name,
  URLField Function() field,
  List<String> expectErrors,
});

void main() {
  group('URLFieldBaseMethods', () {
    testFieldBaseMethods(fieldTypeURL);
  });

  test('URLFieldColumnType', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final URLField f = (URLField());

    final String expected = 'TEXT DEFAULT \'\' NOT NULL';

    {
      final Object v = f.columnType(app);
      if (v != expected) {
        fail('Expected\n$expected\ngot\n$v');
      }
    }
  });

  group('URLFieldPrepareValue', () {
    final URLField f = (URLField());
    final Record record = newRecord(newBaseCollection('test'));

    final List<_URLFieldPrepareValue0> scenarios = <_URLFieldPrepareValue0>[
      (raw: '', expected: ''),
      (raw: 'test', expected: 'test'),
      (raw: false, expected: 'false'),
      (raw: true, expected: 'true'),
      (raw: 123.456, expected: '123.456'),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final _URLFieldPrepareValue0 s = scenarios[i];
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

  group('URLFieldValidateValue', () {
    final Collection collection = newBaseCollection('test_collection');

    final List<_URLFieldValidateValue0> scenarios = <_URLFieldValidateValue0>[
      (
        name: 'invalid raw value',
        field: (URLField()..name = 'test'),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', 123);
          return record;
        },
        expectError: true,
      ),
      (
        name: 'zero field value (not required)',
        field: (URLField()..name = 'test'),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', '');
          return record;
        },
        expectError: false,
      ),
      (
        name: 'zero field value (required)',
        field: (URLField()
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
        field: (URLField()
          ..name = 'test'
          ..required = true),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', 'https://example.com');
          return record;
        },
        expectError: false,
      ),
      (
        name: 'invalid url',
        field: (URLField()..name = 'test'),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', 'invalid');
          return record;
        },
        expectError: true,
      ),
      (
        name: 'failed onlyDomains',
        field: (URLField()
          ..name = 'test'
          ..onlyDomains = <String>['example.org', 'example.net']),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', 'https://example.com');
          return record;
        },
        expectError: true,
      ),
      (
        name: 'success onlyDomains',
        field: (URLField()
          ..name = 'test'
          ..onlyDomains = <String>['example.org', 'example.com']),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', 'https://example.com');
          return record;
        },
        expectError: false,
      ),
      (
        name: 'failed exceptDomains',
        field: (URLField()
          ..name = 'test'
          ..exceptDomains = <String>['example.org', 'example.com']),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', 'https://example.com');
          return record;
        },
        expectError: true,
      ),
      (
        name: 'success exceptDomains',
        field: (URLField()
          ..name = 'test'
          ..exceptDomains = <String>['example.org', 'example.net']),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', 'https://example.com');
          return record;
        },
        expectError: false,
      ),
    ];

    for (final _URLFieldValidateValue0 s in scenarios) {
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

  group('URLFieldValidateSettings', () {
    testDefaultFieldIdValidation(fieldTypeURL);
    testDefaultFieldNameValidation(fieldTypeURL);
    testDefaultFieldHelpValidation(fieldTypeURL);

    final Collection collection = newBaseCollection('test_collection');

    final List<_URLFieldValidateSettings0> scenarios =
        <_URLFieldValidateSettings0>[
          (
            name: 'zero minimal',
            field: () {
              return (URLField()
                ..id = 'test'
                ..name = 'test');
            },
            expectErrors: <String>[],
          ),
          (
            name: 'both onlyDomains and exceptDomains',
            field: () {
              return (URLField()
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
              return (URLField()
                ..id = 'test'
                ..name = 'test'
                ..onlyDomains = <String>['example.com', 'invalid']);
            },
            expectErrors: <String>['onlyDomains'],
          ),
          (
            name: 'valid onlyDomains',
            field: () {
              return (URLField()
                ..id = 'test'
                ..name = 'test'
                ..onlyDomains = <String>['example.com', 'example.org']);
            },
            expectErrors: <String>[],
          ),
          (
            name: 'invalid exceptDomains',
            field: () {
              return (URLField()
                ..id = 'test'
                ..name = 'test'
                ..exceptDomains = <String>['example.com', 'invalid']);
            },
            expectErrors: <String>['exceptDomains'],
          ),
          (
            name: 'valid exceptDomains',
            field: () {
              return (URLField()
                ..id = 'test'
                ..name = 'test'
                ..exceptDomains = <String>['example.com', 'example.org']);
            },
            expectErrors: <String>[],
          ),
        ];

    for (final _URLFieldValidateSettings0 s in scenarios) {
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
