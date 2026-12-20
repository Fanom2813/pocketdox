// Ported from: core/field_autodate_test.go

import 'package:pocketdox/src/core/field_autodate.dart';
import 'package:pocketdox/src/core/record_model_superusers.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/field.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/tools/types/types.dart';
import 'package:pocketdox/src/core/errors.dart';
import 'package:pocketdox/src/tools/hook/hook.dart';
import 'package:test/test.dart';

import '../support/request.dart';
import '../support/test_app.dart';
import '../support/validation_errors.dart';
import '../support/sprintf.dart';
import 'field_test.dart';

typedef _AutodateFieldPrepareValue0 = ({Object? raw, String expected});
typedef _AutodateFieldValidateValue0 = ({
  String name,
  AutodateField field,
  Record Function() record,
  bool expectError,
});
typedef _AutodateFieldValidateSettings0 = ({
  String name,
  AutodateField Function() field,
  List<String> expectErrors,
});
typedef _AutodateFieldIntercept0 = ({
  String name,
  String actionName,
  AutodateField field,
  Record Function() record,
  String expected,
});

String _cutMilliseconds(String datetime) {
  if (datetime.length > 19) {
    return datetime.substring(0, 19);
  }
  return datetime;
}

void main() {
  group('AutodateFieldBaseMethods', () {
    testFieldBaseMethods(fieldTypeAutodate);
  });

  test('AutodateFieldColumnType', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final AutodateField f = (AutodateField());

    final String expected = 'TEXT DEFAULT \'\' NOT NULL';

    {
      final Object v = f.columnType(app);
      if (v != expected) {
        fail('Expected\n$expected\ngot\n$v');
      }
    }
  });

  group('AutodateFieldPrepareValue', () {
    final AutodateField f = (AutodateField());
    final Record record = newRecord(newBaseCollection('test'));

    final List<_AutodateFieldPrepareValue0> scenarios =
        <_AutodateFieldPrepareValue0>[
          (raw: '', expected: ''),
          (raw: 'invalid', expected: ''),
          (
            raw: '2024-01-01 00:11:22.345Z',
            expected: '2024-01-01 00:11:22.345Z',
          ),
          (
            raw: DateTime.utc(2024, 1, 2, 3, 4, 5),
            expected: '2024-01-02 03:04:05.000Z',
          ),
        ];

    for (int i = 0; i < scenarios.length; i++) {
      final _AutodateFieldPrepareValue0 s = scenarios[i];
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

  group('AutodateFieldValidateValue', () {
    final Collection collection = newBaseCollection('test_collection');

    final List<_AutodateFieldValidateValue0> scenarios =
        <_AutodateFieldValidateValue0>[
          (
            name: 'invalid raw value',
            field: (AutodateField()..name = 'test'),
            record: () {
              final Record record = newRecord(collection);
              record.setRaw('test', 123);
              return record;
            },
            expectError: false,
          ),
          (
            name: 'missing field value',
            field: (AutodateField()..name = 'test'),
            record: () {
              final Record record = newRecord(collection);
              record.setRaw('abc', true);
              return record;
            },
            expectError: false,
          ),
          (
            name: 'existing field value',
            field: (AutodateField()..name = 'test'),
            record: () {
              final Record record = newRecord(collection);
              record.setRaw('test', nowDateTime());
              return record;
            },
            expectError: false,
          ),
        ];

    for (final _AutodateFieldValidateValue0 s in scenarios) {
      test(s.name, () async {
        Object? err;
        final TestApp app = await newTestApp();
        addTearDown(app.cleanup);
        err = await errOf(() => s.field.validateValue(app, s.record()));

        final bool hasErr = err != null;
        if (hasErr != s.expectError) {
          fail('Expected hasErr ${s.expectError}, got $hasErr ($err)');
        }
      });
    }
  });

  group('AutodateFieldValidateSettings', () {
    late final TestApp app;
    late final Collection superusers;
    setUpAll(() async {
      app = await newTestApp();
      superusers = app.findCollectionByNameOrId(collectionNameSuperusers);
    });
    tearDownAll(() => app.cleanup());
    testDefaultFieldIdValidation(fieldTypeAutodate);
    testDefaultFieldNameValidation(fieldTypeAutodate);

    final List<_AutodateFieldValidateSettings0> scenarios =
        <_AutodateFieldValidateSettings0>[
          (
            name: 'empty onCreate and onUpdate',
            field: () {
              return (AutodateField()
                ..id = 'test'
                ..name = 'test');
            },
            expectErrors: <String>['onCreate', 'onUpdate'],
          ),
          (
            name: 'with onCreate',
            field: () {
              return (AutodateField()
                ..id = 'test'
                ..name = 'test'
                ..onCreate = true);
            },
            expectErrors: <String>[],
          ),
          (
            name: 'with onUpdate',
            field: () {
              return (AutodateField()
                ..id = 'test'
                ..name = 'test'
                ..onUpdate = true);
            },
            expectErrors: <String>[],
          ),
          (
            name: 'change of a system autodate field',
            field: () {
              final AutodateField created =
                  superusers.fields.getByName('created') as AutodateField;
              created.onCreate = !created.onCreate;
              created.onUpdate = !created.onUpdate;
              return created;
            },
            expectErrors: <String>['onCreate', 'onUpdate'],
          ),
        ];

    for (final _AutodateFieldValidateSettings0 s in scenarios) {
      test(s.name, () async {
        final Object? errs = await errOf(
          () => s.field().validateSettings(app, superusers),
        );

        testValidationErrors(errs, s.expectErrors);
      });
    }
  });

  group('AutodateFieldFindSetter', () {
    final AutodateField field = (AutodateField()..name = 'test');

    final Collection collection = newBaseCollection('test_collection');
    collection.fields.add(field);

    final DateTimeValue initialDate = parseDateTime('2024-01-02 03:04:05.789Z');

    final Record record = newRecord(collection);
    record.setRaw('test', initialDate);

    test('no matching setter', () async {
      SetterFunc? f = field.findSetter('abc');
      if (f != null) {
        fail('Expected nil setter');
      }
    });

    test('matching setter', () async {
      final SetterFunc? f = field.findSetter('test');
      if (f == null) {
        fail('Expected non-nil setter');
      }

      // should be ignored
      f(record, nowDateTime());

      {
        final Object v = record.getString('test');
        if (v != '2024-01-02 03:04:05.789Z') {
          fail('Expected no value change, got $v');
        }
      }
    });
  });

  group('AutodateFieldIntercept', () {
    final DateTimeValue initialDate = parseDateTime('2024-01-02 03:04:05.789Z');

    final Collection collection = newBaseCollection('test_collection');

    final List<_AutodateFieldIntercept0> scenarios = <_AutodateFieldIntercept0>[
      (
        name: 'non-matching action',
        actionName: 'test',
        field: (AutodateField()
          ..name = 'test'
          ..onCreate = true
          ..onUpdate = true),
        record: () {
          return newRecord(collection);
        },
        expected: '',
      ),
      (
        name: 'create with zero value (disabled onCreate)',
        actionName: interceptorActionCreateExecute,
        field: (AutodateField()
          ..name = 'test'
          ..onCreate = false
          ..onUpdate = true),
        record: () {
          return newRecord(collection);
        },
        expected: '',
      ),
      (
        name: 'create with zero value',
        actionName: interceptorActionCreateExecute,
        field: (AutodateField()
          ..name = 'test'
          ..onCreate = true
          ..onUpdate = true),
        record: () {
          return newRecord(collection);
        },
        expected: '{NOW}',
      ),
      (
        name: 'create with non-zero value',
        actionName: interceptorActionCreateExecute,
        field: (AutodateField()
          ..name = 'test'
          ..onCreate = true
          ..onUpdate = true),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', initialDate);
          return record;
        },
        expected: initialDate.toString(),
      ),
      (
        name: 'update with zero value (disabled onUpdate)',
        actionName: interceptorActionUpdateExecute,
        field: (AutodateField()
          ..name = 'test'
          ..onCreate = true
          ..onUpdate = false),
        record: () {
          return newRecord(collection);
        },
        expected: '',
      ),
      (
        name: 'update with zero value',
        actionName: interceptorActionUpdateExecute,
        field: (AutodateField()
          ..name = 'test'
          ..onCreate = true
          ..onUpdate = true),
        record: () {
          return newRecord(collection);
        },
        expected: '{NOW}',
      ),
      (
        name: 'update with non-zero value',
        actionName: interceptorActionUpdateExecute,
        field: (AutodateField()
          ..name = 'test'
          ..onCreate = true
          ..onUpdate = true),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', initialDate);
          return record;
        },
        expected: initialDate.toString(),
      ),
    ];

    for (final _AutodateFieldIntercept0 s in scenarios) {
      test(s.name, () async {
        final TestApp app = await newTestApp();
        addTearDown(app.cleanup);
        int actionCalls = 0;
        final Record record = s.record();

        final String now = nowDateTime().toString();
        s.field.intercept(app, record, s.actionName, () async {
          actionCalls++;
          return;
        });

        if (actionCalls != 1) {
          fail('Expected actionCalls 1, got $actionCalls');
        }

        final String expected = _cutMilliseconds(
          s.expected.replaceAll('{NOW}', now),
        );

        final String v = _cutMilliseconds(record.getString(s.field.name));
        if (v != expected) {
          fail('Expected value $expected, got $v');
        }
      });
    }
  });

  test('AutodateRecordResave', () async {
    Object? err;
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final Collection collection = app.findCollectionByNameOrId('demo2');

    final Record record = app.findRecordById(collection, 'llvuca81nly1qls');

    DateTimeValue lastUpdated = record.getDateTime('updated');

    // save with autogenerated date
    await app.save(record);

    DateTimeValue newUpdated = record.getDateTime('updated');
    if (newUpdated.equal(lastUpdated)) {
      fail('[0] Expected updated to change, got $newUpdated');
    }
    lastUpdated = newUpdated;

    // save with custom date
    final DateTimeValue manualUpdated = lastUpdated.add(Duration(minutes: -1));
    record.setRaw('updated', manualUpdated);
    await app.save(record);

    newUpdated = record.getDateTime('updated');
    if (!newUpdated.equal(manualUpdated)) {
      fail(
        '[1] Expected updated to be the manual set date $manualUpdated, got $newUpdated',
      );
    }
    lastUpdated = newUpdated;

    // save again with autogenerated date
    await app.save(record);

    newUpdated = record.getDateTime('updated');
    if (newUpdated.equal(lastUpdated)) {
      fail('[2] Expected updated to change, got $newUpdated');
    }
    lastUpdated = newUpdated;

    // simulate save failure
    app
        .onRecordUpdateExecute(<String>[collection.id])
        .bind(
          Handler<RecordEvent>(
            id: 'test_failure',
            func: (RecordEvent e) {
              throw const AppError('test');
            },
            // as latest as possible
            priority: 9999999999,
          ),
        );

    // save again with autogenerated date (should fail)
    err = await errOf(() => app.save(record));
    if (err == null) {
      fail('Expected save failure');
    }

    // updated should still be set even after save failure
    newUpdated = record.getDateTime('updated');
    if (newUpdated.equal(lastUpdated)) {
      fail('[3] Expected updated to change, got $newUpdated');
    }
    lastUpdated = newUpdated;

    // cleanup the error and resave again
    app.onRecordUpdateExecute(<String>[collection.id]).unbind(<String>[
      'test_failure',
    ]);

    await app.save(record);

    newUpdated = record.getDateTime('updated');
    if (newUpdated.equal(lastUpdated)) {
      fail('[4] Expected updated to change, got $newUpdated');
    }
  });
}
