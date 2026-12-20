// Ported from: core/field_bool_test.go
import 'package:pocketdox/src/core/collection_model.dart';
import 'package:pocketdox/src/core/field.dart';
import 'package:pocketdox/src/core/field_bool.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:test/test.dart';

import '../support/test_app.dart';
import 'field_test.dart';

void main() {
  group('BoolFieldBaseMethods', () {
    testFieldBaseMethods(fieldTypeBool);
  });

  test('BoolFieldColumnType', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final BoolField f = BoolField();

    const String expected = 'BOOLEAN DEFAULT FALSE NOT NULL';

    expect(f.columnType(app), expected);
  });

  group('BoolFieldPrepareValue', () {
    final BoolField f = BoolField();
    final Record record = newRecord(newBaseCollection('test'));

    final List<(Object?, bool)> scenarios = <(Object?, bool)>[
      ('', false),
      ('f', false),
      ('t', true),
      (1, true),
      (0, false),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (Object? raw, bool expected) = scenarios[i];
      test('${i}_$raw', () {
        expect(f.prepareValue(record, raw), expected);
      });
    }
  });

  group('BoolFieldValidateValue', () {
    final Collection collection = newBaseCollection('test_collection');

    final List<
      ({String name, Field field, Record Function() record, bool expectError})
    >
    scenarios =
        <
          ({
            String name,
            Field field,
            Record Function() record,
            bool expectError,
          })
        >[
          (
            name: 'invalid raw value',
            field: BoolField()..name = 'test',
            record: () => newRecord(collection)..setRaw('test', 123),
            expectError: true,
          ),
          (
            name: 'missing field value (non-required)',
            field: BoolField()..name = 'test',
            record: () => newRecord(collection)..setRaw('abc', true),
            expectError: true, // because of failed nil.(bool) cast
          ),
          (
            name: 'missing field value (required)',
            field: BoolField()
              ..name = 'test'
              ..required = true,
            record: () => newRecord(collection)..setRaw('abc', true),
            expectError: true,
          ),
          (
            name: 'false field value (non-required)',
            field: BoolField()..name = 'test',
            record: () => newRecord(collection)..setRaw('test', false),
            expectError: false,
          ),
          (
            name: 'false field value (required)',
            field: BoolField()
              ..name = 'test'
              ..required = true,
            record: () => newRecord(collection)..setRaw('test', false),
            expectError: true,
          ),
          (
            name: 'true field value (required)',
            field: BoolField()
              ..name = 'test'
              ..required = true,
            record: () => newRecord(collection)..setRaw('test', true),
            expectError: false,
          ),
        ];

    for (final ({
          bool expectError,
          Field field,
          String name,
          Record Function() record,
        })
        s
        in scenarios) {
      test(s.name, () async {
        final TestApp app = await newTestApp();
        addTearDown(app.cleanup);

        Object? err;
        try {
          await s.field.validateValue(app, s.record());
        } on Object catch (e) {
          err = e;
        }

        final bool hasErr = err != null;
        expect(
          hasErr,
          s.expectError,
          reason: 'Expected hasErr ${s.expectError}, got $hasErr ($err)',
        );
      });
    }
  });

  group('BoolFieldValidateSettings', () {
    testDefaultFieldIdValidation(fieldTypeBool);
    testDefaultFieldNameValidation(fieldTypeBool);
    testDefaultFieldHelpValidation(fieldTypeBool);
  });
}
