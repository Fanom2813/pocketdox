// Ported from: core/field_password_test.go

import 'dart:async';

import 'package:pocketdox/src/core/field.dart';
import 'package:pocketdox/src/core/field_password.dart';
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/collection_model.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/core/record_model_auth.dart';
import 'package:pocketdox/src/core/record_query.dart';
import 'package:pocketdox/src/tools/types/types.dart';
import 'package:pocketdox/src/core/errors.dart';
import 'package:test/test.dart';

import '../support/request.dart';
import '../support/test_app.dart';
import '../support/validation_errors.dart';
import '../support/sprintf.dart';
import 'field_test.dart';

typedef _PasswordFieldPrepareValue0 = ({Object? raw, String expected});
typedef _PasswordFieldDriverValue0 = ({
  Object? raw,
  PasswordFieldValue expected,
});
typedef _PasswordFieldValidateValue0 = ({
  String name,
  PasswordField field,
  Record Function() record,
  bool expectError,
});
typedef _PasswordFieldValidateSettings0 = ({
  String name,
  PasswordField Function(Collection col) field,
  List<String> expectErrors,
});
typedef _PasswordFieldFindSetter0 = ({
  String name,
  String key,
  Object? value,
  PasswordField field,
  bool hasSetter,
  String expected,
});
typedef _PasswordFieldFindGetter0 = ({
  String name,
  String key,
  PasswordField field,
  bool hasGetter,
  String expected,
});

// bcrypt.MinCost / bcrypt.MaxCost from golang.org/x/crypto/bcrypt
const int _bcryptMinCost = 4;
const int _bcryptMaxCost = 31;

void main() {
  group('PasswordFieldBaseMethods', () {
    testFieldBaseMethods(fieldTypePassword);
  });

  test('PasswordFieldColumnType', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final PasswordField f = (PasswordField());

    final String expected = 'TEXT DEFAULT \'\' NOT NULL';

    {
      final Object v = f.columnType(app);
      if (v != expected) {
        fail('Expected\n$expected\ngot\n$v');
      }
    }
  });

  group('PasswordFieldPrepareValue', () {
    final PasswordField f = (PasswordField());
    final Record record = newRecord(newBaseCollection('test'));

    final List<_PasswordFieldPrepareValue0> scenarios =
        <_PasswordFieldPrepareValue0>[
          (raw: '', expected: ''),
          (raw: 'test', expected: 'test'),
          (raw: false, expected: 'false'),
          (raw: true, expected: 'true'),
          (raw: 123.456, expected: '123.456'),
        ];

    for (int i = 0; i < scenarios.length; i++) {
      final _PasswordFieldPrepareValue0 s = scenarios[i];
      test(sprintf_('%d_%#v', i, s.raw), () async {
        final Object? v = f.prepareValue(record, s.raw);

        if (v is! PasswordFieldValue) {
          fail('Expected PasswordFieldValue instance, got $v');
        }
        final PasswordFieldValue pv = v;

        if (pv.hash != s.expected) {
          fail('Expected ${s.expected}, got $v');
        }
      });
    }
  });

  group('PasswordFieldDriverValue', () {
    final PasswordField f = (PasswordField()..name = 'test');

    const AppError err = AppError('example_err');

    final List<_PasswordFieldDriverValue0> scenarios =
        <_PasswordFieldDriverValue0>[
          (raw: 123, expected: PasswordFieldValue()),
          (raw: 'abc', expected: PasswordFieldValue()),
          (raw: '\$2abc', expected: (PasswordFieldValue()..hash = '\$2abc')),
          (
            raw: (PasswordFieldValue()
              ..hash = 'test'
              ..lastError = err),
            expected: (PasswordFieldValue()
              ..hash = 'test'
              ..lastError = err),
          ),
        ];

    for (int i = 0; i < scenarios.length; i++) {
      final _PasswordFieldDriverValue0 s = scenarios[i];
      test(sprintf_('%d_%v', i, s.raw), () async {
        final Record record = newRecord(newBaseCollection('test'));
        record.setRaw(f.name, s.raw);

        // Go returns both the (hash, error) pair; here the error is thrown
        // and the hash is only observable when there is no LastError.
        final Object? err2 = await errOf(() => f.driverValue(record));

        final String errStr = err2 == null ? '' : (err2 as AppError).message;
        final String expectedErrStr = s.expected.lastError == null
            ? ''
            : (s.expected.lastError! as AppError).message;

        if (s.expected.lastError != null) {
          if (errStr != expectedErrStr) {
            fail('Expected error $expectedErrStr, got $errStr');
          }
          return;
        }

        if (errStr != expectedErrStr) {
          fail('Expected error $expectedErrStr, got $errStr');
        }

        final Object? vStr = f.driverValue(record);
        if (vStr is! String) {
          fail('Expected string instance, got $vStr');
        }

        if (vStr != s.expected.hash) {
          fail('Expected hash ${s.expected.hash}, got $vStr');
        }
      });
    }
  });

  group('PasswordFieldValidateValue', () {
    final Collection collection = newBaseCollection('test_collection');

    final List<_PasswordFieldValidateValue0>
    scenarios = <_PasswordFieldValidateValue0>[
      (
        name: 'invalid raw value',
        field: (PasswordField()..name = 'test'),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', '123');
          return record;
        },
        expectError: true,
      ),
      (
        name: 'zero field value (not required)',
        field: (PasswordField()..name = 'test'),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', PasswordFieldValue());
          return record;
        },
        expectError: false,
      ),
      (
        name: 'zero field value (required)',
        field: (PasswordField()
          ..name = 'test'
          ..required = true),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', PasswordFieldValue());
          return record;
        },
        expectError: true,
      ),
      (
        name: 'empty hash but non-empty plain password (required)',
        field: (PasswordField()
          ..name = 'test'
          ..required = true),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', (PasswordFieldValue()..plain = 'test'));
          return record;
        },
        expectError: true,
      ),
      (
        name: 'non-empty hash (required)',
        field: (PasswordField()
          ..name = 'test'
          ..required = true),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', (PasswordFieldValue()..hash = 'test'));
          return record;
        },
        expectError: false,
      ),
      (
        name: 'with LastError',
        field: (PasswordField()..name = 'test'),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw(
            'test',
            (PasswordFieldValue()..lastError = const AppError('test')),
          );
          return record;
        },
        expectError: true,
      ),
      (
        name: '< Min',
        field: (PasswordField()
          ..name = 'test'
          ..min = 3),
        record: () {
          final Record record = newRecord(collection);

          record.setRaw('test', (PasswordFieldValue()..plain = 'аб'));
          return record;
        },
        expectError: true,
      ),
      (
        name: '>= Min',
        field: (PasswordField()
          ..name = 'test'
          ..min = 3),
        record: () {
          final Record record = newRecord(collection);

          record.setRaw('test', (PasswordFieldValue()..plain = 'абв'));
          return record;
        },
        expectError: false,
      ),
      (
        name: '> default Max',
        field: (PasswordField()..name = 'test'),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', (PasswordFieldValue()..plain = ('a' * (72))));
          return record;
        },
        expectError: true,
      ),
      (
        name: '<= default Max',
        field: (PasswordField()..name = 'test'),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', (PasswordFieldValue()..plain = ('a' * (71))));
          return record;
        },
        expectError: false,
      ),
      (
        name: '> Max',
        field: (PasswordField()
          ..name = 'test'
          ..max = 2),
        record: () {
          final Record record = newRecord(collection);

          record.setRaw('test', (PasswordFieldValue()..plain = 'абв'));
          return record;
        },
        expectError: true,
      ),
      (
        name: '<= Max',
        field: (PasswordField()
          ..name = 'test'
          ..max = 2),
        record: () {
          final Record record = newRecord(collection);

          record.setRaw('test', (PasswordFieldValue()..plain = 'аб'));
          return record;
        },
        expectError: false,
      ),
      (
        name: 'non-matching pattern',
        field: (PasswordField()
          ..name = 'test'
          ..pattern = '\\d+'),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', (PasswordFieldValue()..plain = 'abc'));
          return record;
        },
        expectError: true,
      ),
      (
        name: 'matching pattern',
        field: (PasswordField()
          ..name = 'test'
          ..pattern = '\\d+'),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', (PasswordFieldValue()..plain = '123'));
          return record;
        },
        expectError: false,
      ),
    ];

    for (final _PasswordFieldValidateValue0 s in scenarios) {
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

  group('PasswordFieldValidateSettings', () {
    testDefaultFieldIdValidation(fieldTypePassword);
    testDefaultFieldNameValidation(fieldTypePassword);
    testDefaultFieldHelpValidation(fieldTypePassword);

    final List<_PasswordFieldValidateSettings0> scenarios =
        <_PasswordFieldValidateSettings0>[
          (
            name: 'zero minimal',
            field: (Collection col) {
              return (PasswordField()
                ..id = 'test'
                ..name = 'test');
            },
            expectErrors: <String>[],
          ),
          (
            name: 'invalid pattern',
            field: (Collection col) {
              return (PasswordField()
                ..id = 'test'
                ..name = 'test'
                ..pattern = '(invalid');
            },
            expectErrors: <String>['pattern'],
          ),
          (
            name: 'valid pattern',
            field: (Collection col) {
              return (PasswordField()
                ..id = 'test'
                ..name = 'test'
                ..pattern = '\\d+');
            },
            expectErrors: <String>[],
          ),
          (
            name: 'Min < 0',
            field: (Collection col) {
              return (PasswordField()
                ..id = 'test'
                ..name = 'test'
                ..min = -1);
            },
            expectErrors: <String>['min'],
          ),
          (
            name: 'Min > 71',
            field: (Collection col) {
              return (PasswordField()
                ..id = 'test'
                ..name = 'test'
                ..min = 72);
            },
            expectErrors: <String>['min'],
          ),
          (
            name: 'valid Min',
            field: (Collection col) {
              return (PasswordField()
                ..id = 'test'
                ..name = 'test'
                ..min = 5);
            },
            expectErrors: <String>[],
          ),
          (
            name: 'Max < Min',
            field: (Collection col) {
              return (PasswordField()
                ..id = 'test'
                ..name = 'test'
                ..min = 2
                ..max = 1);
            },
            expectErrors: <String>['max'],
          ),
          (
            name: 'Min > Min',
            field: (Collection col) {
              return (PasswordField()
                ..id = 'test'
                ..name = 'test'
                ..min = 2
                ..max = 3);
            },
            expectErrors: <String>[],
          ),
          (
            name: 'Max > 71',
            field: (Collection col) {
              return (PasswordField()
                ..id = 'test'
                ..name = 'test'
                ..max = 72);
            },
            expectErrors: <String>['max'],
          ),
          (
            name: 'cost < bcrypt.MinCost',
            field: (Collection col) {
              return (PasswordField()
                ..id = 'test'
                ..name = 'test'
                ..cost = _bcryptMinCost - 1);
            },
            expectErrors: <String>['cost'],
          ),
          (
            name: 'cost > bcrypt.MaxCost',
            field: (Collection col) {
              return (PasswordField()
                ..id = 'test'
                ..name = 'test'
                ..cost = _bcryptMaxCost + 1);
            },
            expectErrors: <String>['cost'],
          ),
          (
            name: 'valid cost',
            field: (Collection col) {
              return (PasswordField()
                ..id = 'test'
                ..name = 'test'
                ..cost = 12);
            },
            expectErrors: <String>[],
          ),
        ];

    for (final _PasswordFieldValidateSettings0 s in scenarios) {
      test(s.name, () async {
        final TestApp app = await newTestApp();
        addTearDown(app.cleanup);
        final Collection collection = newBaseCollection('test_collection');
        // set a dummy known id so that it can be replaced
        collection.fields.getByName('id')!.id = 'test';

        final PasswordField field = s.field(collection);

        collection.fields.add(field);

        final Object? errs = await errOf(
          () => field.validateSettings(app, collection),
        );

        testValidationErrors(errs, s.expectErrors);
      });
    }
  });

  group('PasswordFieldFindSetter', () {
    final List<_PasswordFieldFindSetter0> scenarios =
        <_PasswordFieldFindSetter0>[
          (
            name: 'no match',
            key: 'example',
            value: 'abc',
            field: (PasswordField()..name = 'test'),
            hasSetter: false,
            expected: '',
          ),
          (
            name: 'exact match',
            key: 'test',
            value: 'abc',
            field: (PasswordField()..name = 'test'),
            hasSetter: true,
            expected: '"abc"',
          ),
        ];

    for (final _PasswordFieldFindSetter0 s in scenarios) {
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

        final String rawStr = encodeJson(record.get(s.field.name));

        if (rawStr != s.expected) {
          fail('Expected ${s.expected}, got $rawStr');
        }
      });
    }
  });

  group('PasswordFieldFindGetter', () {
    final List<_PasswordFieldFindGetter0> scenarios =
        <_PasswordFieldFindGetter0>[
          (
            name: 'no match',
            key: 'example',
            field: (PasswordField()..name = 'test'),
            hasGetter: false,
            expected: '',
          ),
          (
            name: 'field name match',
            key: 'test',
            field: (PasswordField()..name = 'test'),
            hasGetter: true,
            expected: 'test_plain',
          ),
          (
            name: 'field name hash modifier',
            key: 'test:hash',
            field: (PasswordField()..name = 'test'),
            hasGetter: true,
            expected: 'test_hash',
          ),
        ];

    for (final _PasswordFieldFindGetter0 s in scenarios) {
      test(s.name, () async {
        final Collection collection = newBaseCollection('test_collection');
        collection.fields.add(s.field);

        final GetterFunc? getter = s.field.findGetter(s.key);

        final bool hasGetter = getter != null;
        if (hasGetter != s.hasGetter) {
          fail('Expected hasGetter ${s.hasGetter}, got $hasGetter');
        }

        if (!hasGetter) {
          return;
        }

        final Record record = newRecord(collection);
        record.setRaw(
          s.field.name,
          (PasswordFieldValue()
            ..hash = 'test_hash'
            ..plain = 'test_plain'),
        );

        final Object? result = getter(record);

        if (result != s.expected) {
          fail('Expected ${s.expected}, got $result');
        }
      });
    }
  });

  // Dart only: Go makes the hash when the password is set, Dart on another isolate before the save
  group('the hash before a save', () {
    late TestApp app;
    setUp(() async => app = await newTestApp());
    tearDown(() => app.cleanup());

    test('can be read right after the password is set, and is the one that is saved', () async {
      final Record user = app.findAuthRecordByEmail('users', 'test@example.com');
      final String before = user.getString('password:hash');

      user.setPassword('new_password_1');
      final String first = user.getString('password:hash');
      expect(first, startsWith(r'$2'));
      expect(first, isNot(before));
      expect(user.getString('password:hash'), first);

      user.setPassword('new_password_2');
      final String second = user.getString('password:hash');
      expect(second, isNot(first));

      await app.save(user);
      final Record saved = app.findAuthRecordByEmail('users', 'test@example.com');
      expect(saved.getString('password:hash'), second);
      expect(await saved.validatePassword('new_password_2'), isTrue);
    });

    test('stays the same when a hook reads it during the hashing', () async {
      final PasswordFieldValue v = PasswordFieldValue.plain('abc', 4);
      final FutureOr<void> hashing = v.ensureHash();
      v.ensureHashSync();
      final String read = v.hash;
      await hashing;
      expect(v.hash, read);
      expect(v.isPending, isFalse);
    });

    test('is empty for an empty or too long password', () {
      final Record user = app.findAuthRecordByEmail('users', 'test@example.com');
      user.set('password', '');
      expect(user.getString('password:hash'), '');
      user.set('password', 'a' * 80);
      expect(user.getString('password:hash'), '');
    });
  });
}
