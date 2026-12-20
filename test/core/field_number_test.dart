// Ported from: core/field_number_test.go

import 'package:pocketdox/src/core/field_number.dart';
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/collection_model.dart';
import 'package:pocketdox/src/core/field.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:test/test.dart';

import '../support/request.dart';
import '../support/test_app.dart';
import '../support/validation_errors.dart';
import '../support/sprintf.dart';
import 'field_test.dart';

typedef _NumberFieldPrepareValue0 = ({Object? raw, double expected});
typedef _NumberFieldValidateValue0 = ({
  String name,
  Field field,
  Record Function() record,
  bool expectError,
});
typedef _NumberFieldValidateSettings0 = ({
  String name,
  Field Function() field,
  List<String> expectErrors,
});

void main() {
  group('NumberFieldBaseMethods', () {
    testFieldBaseMethods(fieldTypeNumber);
  });

  test('NumberFieldColumnType', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final NumberField f = (NumberField());

    final String expected = 'NUMERIC DEFAULT 0 NOT NULL';

    {
      final Object v = f.columnType(app);
      if (v != expected) {
        fail('Expected\n$expected\ngot\n$v');
      }
    }
  });

  group('NumberFieldPrepareValue', () {
    final NumberField f = (NumberField());
    final Record record = newRecord(newBaseCollection('test'));

    final List<_NumberFieldPrepareValue0> scenarios =
        <_NumberFieldPrepareValue0>[
          (raw: '', expected: 0),
          (raw: 'test', expected: 0),
          (raw: false, expected: 0),
          (raw: true, expected: 1),
          (raw: -2, expected: -2),
          (raw: 123.456, expected: 123.456),
        ];

    for (int i = 0; i < scenarios.length; i++) {
      final _NumberFieldPrepareValue0 s = scenarios[i];
      test(sprintf_('%d_%#v', i, s.raw), () async {
        final Object? vRaw = f.prepareValue(record, s.raw);

        final Object? v = vRaw;
        final bool ok = v is num;
        if (!ok) {
          fail('Expected float64 instance, got $v');
        }

        if (v != s.expected) {
          fail('Expected ${s.expected}, got $v');
        }
      });
    }
  });

  group('NumberFieldValidateValue', () {
    final Collection collection = newBaseCollection('test_collection');

    final List<_NumberFieldValidateValue0> scenarios =
        <_NumberFieldValidateValue0>[
          (
            name: 'invalid raw value',
            field: (NumberField()..name = 'test'),
            record: () {
              final Record record = newRecord(collection);
              record.setRaw('test', '123');
              return record;
            },
            expectError: true,
          ),
          (
            name: 'zero field value (not required)',
            field: (NumberField()..name = 'test'),
            record: () {
              final Record record = newRecord(collection);
              record.setRaw('test', 0.0);
              return record;
            },
            expectError: false,
          ),
          (
            name: 'zero field value (required)',
            field: (NumberField()
              ..name = 'test'
              ..required = true),
            record: () {
              final Record record = newRecord(collection);
              record.setRaw('test', 0.0);
              return record;
            },
            expectError: true,
          ),
          (
            name: 'non-zero field value (required)',
            field: (NumberField()
              ..name = 'test'
              ..required = true),
            record: () {
              final Record record = newRecord(collection);
              record.setRaw('test', 123.0);
              return record;
            },
            expectError: false,
          ),
          (
            name: 'decimal with onlyInt',
            field: (NumberField()
              ..name = 'test'
              ..onlyInt = true),
            record: () {
              final Record record = newRecord(collection);
              record.setRaw('test', 123.456);
              return record;
            },
            expectError: true,
          ),
          (
            name: 'int with onlyInt',
            field: (NumberField()
              ..name = 'test'
              ..onlyInt = true),
            record: () {
              final Record record = newRecord(collection);
              record.setRaw('test', 123.0);
              return record;
            },
            expectError: false,
          ),
          (
            name: '< min',
            field: (NumberField()
              ..name = 'test'
              ..min = (2.0)),
            record: () {
              final Record record = newRecord(collection);
              record.setRaw('test', 1.0);
              return record;
            },
            expectError: true,
          ),
          (
            name: '>= min',
            field: (NumberField()
              ..name = 'test'
              ..min = (2.0)),
            record: () {
              final Record record = newRecord(collection);
              record.setRaw('test', 2.0);
              return record;
            },
            expectError: false,
          ),
          (
            name: '> max',
            field: (NumberField()
              ..name = 'test'
              ..max = (2.0)),
            record: () {
              final Record record = newRecord(collection);
              record.setRaw('test', 3.0);
              return record;
            },
            expectError: true,
          ),
          (
            name: '<= max',
            field: (NumberField()
              ..name = 'test'
              ..max = (2.0)),
            record: () {
              final Record record = newRecord(collection);
              record.setRaw('test', 2.0);
              return record;
            },
            expectError: false,
          ),
          (
            name: 'infinity',
            field: (NumberField()..name = 'test'),
            record: () {
              final Record record = newRecord(collection);
              record.set('test', 'Inf');
              return record;
            },
            expectError: true,
          ),
          (
            name: 'NaN',
            field: (NumberField()..name = 'test'),
            record: () {
              final Record record = newRecord(collection);
              record.set('test', 'NaN');
              return record;
            },
            expectError: true,
          ),
        ];

    for (final _NumberFieldValidateValue0 s in scenarios) {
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

  group('NumberFieldValidateSettings', () {
    testDefaultFieldIdValidation(fieldTypeNumber);
    testDefaultFieldNameValidation(fieldTypeNumber);
    testDefaultFieldHelpValidation(fieldTypeNumber);

    final Collection collection = newBaseCollection('test_collection');

    final List<_NumberFieldValidateSettings0> scenarios =
        <_NumberFieldValidateSettings0>[
          (
            name: 'zero',
            field: () {
              return (NumberField()
                ..id = 'test'
                ..name = 'test');
            },
            expectErrors: <String>[],
          ),
          (
            name: 'decimal min',
            field: () {
              return (NumberField()
                ..id = 'test'
                ..name = 'test'
                ..min = (1.2));
            },
            expectErrors: <String>[],
          ),
          (
            name: 'decimal min (onlyInt)',
            field: () {
              return (NumberField()
                ..id = 'test'
                ..name = 'test'
                ..onlyInt = true
                ..min = (1.2));
            },
            expectErrors: <String>['min'],
          ),
          (
            name: 'int min (onlyInt)',
            field: () {
              return (NumberField()
                ..id = 'test'
                ..name = 'test'
                ..onlyInt = true
                ..min = (1.0));
            },
            expectErrors: <String>[],
          ),
          (
            name: 'decimal max',
            field: () {
              return (NumberField()
                ..id = 'test'
                ..name = 'test'
                ..max = (1.2));
            },
            expectErrors: <String>[],
          ),
          (
            name: 'decimal max (onlyInt)',
            field: () {
              return (NumberField()
                ..id = 'test'
                ..name = 'test'
                ..onlyInt = true
                ..max = (1.2));
            },
            expectErrors: <String>['max'],
          ),
          (
            name: 'int max (onlyInt)',
            field: () {
              return (NumberField()
                ..id = 'test'
                ..name = 'test'
                ..onlyInt = true
                ..max = (1.0));
            },
            expectErrors: <String>[],
          ),
          (
            name: 'min > max (0)',
            field: () {
              return (NumberField()
                ..id = 'test'
                ..name = 'test'
                ..min = (2.0)
                ..max = (0.0));
            },
            expectErrors: <String>['max'],
          ),
          (
            name: 'min (0) > max',
            field: () {
              return (NumberField()
                ..id = 'test'
                ..name = 'test'
                ..min = (0.0)
                ..max = (-1.0));
            },
            expectErrors: <String>['max'],
          ),
          (
            name: 'min == max',
            field: () {
              return (NumberField()
                ..id = 'test'
                ..name = 'test'
                ..min = (2.0)
                ..max = (2.0));
            },
            expectErrors: <String>[],
          ),
          (
            name: 'min < max',
            field: () {
              return (NumberField()
                ..id = 'test'
                ..name = 'test'
                ..min = (2.0)
                ..max = (3.0));
            },
            expectErrors: <String>[],
          ),
        ];

    for (final _NumberFieldValidateSettings0 s in scenarios) {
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

  group('NumberFieldFindSetter', () {
    final NumberField field = (NumberField()..name = 'test');

    final Collection collection = newBaseCollection('test_collection');
    collection.fields.add(field);

    test('no match', () async {
      SetterFunc? f = field.findSetter('abc');
      if (f != null) {
        fail('Expected nil setter');
      }
    });

    test('direct name match', () async {
      final SetterFunc? f = field.findSetter('test');
      if (f == null) {
        fail('Expected non-nil setter');
      }

      Record record = newRecord(collection);
      record.setRaw('test', 2.0);

      // should be casted
      f(record, '123.456');

      {
        final Object? v = record.get('test');
        if (v != 123.456) {
          fail('Expected ${123.456}, got $v');
        }
      }
    });

    test('name+ match', () async {
      final SetterFunc? f = field.findSetter('test+');
      if (f == null) {
        fail('Expected non-nil setter');
      }

      final Record record = newRecord(collection);
      record.setRaw('test', 2.0);

      // should be casted and appended to the existing value
      f(record, '1.5');

      {
        final Object? v = record.get('test');
        if (v != 3.5) {
          fail('Expected ${3.5}, got $v');
        }
      }
    });

    test('name- match', () async {
      final SetterFunc? f = field.findSetter('test-');
      if (f == null) {
        fail('Expected non-nil setter');
      }

      final Record record = newRecord(collection);
      record.setRaw('test', 2.0);

      // should be casted and subtracted from the existing value
      f(record, '1.5');

      {
        final Object? v = record.get('test');
        if (v != 0.5) {
          fail('Expected ${0.5}, got $v');
        }
      }
    });
  });
}
