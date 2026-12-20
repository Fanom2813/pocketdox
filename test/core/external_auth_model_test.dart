// Ported from: core/external_auth_model_test.go

import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/tools/types/types.dart';
import 'package:test/test.dart';

import '../support/request.dart';
import '../support/test_app.dart';
import '../support/validation_errors.dart';
import '../support/sprintf.dart';
import '../support/step.dart';

typedef _ExternalAuthValidateHook0 = ({
  String name,
  ExternalAuth Function() externalAuth,
  List<String> expectErrors,
});

void main() {
  test('NewExternalAuth', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final ExternalAuth ea = newExternalAuth(app);

    if (ea.record.collection().name != collectionNameExternalAuths) {
      fail(
        'Expected record with $collectionNameExternalAuths collection, got ${ea.record.collection().name}',
      );
    }
  });

  test('ExternalAuthProxyRecord', () async {
    final Record record = newRecord(newBaseCollection('test'));
    record.id = 'test_id';

    final ExternalAuth ea = ExternalAuth();
    ea.setProxyRecord(record);

    if (ea.proxyRecord() == null || ea.proxyRecord()!.id != record.id) {
      fail(
        'Expected proxy record with id ${record.id}, got ${ea.proxyRecord()}',
      );
    }
  });

  test('ExternalAuthRecordRef', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final ExternalAuth ea = newExternalAuth(app);

    final List<String> testValues = <String>['test_1', 'test2', ''];
    for (int i = 0; i < testValues.length; i++) {
      final String testValue = testValues[i];
      await step(sprintf_('%d_%q', i, testValue), () async {
        ea.setRecordRef(testValue);

        {
          final Object v = ea.recordRef();
          if (v != testValue) {
            fail('Expected getter $testValue, got $v');
          }
        }

        {
          final Object v = ea.record.getString('recordRef');
          if (v != testValue) {
            fail('Expected field value $testValue, got $v');
          }
        }
      });
    }
  });

  test('ExternalAuthCollectionRef', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final ExternalAuth ea = newExternalAuth(app);

    final List<String> testValues = <String>['test_1', 'test2', ''];
    for (int i = 0; i < testValues.length; i++) {
      final String testValue = testValues[i];
      await step(sprintf_('%d_%q', i, testValue), () async {
        ea.setCollectionRef(testValue);

        {
          final Object v = ea.collectionRef();
          if (v != testValue) {
            fail('Expected getter $testValue, got $v');
          }
        }

        {
          final Object v = ea.record.getString('collectionRef');
          if (v != testValue) {
            fail('Expected field value $testValue, got $v');
          }
        }
      });
    }
  });

  test('ExternalAuthProvider', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final ExternalAuth ea = newExternalAuth(app);

    final List<String> testValues = <String>['test_1', 'test2', ''];
    for (int i = 0; i < testValues.length; i++) {
      final String testValue = testValues[i];
      await step(sprintf_('%d_%q', i, testValue), () async {
        ea.setProvider(testValue);

        {
          final Object v = ea.provider();
          if (v != testValue) {
            fail('Expected getter $testValue, got $v');
          }
        }

        {
          final Object v = ea.record.getString('provider');
          if (v != testValue) {
            fail('Expected field value $testValue, got $v');
          }
        }
      });
    }
  });

  test('ExternalAuthProviderId', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final ExternalAuth ea = newExternalAuth(app);

    final List<String> testValues = <String>['test_1', 'test2', ''];
    for (int i = 0; i < testValues.length; i++) {
      final String testValue = testValues[i];
      await step(sprintf_('%d_%q', i, testValue), () async {
        ea.setProviderId(testValue);

        {
          final Object v = ea.providerId();
          if (v != testValue) {
            fail('Expected getter $testValue, got $v');
          }
        }

        {
          final Object v = ea.record.getString('providerId');
          if (v != testValue) {
            fail('Expected field value $testValue, got $v');
          }
        }
      });
    }
  });

  test('ExternalAuthCreated', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final ExternalAuth ea = newExternalAuth(app);

    {
      final Object v = ea.created().toString();
      if (v != '') {
        fail('Expected empty created, got $v');
      }
    }

    final DateTimeValue now = nowDateTime();
    ea.record.setRaw('created', now);

    {
      final Object v = ea.created().toString();
      if (v != now.toString()) {
        fail('Expected ${now.toString()} created, got $v');
      }
    }
  });

  test('ExternalAuthUpdated', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final ExternalAuth ea = newExternalAuth(app);

    {
      final Object v = ea.updated().toString();
      if (v != '') {
        fail('Expected empty updated, got $v');
      }
    }

    final DateTimeValue now = nowDateTime();
    ea.record.setRaw('updated', now);

    {
      final Object v = ea.updated().toString();
      if (v != now.toString()) {
        fail('Expected ${now.toString()} updated, got $v');
      }
    }
  });

  test('ExternalAuthPreValidate', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final Collection externalAuthsCol = app.findCollectionByNameOrId(
      collectionNameExternalAuths,
    );

    final Record user = app.findAuthRecordByEmail('users', 'test@example.com');

    await step('no proxy record', () async {
      Object? err;
      ExternalAuth externalAuth = ExternalAuth();

      err = await errOf(() => app.validate(externalAuth));
      if (err == null) {
        fail('Expected collection validation error');
      }
    });

    await step('non-ExternalAuth collection', () async {
      Object? err;
      final ExternalAuth externalAuth = ExternalAuth();
      externalAuth.setProxyRecord(newRecord(newBaseCollection('invalid')));
      externalAuth.setRecordRef(user.id);
      externalAuth.setCollectionRef(user.collection().id);
      externalAuth.setProvider('gitlab');
      externalAuth.setProviderId('test123');

      err = await errOf(() => app.validate(externalAuth));
      if (err == null) {
        fail('Expected collection validation error');
      }
    });

    await step('ExternalAuth collection', () async {
      final ExternalAuth externalAuth = ExternalAuth();
      externalAuth.setProxyRecord(newRecord(externalAuthsCol));
      externalAuth.setRecordRef(user.id);
      externalAuth.setCollectionRef(user.collection().id);
      externalAuth.setProvider('gitlab');
      externalAuth.setProviderId('test123');

      await app.validate(externalAuth);
    });
  });

  test('ExternalAuthValidateHook', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final Record user = app.findAuthRecordByEmail('users', 'test@example.com');

    final Record demo1 = app.findRecordById('demo1', '84nmscqy84lsi1t');

    final List<_ExternalAuthValidateHook0> scenarios =
        <_ExternalAuthValidateHook0>[
          (
            name: 'empty',
            externalAuth: () {
              return newExternalAuth(app);
            },
            expectErrors: <String>[
              'collectionRef',
              'recordRef',
              'provider',
              'providerId',
            ],
          ),
          (
            name: 'non-auth collection',
            externalAuth: () {
              final ExternalAuth ea = newExternalAuth(app);
              ea.setCollectionRef(demo1.collection().id);
              ea.setRecordRef(demo1.id);
              ea.setProvider('gitlab');
              ea.setProviderId('test123');
              return ea;
            },
            expectErrors: <String>['collectionRef'],
          ),
          (
            name: 'disabled provider',
            externalAuth: () {
              final ExternalAuth ea = newExternalAuth(app);
              ea.setCollectionRef(user.collection().id);
              ea.setRecordRef('missing');
              ea.setProvider('apple');
              ea.setProviderId('test123');
              return ea;
            },
            expectErrors: <String>['recordRef'],
          ),
          (
            name: 'missing record id',
            externalAuth: () {
              final ExternalAuth ea = newExternalAuth(app);
              ea.setCollectionRef(user.collection().id);
              ea.setRecordRef('missing');
              ea.setProvider('gitlab');
              ea.setProviderId('test123');
              return ea;
            },
            expectErrors: <String>['recordRef'],
          ),
          (
            name: 'valid ref',
            externalAuth: () {
              final ExternalAuth ea = newExternalAuth(app);
              ea.setCollectionRef(user.collection().id);
              ea.setRecordRef(user.id);
              ea.setProvider('gitlab');
              ea.setProviderId('test123');
              return ea;
            },
            expectErrors: <String>[],
          ),
        ];

    for (final _ExternalAuthValidateHook0 s in scenarios) {
      await step(s.name, () async {
        final Object? errs = await errOf(() => app.validate(s.externalAuth()));
        testValidationErrors(errs, s.expectErrors);
      });
    }
  });

  group('ExternalAuthClearOnVerfiedUpgrade', () {
    test('unverified->no changes', () async {
      Object? err;
      final TestApp app = await newTestApp();
      addTearDown(app.cleanup);
      Record user = app.findAuthRecordByEmail('users', 'test@example.com');

      if (user.verified()) {
        fail('Expected user to be unverified');
      }

      late List<ExternalAuth> beforeAuths;
      err = await errOf(() async {
        beforeAuths = app.findAllExternalAuthsByRecord(user);
      });
      if (err != null || beforeAuths.isEmpty) {
        fail('Expected at least one external auth ($err)');
      }

      String oldTokenKey = user.tokenKey();

      await app.save(user);

      if (oldTokenKey != user.tokenKey()) {
        fail('Expected tokenKey to remain unchanged');
      }

      late List<ExternalAuth> afterAuths;
      err = await errOf(() async {
        afterAuths = app.findAllExternalAuthsByRecord(user);
      });
      if (err != null || afterAuths.length != beforeAuths.length) {
        fail(
          'Expected ${afterAuths.length} external auths, found ${beforeAuths.length} ($err)',
        );
      }
    });

    test('unverified->verified', () async {
      Object? err;
      final TestApp app = await newTestApp();
      addTearDown(app.cleanup);
      final Record user = app.findAuthRecordByEmail(
        'users',
        'test@example.com',
      );

      if (user.verified()) {
        fail('Expected user to be unverified');
      }

      late List<ExternalAuth> externalAuths;
      err = await errOf(() async {
        externalAuths = app.findAllExternalAuthsByRecord(user);
      });
      if (err != null || externalAuths.isEmpty) {
        fail('Expected at least one external auth ($err)');
      }

      final String oldTokenKey = user.tokenKey();

      user.setVerified(true);
      await app.save(user);

      if (oldTokenKey == user.tokenKey()) {
        fail('Expected tokenKey to be renewed');
      }

      err = await errOf(() async {
        externalAuths = app.findAllExternalAuthsByRecord(user);
      });
      if (err != null || externalAuths.isNotEmpty) {
        fail(
          'Expected all user external auths to be deleted, found ${externalAuths.length} ($err)',
        );
      }
    });

    test('verified->no changes', () async {
      Object? err;
      final TestApp app = await newTestApp();
      addTearDown(app.cleanup);
      final Record user = app.findAuthRecordByEmail(
        'users',
        'test3@example.com',
      );

      if (!user.verified()) {
        fail('Expected user to be verified');
      }

      late List<ExternalAuth> beforeAuths;
      err = await errOf(() async {
        beforeAuths = app.findAllExternalAuthsByRecord(user);
      });
      if (err != null || beforeAuths.isEmpty) {
        fail('Expected at least one external auth ($err)');
      }

      final String oldTokenKey = user.tokenKey();

      await app.save(user);

      if (oldTokenKey != user.tokenKey()) {
        fail('Expected tokenKey to remain unchanged');
      }

      late List<ExternalAuth> afterAuths;
      err = await errOf(() async {
        afterAuths = app.findAllExternalAuthsByRecord(user);
      });
      if (err != null || afterAuths.length != beforeAuths.length) {
        fail(
          'Expected ${afterAuths.length} external auths, found ${beforeAuths.length} ($err)',
        );
      }
    });
  });
}
