// Ported from: core/auth_origin_model_test.go

import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/core/record_model_superusers.dart';
import 'package:pocketdox/src/tools/types/types.dart';
import 'package:test/test.dart';

import '../support/request.dart';
import '../support/test_app.dart';
import '../support/validation_errors.dart';
import '../support/sprintf.dart';
import '../support/step.dart';

typedef _AuthOriginValidateHook0 = ({
  String name,
  AuthOrigin Function() origin,
  List<String> expectErrors,
});
typedef _AuthOriginPasswordChangeDeletion0 = ({
  Record record,
  List<String>? deletedIds,
});

void main() {
  test('NewAuthOrigin', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final AuthOrigin origin = newAuthOrigin(app);

    if (origin.record.collection().name != collectionNameAuthOrigins) {
      fail(
        'Expected record with $collectionNameAuthOrigins collection, got ${origin.record.collection().name}',
      );
    }
  });

  test('AuthOriginProxyRecord', () async {
    final Record record = newRecord(newBaseCollection('test'));
    record.id = 'test_id';

    final AuthOrigin origin = AuthOrigin();
    origin.setProxyRecord(record);

    if (origin.proxyRecord() == null || origin.proxyRecord()!.id != record.id) {
      fail(
        'Expected proxy record with id ${record.id}, got ${origin.proxyRecord()}',
      );
    }
  });

  test('AuthOriginRecordRef', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final AuthOrigin origin = newAuthOrigin(app);

    final List<String> testValues = <String>['test_1', 'test2', ''];
    for (int i = 0; i < testValues.length; i++) {
      final String testValue = testValues[i];
      await step(sprintf_('%d_%q', i, testValue), () async {
        origin.setRecordRef(testValue);

        {
          final Object v = origin.recordRef();
          if (v != testValue) {
            fail('Expected getter $testValue, got $v');
          }
        }

        {
          final Object v = origin.record.getString('recordRef');
          if (v != testValue) {
            fail('Expected field value $testValue, got $v');
          }
        }
      });
    }
  });

  test('AuthOriginCollectionRef', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final AuthOrigin origin = newAuthOrigin(app);

    final List<String> testValues = <String>['test_1', 'test2', ''];
    for (int i = 0; i < testValues.length; i++) {
      final String testValue = testValues[i];
      await step(sprintf_('%d_%q', i, testValue), () async {
        origin.setCollectionRef(testValue);

        {
          final Object v = origin.collectionRef();
          if (v != testValue) {
            fail('Expected getter $testValue, got $v');
          }
        }

        {
          final Object v = origin.record.getString('collectionRef');
          if (v != testValue) {
            fail('Expected field value $testValue, got $v');
          }
        }
      });
    }
  });

  test('AuthOriginFingerprint', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final AuthOrigin origin = newAuthOrigin(app);

    final List<String> testValues = <String>['test_1', 'test2', ''];
    for (int i = 0; i < testValues.length; i++) {
      final String testValue = testValues[i];
      await step(sprintf_('%d_%q', i, testValue), () async {
        origin.setFingerprint(testValue);

        {
          final Object v = origin.fingerprint();
          if (v != testValue) {
            fail('Expected getter $testValue, got $v');
          }
        }

        {
          final Object v = origin.record.getString('fingerprint');
          if (v != testValue) {
            fail('Expected field value $testValue, got $v');
          }
        }
      });
    }
  });

  test('AuthOriginCreated', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final AuthOrigin origin = newAuthOrigin(app);

    {
      final Object v = origin.created().toString();
      if (v != '') {
        fail('Expected empty created, got $v');
      }
    }

    final DateTimeValue now = nowDateTime();
    origin.record.setRaw('created', now);

    {
      final Object v = origin.created().toString();
      if (v != now.toString()) {
        fail('Expected ${now.toString()} created, got $v');
      }
    }
  });

  test('AuthOriginUpdated', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final AuthOrigin origin = newAuthOrigin(app);

    {
      final Object v = origin.updated().toString();
      if (v != '') {
        fail('Expected empty updated, got $v');
      }
    }

    final DateTimeValue now = nowDateTime();
    origin.record.setRaw('updated', now);

    {
      final Object v = origin.updated().toString();
      if (v != now.toString()) {
        fail('Expected ${now.toString()} updated, got $v');
      }
    }
  });

  test('AuthOriginPreValidate', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final Collection originsCol = app.findCollectionByNameOrId(
      collectionNameAuthOrigins,
    );

    final Record user = app.findAuthRecordByEmail('users', 'test@example.com');

    await step('no proxy record', () async {
      Object? err;
      AuthOrigin origin = AuthOrigin();

      err = await errOf(() => app.validate(origin));
      if (err == null) {
        fail('Expected collection validation error');
      }
    });

    await step('non-AuthOrigin collection', () async {
      Object? err;
      final AuthOrigin origin = AuthOrigin();
      origin.setProxyRecord(newRecord(newBaseCollection('invalid')));
      origin.setRecordRef(user.id);
      origin.setCollectionRef(user.collection().id);
      origin.setFingerprint('abc');

      err = await errOf(() => app.validate(origin));
      if (err == null) {
        fail('Expected collection validation error');
      }
    });

    await step('AuthOrigin collection', () async {
      final AuthOrigin origin = AuthOrigin();
      origin.setProxyRecord(newRecord(originsCol));
      origin.setRecordRef(user.id);
      origin.setCollectionRef(user.collection().id);
      origin.setFingerprint('abc');

      await app.validate(origin);
    });
  });

  test('AuthOriginValidateHook', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final Record user = app.findAuthRecordByEmail('users', 'test@example.com');

    final Record demo1 = app.findRecordById('demo1', '84nmscqy84lsi1t');

    final List<_AuthOriginValidateHook0> scenarios = <_AuthOriginValidateHook0>[
      (
        name: 'empty',
        origin: () {
          return newAuthOrigin(app);
        },
        expectErrors: <String>['collectionRef', 'recordRef', 'fingerprint'],
      ),
      (
        name: 'non-auth collection',
        origin: () {
          final AuthOrigin origin = newAuthOrigin(app);
          origin.setCollectionRef(demo1.collection().id);
          origin.setRecordRef(demo1.id);
          origin.setFingerprint('abc');
          return origin;
        },
        expectErrors: <String>['collectionRef'],
      ),
      (
        name: 'missing record id',
        origin: () {
          final AuthOrigin origin = newAuthOrigin(app);
          origin.setCollectionRef(user.collection().id);
          origin.setRecordRef('missing');
          origin.setFingerprint('abc');
          return origin;
        },
        expectErrors: <String>['recordRef'],
      ),
      (
        name: 'valid ref',
        origin: () {
          final AuthOrigin origin = newAuthOrigin(app);
          origin.setCollectionRef(user.collection().id);
          origin.setRecordRef(user.id);
          origin.setFingerprint('abc');
          return origin;
        },
        expectErrors: <String>[],
      ),
    ];

    for (final _AuthOriginValidateHook0 s in scenarios) {
      await step(s.name, () async {
        final Object? errs = await errOf(() => app.validate(s.origin()));
        testValidationErrors(errs, s.expectErrors);
      });
    }
  });

  test('AuthOriginPasswordChangeDeletion', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    // no auth origin associated with it
    final Record user1 = app.findAuthRecordByEmail('users', 'test@example.com');

    final Record superuser2 = app.findAuthRecordByEmail(
      collectionNameSuperusers,
      'test2@example.com',
    );

    final Record client1 = app.findAuthRecordByEmail(
      'clients',
      'test@example.com',
    );

    final List<_AuthOriginPasswordChangeDeletion0> scenarios =
        <_AuthOriginPasswordChangeDeletion0>[
          (record: user1, deletedIds: null),
          (
            record: superuser2,
            deletedIds: <String>[
              '5798yh833k6w6w0',
              'ic55o70g4f8pcl4',
              'dmy260k6ksjr4ib',
            ],
          ),
          (record: client1, deletedIds: <String>['9r2j0m74260ur8i']),
        ];

    for (int i = 0; i < scenarios.length; i++) {
      final _AuthOriginPasswordChangeDeletion0 s = scenarios[i];
      await step(
        sprintf_('%d_%s_%s', i, s.record.collection().name, s.record.id),
        () async {
          final TestApp app = await newTestApp();
          addTearDown(app.cleanup);

          final List<String> deletedIds = <String>[];
          app.onRecordDelete().bindFunc((RecordEvent e) async {
            deletedIds.add(e.record!.id);
            await e.next();
          });

          s.record.setPassword('new_password');

          await app.save(s.record);

          if (deletedIds.length != (s.deletedIds?.length ?? 0)) {
            fail('Expected deleted ids\n${s.deletedIds}\ngot\n$deletedIds');
          }

          for (final String id in s.deletedIds ?? <String>[]) {
            if (!deletedIds.contains(id)) {
              fail('Expected to find deleted id $id in $deletedIds');
            }
          }
        },
      );
    }
  });
}
