// Ported from: core/field_date_test.go

import 'package:pocketdox/src/core/field_date.dart';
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

typedef _DateFieldPrepareValue0 = ({Object? raw, String expected});
typedef _DateFieldValidateValue0 = ({
  String name,
  DateField field,
  Record Function() record,
  bool expectError,
});
typedef _DateFieldValidateSettings0 = ({
  String name,
  DateField Function() field,
  List<String> expectErrors,
});

void main() {
  group('DateFieldBaseMethods', () {
    testFieldBaseMethods(fieldTypeDate);
  });

  test('DateFieldColumnType', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final DateField f = (DateField());

    final String expected = 'TEXT DEFAULT \'\' NOT NULL';

    {
      final Object v = f.columnType(app);
      if (v != expected) {
        fail('Expected\n$expected\ngot\n$v');
      }
    }
  });

  group('DateFieldPrepareValue', () {
    final DateField f = (DateField());
    final Record record = newRecord(newBaseCollection('test'));

    final List<_DateFieldPrepareValue0> scenarios = <_DateFieldPrepareValue0>[
      (raw: '', expected: ''),
      (raw: 'invalid', expected: ''),
      (raw: '2024-01-01 00:11:22.345Z', expected: '2024-01-01 00:11:22.345Z'),
      (
        raw: DateTime.utc(2024, 1, 2, 3, 4, 5),
        expected: '2024-01-02 03:04:05.000Z',
      ),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final _DateFieldPrepareValue0 s = scenarios[i];
      test(sprintf_('%d_%#v', i, s.raw), () async {
        final Object? v = f.prepareValue(record, s.raw);

        final Object? vDate = v;
        final bool ok = vDate is DateTimeValue;
        if (!ok) {
          fail('Expected DateTimeValue instance, got $v');
        }

        if (vDate.toString() != s.expected) {
          fail('Expected ${s.expected}, got $v');
        }
      });
    }
  });

  group('DateFieldValidateValue', () {
    final Collection collection = newBaseCollection('test_collection');

    final List<_DateFieldValidateValue0> scenarios = <_DateFieldValidateValue0>[
      (
        name: 'invalid raw value',
        field: (DateField()..name = 'test'),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', 123);
          return record;
        },
        expectError: true,
      ),
      (
        name: 'zero field value (not required)',
        field: (DateField()..name = 'test'),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', DateTimeValue.zero);
          return record;
        },
        expectError: false,
      ),
      (
        name: 'zero field value (required)',
        field: (DateField()
          ..name = 'test'
          ..required = true),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', DateTimeValue.zero);
          return record;
        },
        expectError: true,
      ),
      (
        name: 'non-zero field value (required)',
        field: (DateField()
          ..name = 'test'
          ..required = true),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', nowDateTime());
          return record;
        },
        expectError: false,
      ),
    ];

    for (final _DateFieldValidateValue0 s in scenarios) {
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

  group('DateFieldValidateSettings', () {
    testDefaultFieldIdValidation(fieldTypeDate);
    testDefaultFieldNameValidation(fieldTypeDate);
    testDefaultFieldHelpValidation(fieldTypeDate);

    final Collection collection = newBaseCollection('test_collection');

    final List<_DateFieldValidateSettings0> scenarios =
        <_DateFieldValidateSettings0>[
          (
            name: 'zero Min/Max',
            field: () {
              return (DateField()
                ..id = 'test'
                ..name = 'test');
            },
            expectErrors: <String>[],
          ),
          (
            name: 'non-empty Min with empty Max',
            field: () {
              return (DateField()
                ..id = 'test'
                ..name = 'test'
                ..min = nowDateTime());
            },
            expectErrors: <String>[],
          ),
          (
            name: 'empty Min non-empty Max',
            field: () {
              return (DateField()
                ..id = 'test'
                ..name = 'test'
                ..max = nowDateTime());
            },
            expectErrors: <String>[],
          ),
          (
            name: 'Min = Max',
            field: () {
              final DateTimeValue date = nowDateTime();
              return (DateField()
                ..id = 'test'
                ..name = 'test'
                ..min = date
                ..max = date);
            },
            expectErrors: <String>[],
          ),
          (
            name: 'Min > Max',
            field: () {
              DateTimeValue min = nowDateTime();
              DateTimeValue max = min.add(Duration(seconds: -5));
              return (DateField()
                ..id = 'test'
                ..name = 'test'
                ..min = min
                ..max = max);
            },
            expectErrors: <String>[],
          ),
          (
            name: 'Min < Max',
            field: () {
              DateTimeValue max = nowDateTime();
              DateTimeValue min = max.add(Duration(seconds: -5));
              return (DateField()
                ..id = 'test'
                ..name = 'test'
                ..min = min
                ..max = max);
            },
            expectErrors: <String>[],
          ),
        ];

    for (final _DateFieldValidateSettings0 s in scenarios) {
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
