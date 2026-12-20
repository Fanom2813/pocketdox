// Ported from: core/otp_model_test.go

import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/tools/types/types.dart';
import 'package:test/test.dart';

import '../support/request.dart';
import '../support/test_app.dart';
import '../support/validation_errors.dart';
import '../support/sprintf.dart';
import '../support/step.dart';

typedef _OTPHasExpired0 = ({Duration maxElapsed, bool expected});
typedef _OTPValidateHook0 = ({
  String name,
  OTP Function() otp,
  List<String> expectErrors,
});

void main() {
  test('NewOTP', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final OTP otp = newOTP(app);

    if (otp.record.collection().name != collectionNameOTPs) {
      fail(
        'Expected record with $collectionNameOTPs collection, got ${otp.record.collection().name}',
      );
    }
  });

  test('OTPProxyRecord', () async {
    final Record record = newRecord(newBaseCollection('test'));
    record.id = 'test_id';

    final OTP otp = OTP();
    otp.setProxyRecord(record);

    if (otp.proxyRecord() == null || otp.proxyRecord()!.id != record.id) {
      fail(
        'Expected proxy record with id ${record.id}, got ${otp.proxyRecord()}',
      );
    }
  });

  test('OTPRecordRef', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final OTP otp = newOTP(app);

    final List<String> testValues = <String>['test_1', 'test2', ''];
    for (int i = 0; i < testValues.length; i++) {
      final String testValue = testValues[i];
      await step(sprintf_('%d_%q', i, testValue), () async {
        otp.setRecordRef(testValue);

        {
          final Object v = otp.recordRef();
          if (v != testValue) {
            fail('Expected getter $testValue, got $v');
          }
        }

        {
          final Object v = otp.record.getString('recordRef');
          if (v != testValue) {
            fail('Expected field value $testValue, got $v');
          }
        }
      });
    }
  });

  test('OTPCollectionRef', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final OTP otp = newOTP(app);

    final List<String> testValues = <String>['test_1', 'test2', ''];
    for (int i = 0; i < testValues.length; i++) {
      final String testValue = testValues[i];
      await step(sprintf_('%d_%q', i, testValue), () async {
        otp.setCollectionRef(testValue);

        {
          final Object v = otp.collectionRef();
          if (v != testValue) {
            fail('Expected getter $testValue, got $v');
          }
        }

        {
          final Object v = otp.record.getString('collectionRef');
          if (v != testValue) {
            fail('Expected field value $testValue, got $v');
          }
        }
      });
    }
  });

  test('OTPSentTo', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final OTP otp = newOTP(app);

    final List<String> testValues = <String>['test_1', 'test2', ''];
    for (int i = 0; i < testValues.length; i++) {
      final String testValue = testValues[i];
      await step(sprintf_('%d_%q', i, testValue), () async {
        otp.setSentTo(testValue);

        {
          final Object v = otp.sentTo();
          if (v != testValue) {
            fail('Expected getter $testValue, got $v');
          }
        }

        {
          final Object v = otp.record.getString('sentTo');
          if (v != testValue) {
            fail('Expected field value $testValue, got $v');
          }
        }
      });
    }
  });

  test('OTPCreated', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final OTP otp = newOTP(app);

    {
      final Object v = otp.created().toString();
      if (v != '') {
        fail('Expected empty created, got $v');
      }
    }

    final DateTimeValue now = nowDateTime();
    otp.record.setRaw('created', now);

    {
      final Object v = otp.created().toString();
      if (v != now.toString()) {
        fail('Expected ${now.toString()} created, got $v');
      }
    }
  });

  test('OTPUpdated', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final OTP otp = newOTP(app);

    {
      final Object v = otp.updated().toString();
      if (v != '') {
        fail('Expected empty updated, got $v');
      }
    }

    final DateTimeValue now = nowDateTime();
    otp.record.setRaw('updated', now);

    {
      final Object v = otp.updated().toString();
      if (v != now.toString()) {
        fail('Expected ${now.toString()} updated, got $v');
      }
    }
  });

  test('OTPHasExpired', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final DateTimeValue now = nowDateTime();

    final OTP otp = newOTP(app);
    otp.record.setRaw('created', now.add(Duration(minutes: -5)));

    final List<_OTPHasExpired0> scenarios = <_OTPHasExpired0>[
      (maxElapsed: Duration(minutes: 0), expected: true),
      (maxElapsed: Duration(minutes: 3), expected: true),
      (maxElapsed: Duration(minutes: 5), expected: true),
      (maxElapsed: Duration(minutes: 6), expected: false),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final _OTPHasExpired0 s = scenarios[i];
      await step(sprintf_('%d_%s', i, s.maxElapsed.toString()), () async {
        final bool result = otp.hasExpired(s.maxElapsed);

        if (result != s.expected) {
          fail('Expected ${s.expected}, got $result');
        }
      });
    }
  });

  test('OTPPreValidate', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final Collection otpsCol = app.findCollectionByNameOrId(collectionNameOTPs);

    final Record user = app.findAuthRecordByEmail('users', 'test@example.com');

    await step('no proxy record', () async {
      Object? err;
      OTP otp = OTP();

      err = await errOf(() => app.validate(otp));
      if (err == null) {
        fail('Expected collection validation error');
      }
    });

    await step('non-OTP collection', () async {
      Object? err;
      final OTP otp = OTP();
      otp.setProxyRecord(newRecord(newBaseCollection('invalid')));
      otp.setRecordRef(user.id);
      otp.setCollectionRef(user.collection().id);
      otp.record.setPassword('test123');

      err = await errOf(() => app.validate(otp));
      if (err == null) {
        fail('Expected collection validation error');
      }
    });

    await step('OTP collection', () async {
      final OTP otp = OTP();
      otp.setProxyRecord(newRecord(otpsCol));
      otp.setRecordRef(user.id);
      otp.setCollectionRef(user.collection().id);
      otp.record.setPassword('test123');

      await app.validate(otp);
    });
  });

  test('OTPValidateHook', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final Record user = app.findAuthRecordByEmail('users', 'test@example.com');

    final Record demo1 = app.findRecordById('demo1', '84nmscqy84lsi1t');

    final List<_OTPValidateHook0> scenarios = <_OTPValidateHook0>[
      (
        name: 'empty',
        otp: () {
          return newOTP(app);
        },
        expectErrors: <String>['collectionRef', 'recordRef', 'password'],
      ),
      (
        name: 'non-auth collection',
        otp: () {
          final OTP otp = newOTP(app);
          otp.setCollectionRef(demo1.collection().id);
          otp.setRecordRef(demo1.id);
          otp.record.setPassword('test123');
          return otp;
        },
        expectErrors: <String>['collectionRef'],
      ),
      (
        name: 'missing record id',
        otp: () {
          final OTP otp = newOTP(app);
          otp.setCollectionRef(user.collection().id);
          otp.setRecordRef('missing');
          otp.record.setPassword('test123');
          return otp;
        },
        expectErrors: <String>['recordRef'],
      ),
      (
        name: 'valid ref',
        otp: () {
          final OTP otp = newOTP(app);
          otp.setCollectionRef(user.collection().id);
          otp.setRecordRef(user.id);
          otp.record.setPassword('test123');
          return otp;
        },
        expectErrors: <String>[],
      ),
    ];

    for (final _OTPValidateHook0 s in scenarios) {
      await step(s.name, () async {
        final Object? errs = await errOf(() => app.validate(s.otp()));
        testValidationErrors(errs, s.expectErrors);
      });
    }
  });

  test('OTPClearOnTokenKeyChange', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final Record user1 = app.findAuthRecordByEmail('users', 'test@example.com');

    final Record user2 = app.findAuthRecordByEmail(
      'users',
      'test2@example.com',
    );

    final Map<Record, int> otpsToCreate = <Record, int>{user1: 3, user2: 2};
    for (final MapEntry<Record, int> entry in otpsToCreate.entries) {
      Record user = entry.key;
      final int total = entry.value;
      for (int i0 = 0; i0 < total; i0++) {
        final OTP otp = newOTP(app);
        otp.setCollectionRef(user.collection().id);
        otp.setRecordRef(user.id);
        otp.record.setPassword('123456');
        await app.save(otp);
      }
    }

    // update both users
    await app.save(user1);

    user2.refreshTokenKey();
    await app.save(user2);

    final Map<Record, int> expectedOTPs = <Record, int>{user1: 3, user2: 0};

    for (final MapEntry<Record, int> entry in expectedOTPs.entries) {
      final Record user = entry.key;
      final int expected = entry.value;
      final List<OTP> otps = app.findAllOTPsByRecord(user);

      if (otps.length != expected) {
        fail('Expected $expected OTPs, got ${otps.length}');
      }
    }
  });
}
