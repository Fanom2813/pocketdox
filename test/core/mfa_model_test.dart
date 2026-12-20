// Ported from: core/mfa_model_test.go

import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/tools/types/types.dart';
import 'package:test/test.dart';

import '../support/request.dart';
import '../support/test_app.dart';
import '../support/validation_errors.dart';
import '../support/sprintf.dart';
import '../support/step.dart';

typedef _MFAHasExpired0 = ({Duration maxElapsed, bool expected});
typedef _MFAValidateHook0 = ({
  String name,
  MFA Function() mfa,
  List<String> expectErrors,
});

void main() {
  test('NewMFA', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final MFA mfa = newMFA(app);

    if (mfa.record.collection().name != collectionNameMFAs) {
      fail(
        'Expected record with $collectionNameMFAs collection, got ${mfa.record.collection().name}',
      );
    }
  });

  test('MFAProxyRecord', () async {
    final Record record = newRecord(newBaseCollection('test'));
    record.id = 'test_id';

    final MFA mfa = MFA();
    mfa.setProxyRecord(record);

    if (mfa.proxyRecord() == null || mfa.proxyRecord()!.id != record.id) {
      fail(
        'Expected proxy record with id ${record.id}, got ${mfa.proxyRecord()}',
      );
    }
  });

  test('MFARecordRef', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final MFA mfa = newMFA(app);

    final List<String> testValues = <String>['test_1', 'test2', ''];
    for (int i = 0; i < testValues.length; i++) {
      final String testValue = testValues[i];
      await step(sprintf_('%d_%q', i, testValue), () async {
        mfa.setRecordRef(testValue);

        {
          final Object v = mfa.recordRef();
          if (v != testValue) {
            fail('Expected getter $testValue, got $v');
          }
        }

        {
          final Object v = mfa.record.getString('recordRef');
          if (v != testValue) {
            fail('Expected field value $testValue, got $v');
          }
        }
      });
    }
  });

  test('MFACollectionRef', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final MFA mfa = newMFA(app);

    final List<String> testValues = <String>['test_1', 'test2', ''];
    for (int i = 0; i < testValues.length; i++) {
      final String testValue = testValues[i];
      await step(sprintf_('%d_%q', i, testValue), () async {
        mfa.setCollectionRef(testValue);

        {
          final Object v = mfa.collectionRef();
          if (v != testValue) {
            fail('Expected getter $testValue, got $v');
          }
        }

        {
          final Object v = mfa.record.getString('collectionRef');
          if (v != testValue) {
            fail('Expected field value $testValue, got $v');
          }
        }
      });
    }
  });

  test('MFAMethod', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final MFA mfa = newMFA(app);

    final List<String> testValues = <String>['test_1', 'test2', ''];
    for (int i = 0; i < testValues.length; i++) {
      final String testValue = testValues[i];
      await step(sprintf_('%d_%q', i, testValue), () async {
        mfa.setMethod(testValue);

        {
          final Object v = mfa.method();
          if (v != testValue) {
            fail('Expected getter $testValue, got $v');
          }
        }

        {
          final Object v = mfa.record.getString('method');
          if (v != testValue) {
            fail('Expected field value $testValue, got $v');
          }
        }
      });
    }
  });

  test('MFACreated', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final MFA mfa = newMFA(app);

    {
      final Object v = mfa.created().toString();
      if (v != '') {
        fail('Expected empty created, got $v');
      }
    }

    final DateTimeValue now = nowDateTime();
    mfa.record.setRaw('created', now);

    {
      final Object v = mfa.created().toString();
      if (v != now.toString()) {
        fail('Expected ${now.toString()} created, got $v');
      }
    }
  });

  test('MFAUpdated', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final MFA mfa = newMFA(app);

    {
      final Object v = mfa.updated().toString();
      if (v != '') {
        fail('Expected empty updated, got $v');
      }
    }

    final DateTimeValue now = nowDateTime();
    mfa.record.setRaw('updated', now);

    {
      final Object v = mfa.updated().toString();
      if (v != now.toString()) {
        fail('Expected ${now.toString()} updated, got $v');
      }
    }
  });

  test('MFAHasExpired', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final DateTimeValue now = nowDateTime();

    final MFA mfa = newMFA(app);
    mfa.record.setRaw('created', now.add(Duration(minutes: -5)));

    final List<_MFAHasExpired0> scenarios = <_MFAHasExpired0>[
      (maxElapsed: Duration(minutes: 0), expected: true),
      (maxElapsed: Duration(minutes: 3), expected: true),
      (maxElapsed: Duration(minutes: 5), expected: true),
      (maxElapsed: Duration(minutes: 6), expected: false),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final _MFAHasExpired0 s = scenarios[i];
      await step(sprintf_('%d_%s', i, s.maxElapsed.toString()), () async {
        final bool result = mfa.hasExpired(s.maxElapsed);

        if (result != s.expected) {
          fail('Expected ${s.expected}, got $result');
        }
      });
    }
  });

  test('MFAPreValidate', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final Collection mfasCol = app.findCollectionByNameOrId(collectionNameMFAs);

    final Record user = app.findAuthRecordByEmail('users', 'test@example.com');

    await step('no proxy record', () async {
      Object? err;
      MFA mfa = MFA();

      err = await errOf(() => app.validate(mfa));
      if (err == null) {
        fail('Expected collection validation error');
      }
    });

    await step('non-MFA collection', () async {
      Object? err;
      final MFA mfa = MFA();
      mfa.setProxyRecord(newRecord(newBaseCollection('invalid')));
      mfa.setRecordRef(user.id);
      mfa.setCollectionRef(user.collection().id);
      mfa.setMethod('test123');

      err = await errOf(() => app.validate(mfa));
      if (err == null) {
        fail('Expected collection validation error');
      }
    });

    await step('MFA collection', () async {
      final MFA mfa = MFA();
      mfa.setProxyRecord(newRecord(mfasCol));
      mfa.setRecordRef(user.id);
      mfa.setCollectionRef(user.collection().id);
      mfa.setMethod('test123');

      await app.validate(mfa);
    });
  });

  test('MFAValidateHook', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final Record user = app.findAuthRecordByEmail('users', 'test@example.com');

    final Record demo1 = app.findRecordById('demo1', '84nmscqy84lsi1t');

    final List<_MFAValidateHook0> scenarios = <_MFAValidateHook0>[
      (
        name: 'empty',
        mfa: () {
          return newMFA(app);
        },
        expectErrors: <String>['collectionRef', 'recordRef', 'method'],
      ),
      (
        name: 'non-auth collection',
        mfa: () {
          final MFA mfa = newMFA(app);
          mfa.setCollectionRef(demo1.collection().id);
          mfa.setRecordRef(demo1.id);
          mfa.setMethod('test123');
          return mfa;
        },
        expectErrors: <String>['collectionRef'],
      ),
      (
        name: 'missing record id',
        mfa: () {
          final MFA mfa = newMFA(app);
          mfa.setCollectionRef(user.collection().id);
          mfa.setRecordRef('missing');
          mfa.setMethod('test123');
          return mfa;
        },
        expectErrors: <String>['recordRef'],
      ),
      (
        name: 'valid ref',
        mfa: () {
          final MFA mfa = newMFA(app);
          mfa.setCollectionRef(user.collection().id);
          mfa.setRecordRef(user.id);
          mfa.setMethod('test123');
          return mfa;
        },
        expectErrors: <String>[],
      ),
    ];

    for (final _MFAValidateHook0 s in scenarios) {
      await step(s.name, () async {
        final Object? errs = await errOf(() => app.validate(s.mfa()));
        testValidationErrors(errs, s.expectErrors);
      });
    }
  });

  test('MFAClearOnPasswordChange', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final Record user1 = app.findAuthRecordByEmail('users', 'test@example.com');

    final Record user2 = app.findAuthRecordByEmail(
      'users',
      'test2@example.com',
    );

    final Map<Record, int> mfasToCreate = <Record, int>{user1: 3, user2: 2};
    for (final MapEntry<Record, int> entry in mfasToCreate.entries) {
      Record user = entry.key;
      final int total = entry.value;
      for (int i0 = 0; i0 < total; i0++) {
        final MFA mfa = newMFA(app);
        mfa.setCollectionRef(user.collection().id);
        mfa.setRecordRef(user.id);
        mfa.setMethod(mfaMethodPassword);
        await app.save(mfa);
      }
    }

    // update both users
    await app.save(user1);

    user2.setRandomPassword();
    await app.save(user2);

    final Map<Record, int> expectedMFAs = <Record, int>{user1: 3, user2: 0};

    for (final MapEntry<Record, int> entry in expectedMFAs.entries) {
      final Record user = entry.key;
      final int expected = entry.value;
      final List<MFA> mfas = app.findAllMFAsByRecord(user);

      if (mfas.length != expected) {
        fail('Expected $expected MFAs, got ${mfas.length}');
      }
    }
  });
}
