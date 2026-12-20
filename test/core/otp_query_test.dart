// Ported from: core/otp_query_test.go
import 'dart:async';

import 'package:pocketdox/src/core/record_model_superusers.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:test/test.dart';

import '../support/request.dart';
import '../support/test_app.dart';
import '../support/sprintf.dart';
import '../support/step.dart';
import '../support/dynamic_stubs.dart';

typedef _FindAllOTPsByRecord0 = ({Record record, List<String> expected});
typedef _FindAllOTPsByCollection0 = ({
  Collection collection,
  List<String> expected,
});
typedef _FindOTPById0 = ({String id, bool expectError});
typedef _DeleteAllOTPsByRecord0 = ({Record record, List<String> deletedIds});

void main() {
  test('FindAllOTPsByRecord', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    await stubOTPRecords(app);

    final Record demo1 = app.findRecordById('demo1', '84nmscqy84lsi1t');

    final Record superuser2 = app.findAuthRecordByEmail(
      collectionNameSuperusers,
      'test2@example.com',
    );

    final Record superuser4 = app.findAuthRecordByEmail(
      collectionNameSuperusers,
      'test4@example.com',
    );

    final Record user1 = app.findAuthRecordByEmail('users', 'test@example.com');

    final List<_FindAllOTPsByRecord0> scenarios = <_FindAllOTPsByRecord0>[
      (record: demo1, expected: <String>[]),
      (
        record: superuser2,
        expected: <String>[
          'superuser2_0',
          'superuser2_1',
          'superuser2_3',
          'superuser2_2',
          'superuser2_4',
        ],
      ),
      (record: superuser4, expected: <String>[]),
      (record: user1, expected: <String>['user1_0']),
    ];

    for (final _FindAllOTPsByRecord0 s in scenarios) {
      await step('${s.record.collection().name}_${s.record.id}', () async {
        final List<OTP> result = app.findAllOTPsByRecord(s.record);

        if (result.length != s.expected.length) {
          fail(
            'Expected total otps ${s.expected.length}, got ${result.length}',
          );
        }

        for (int i = 0; i < s.expected.length; i++) {
          final String id = s.expected[i];
          if (result[i].id != id) {
            fail('[$i] Expected id $id, got ${result[i].id}');
          }
        }
      });
    }
  });

  test('FindAllOTPsByCollection', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    await stubOTPRecords(app);

    final Collection demo1 = app.findCollectionByNameOrId('demo1');

    final Collection superusers = app.findCollectionByNameOrId(
      collectionNameSuperusers,
    );

    final Collection clients = app.findCollectionByNameOrId('clients');

    final Collection users = app.findCollectionByNameOrId('users');

    final List<_FindAllOTPsByCollection0> scenarios =
        <_FindAllOTPsByCollection0>[
          (collection: demo1, expected: <String>[]),
          (
            collection: superusers,
            expected: <String>[
              'superuser2_0',
              'superuser2_1',
              'superuser2_3',
              'superuser3_0',
              'superuser3_1',
              'superuser2_2',
              'superuser2_4',
            ],
          ),
          (collection: clients, expected: <String>[]),
          (collection: users, expected: <String>['user1_0']),
        ];

    for (final _FindAllOTPsByCollection0 s in scenarios) {
      await step(s.collection.name, () async {
        final List<OTP> result = app.findAllOTPsByCollection(s.collection);

        if (result.length != s.expected.length) {
          fail(
            'Expected total otps ${s.expected.length}, got ${result.length}',
          );
        }

        for (int i = 0; i < s.expected.length; i++) {
          final String id = s.expected[i];
          if (result[i].id != id) {
            fail('[$i] Expected id $id, got ${result[i].id}');
          }
        }
      });
    }
  });

  test('FindOTPById', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    await stubOTPRecords(app);

    final List<_FindOTPById0> scenarios = <_FindOTPById0>[
      (id: '', expectError: true),
      (id: '84nmscqy84lsi1t', expectError: true),
      (id: 'superuser2_0', expectError: false),
      (id: 'superuser2_4', expectError: false),
      (id: 'user1_0', expectError: false),
    ];

    for (final _FindOTPById0 s in scenarios) {
      await step(s.id, () async {
        Object? err;
        late OTP result;
        err = await errOf(() async {
          result = app.findOTPById(s.id);
        });

        final bool hasErr = err != null;
        if (hasErr != s.expectError) {
          fail('Expected hasErr ${s.expectError}, got $hasErr ($err)');
        }

        if (hasErr) {
          return;
        }

        if (result.id != s.id) {
          fail('Expected record with id ${s.id}, got ${result.id}');
        }
      });
    }
  });

  test('DeleteAllOTPsByRecord', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final Record demo1 = app.findRecordById('demo1', '84nmscqy84lsi1t');

    final Record superuser2 = app.findAuthRecordByEmail(
      collectionNameSuperusers,
      'test2@example.com',
    );

    final Record superuser4 = app.findAuthRecordByEmail(
      collectionNameSuperusers,
      'test4@example.com',
    );

    final Record user1 = app.findAuthRecordByEmail('users', 'test@example.com');

    final List<_DeleteAllOTPsByRecord0> scenarios = <_DeleteAllOTPsByRecord0>[
      (record: demo1, deletedIds: <String>[]),
      (
        record: superuser2,
        deletedIds: <String>[
          'superuser2_0',
          'superuser2_1',
          'superuser2_3',
          'superuser2_2',
          'superuser2_4',
        ],
      ),
      (record: superuser4, deletedIds: <String>[]),
      (record: user1, deletedIds: <String>['user1_0']),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final _DeleteAllOTPsByRecord0 s = scenarios[i];
      await step(
        sprintf_('%d_%s_%s', i, s.record.collection().name, s.record.id),
        () async {
          final TestApp app = await newTestApp();
          addTearDown(app.cleanup);

          await stubOTPRecords(app);

          final List<String> deletedIds = <String>[];
          app.onRecordAfterDeleteSuccess().bindFunc((RecordEvent e) async {
            deletedIds.add(e.record!.id);
            return e.next();
          });

          await app.deleteAllOTPsByRecord(s.record);

          if (deletedIds.length != s.deletedIds.length) {
            fail('Expected deleted ids\n${s.deletedIds}\ngot\n$deletedIds');
          }

          for (final String id in s.deletedIds) {
            if (!deletedIds.contains(id)) {
              fail('Expected to find deleted id $id in $deletedIds');
            }
          }
        },
      );
    }
  });

  test('DeleteExpiredOTPs', () async {
    Future<void> checkDeletedIds(
      TestApp app,
      List<String> expectedDeletedIds,
    ) async {
      await stubOTPRecords(app);

      final List<String> deletedIds = <String>[];
      app.onRecordAfterDeleteSuccess().bindFunc((RecordEvent e) async {
        deletedIds.add(e.record!.id);
        return e.next();
      });

      await app.deleteExpiredOTPs();

      if (deletedIds.length != expectedDeletedIds.length) {
        fail('Expected deleted ids\n$expectedDeletedIds\ngot\n$deletedIds');
      }

      for (final String id in expectedDeletedIds) {
        if (!deletedIds.contains(id)) {
          fail('Expected to find deleted id $id in $deletedIds');
        }
      }
    }

    await step('default test collections', () async {
      final TestApp app = await newTestApp();
      addTearDown(app.cleanup);

      await checkDeletedIds(app, <String>[
        'user1_0',
        'superuser2_2',
        'superuser2_4',
      ]);
    });

    await step('otp collection duration mock', () async {
      final TestApp app = await newTestApp();
      addTearDown(app.cleanup);

      final Collection superusers = app.findCollectionByNameOrId(
        collectionNameSuperusers,
      );
      superusers.otp.duration = 60;
      await app.save(superusers);

      await checkDeletedIds(app, <String>[
        'user1_0',
        'superuser2_2',
        'superuser2_4',
        'superuser3_1',
      ]);
    });
  });
}
