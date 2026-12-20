// Ported from: core/external_auth_query_test.go

import 'package:pocketdox/src/core/record_model_superusers.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/tools/dbx/dbx.dart' as dbx;
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:test/test.dart';

import '../support/request.dart';
import '../support/test_app.dart';
import '../support/sprintf.dart';
import '../support/step.dart';

typedef _FindAllExternalAuthsByRecord0 = ({
  Record record,
  List<String> expected,
});
typedef _FindAllExternalAuthsByCollection0 = ({
  Collection collection,
  List<String> expected,
});
typedef _FindFirstExternalAuthByExpr0 = ({
  dbx.Expression expr,
  String expectedId,
});
typedef _DeleteAllExternalAuthsByRecord0 = ({
  Record record,
  List<String> deletedIds,
});

void main() {
  test('FindAllExternalAuthsByRecord', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final Record demo1 = app.findRecordById('demo1', '84nmscqy84lsi1t');

    final Record superuser1 = app.findAuthRecordByEmail(
      collectionNameSuperusers,
      'test@example.com',
    );

    final Record user1 = app.findAuthRecordByEmail('users', 'test@example.com');

    final Record user2 = app.findAuthRecordByEmail(
      'users',
      'test2@example.com',
    );

    final Record user3 = app.findAuthRecordByEmail(
      'users',
      'test3@example.com',
    );

    final Record client1 = app.findAuthRecordByEmail(
      'clients',
      'test@example.com',
    );

    final List<_FindAllExternalAuthsByRecord0> scenarios =
        <_FindAllExternalAuthsByRecord0>[
          (record: demo1, expected: <String>[]),
          (record: superuser1, expected: <String>[]),
          (record: client1, expected: <String>['f1z5b3843pzc964']),
          (
            record: user1,
            expected: <String>['clmflokuq1xl341', 'dlmflokuq1xl342'],
          ),
          (record: user2, expected: <String>[]),
          (record: user3, expected: <String>['5eto7nmys833164']),
        ];

    for (final _FindAllExternalAuthsByRecord0 s in scenarios) {
      await step('${s.record.collection().name}_${s.record.id}', () async {
        final List<ExternalAuth> result = app.findAllExternalAuthsByRecord(
          s.record,
        );

        if (result.length != s.expected.length) {
          fail(
            'Expected total models ${s.expected.length}, got ${result.length}',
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

  test('FindAllExternalAuthsByCollection', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final Collection demo1 = app.findCollectionByNameOrId('demo1');

    final Collection superusers = app.findCollectionByNameOrId(
      collectionNameSuperusers,
    );

    final Collection clients = app.findCollectionByNameOrId('clients');

    final Collection users = app.findCollectionByNameOrId('users');

    final List<_FindAllExternalAuthsByCollection0> scenarios =
        <_FindAllExternalAuthsByCollection0>[
          (collection: demo1, expected: <String>[]),
          (collection: superusers, expected: <String>[]),
          (collection: clients, expected: <String>['f1z5b3843pzc964']),
          (
            collection: users,
            expected: <String>[
              '5eto7nmys833164',
              'clmflokuq1xl341',
              'dlmflokuq1xl342',
            ],
          ),
        ];

    for (final _FindAllExternalAuthsByCollection0 s in scenarios) {
      await step(s.collection.name, () async {
        final List<ExternalAuth> result = app.findAllExternalAuthsByCollection(
          s.collection,
        );

        if (result.length != s.expected.length) {
          fail(
            'Expected total models ${s.expected.length}, got ${result.length}',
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

  group('FindFirstExternalAuthByExpr', () {
    final List<_FindFirstExternalAuthByExpr0> scenarios =
        <_FindFirstExternalAuthByExpr0>[
          (
            expr: dbx.hashExp(<String, Object?>{'collectionRef': 'invalid'}),
            expectedId: '',
          ),
          (
            expr: dbx.hashExp(<String, Object?>{
              'collectionRef': '_pb_users_auth_',
            }),
            expectedId: '5eto7nmys833164',
          ),
          (
            expr: dbx.hashExp(<String, Object?>{
              'collectionRef': '_pb_users_auth_',
              'provider': 'gitlab',
            }),
            expectedId: 'dlmflokuq1xl342',
          ),
        ];

    for (int i = 0; i < scenarios.length; i++) {
      final _FindFirstExternalAuthByExpr0 s = scenarios[i];
      test(sprintf_('%d_%v', i, s.expr.build(<String, Object?>{})), () async {
        Object? err;
        final TestApp app = await newTestApp();
        addTearDown(app.cleanup);
        late ExternalAuth result;
        err = await errOf(() async {
          result = app.findFirstExternalAuthByExpr(s.expr);
        });

        final bool hasErr = err != null;
        final bool expectErr = s.expectedId == '';
        if (hasErr != expectErr) {
          fail('Expected hasErr $expectErr, got $hasErr');
        }

        if (hasErr) {
          return;
        }

        if (result.id != s.expectedId) {
          fail('Expected id ${s.expectedId}, got ${result.id}');
        }
      });
    }
  });

  test('DeleteAllExternalAuthsByRecord', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final Record demo1 = app.findRecordById('demo1', '84nmscqy84lsi1t');

    final Record user1 = app.findAuthRecordByEmail('users', 'test@example.com');

    final Record client1 = app.findAuthRecordByEmail(
      'clients',
      'test@example.com',
    );

    final Record client2 = app.findAuthRecordByEmail(
      'clients',
      'test2@example.com',
    );

    final List<_DeleteAllExternalAuthsByRecord0> scenarios =
        <_DeleteAllExternalAuthsByRecord0>[
          (record: demo1, deletedIds: <String>[]),
          (
            record: user1,
            deletedIds: <String>['dlmflokuq1xl342', 'clmflokuq1xl341'],
          ),
          (record: client1, deletedIds: <String>['f1z5b3843pzc964']),
          (record: client2, deletedIds: <String>[]),
        ];

    for (int i = 0; i < scenarios.length; i++) {
      final _DeleteAllExternalAuthsByRecord0 s = scenarios[i];
      await step(
        sprintf_('%d_%s_%s', i, s.record.collection().name, s.record.id),
        () async {
          final TestApp app = await newTestApp();
          addTearDown(app.cleanup);

          final List<String> deletedIds = <String>[];
          app.onRecordDelete().bindFunc((RecordEvent e) async {
            deletedIds.add(e.record!.id);
            return e.next();
          });

          await app.deleteAllExternalAuthsByRecord(s.record);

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
}
