// Ported from: core/auth_origin_query_test.go

import 'package:pocketdox/src/core/record_model_superusers.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:test/test.dart';

import '../support/request.dart';
import '../support/test_app.dart';
import '../support/sprintf.dart';
import '../support/step.dart';

typedef _FindAllAuthOriginsByRecord0 = ({Record record, List<String> expected});
typedef _FindAllAuthOriginsByCollection0 = ({
  Collection collection,
  List<String> expected,
});
typedef _FindAuthOriginById0 = ({String id, bool expectError});
typedef _FindAuthOriginByRecordAndFingerprint0 = ({
  Record record,
  String fingerprint,
  bool expectError,
});
typedef _DeleteAllAuthOriginsByRecord0 = ({
  Record record,
  List<String> deletedIds,
});

void main() {
  test('FindAllAuthOriginsByRecord', () async {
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

    final Record client1 = app.findAuthRecordByEmail(
      'clients',
      'test@example.com',
    );

    final List<_FindAllAuthOriginsByRecord0> scenarios =
        <_FindAllAuthOriginsByRecord0>[
          (record: demo1, expected: <String>[]),
          (
            record: superuser2,
            expected: <String>[
              '5798yh833k6w6w0',
              'ic55o70g4f8pcl4',
              'dmy260k6ksjr4ib',
            ],
          ),
          (record: superuser4, expected: <String>[]),
          (record: client1, expected: <String>['9r2j0m74260ur8i']),
        ];

    for (final _FindAllAuthOriginsByRecord0 s in scenarios) {
      await step('${s.record.collection().name}_${s.record.id}', () async {
        final List<AuthOrigin> result = app.findAllAuthOriginsByRecord(
          s.record,
        );

        if (result.length != s.expected.length) {
          fail(
            'Expected total origins ${s.expected.length}, got ${result.length}',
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

  test('FindAllAuthOriginsByCollection', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final Collection demo1 = app.findCollectionByNameOrId('demo1');

    final Collection superusers = app.findCollectionByNameOrId(
      collectionNameSuperusers,
    );

    final Collection clients = app.findCollectionByNameOrId('clients');

    final List<_FindAllAuthOriginsByCollection0> scenarios =
        <_FindAllAuthOriginsByCollection0>[
          (collection: demo1, expected: <String>[]),
          (
            collection: superusers,
            expected: <String>[
              '5798yh833k6w6w0',
              'ic55o70g4f8pcl4',
              'dmy260k6ksjr4ib',
              '5f29jy38bf5zm3f',
            ],
          ),
          (collection: clients, expected: <String>['9r2j0m74260ur8i']),
        ];

    for (final _FindAllAuthOriginsByCollection0 s in scenarios) {
      await step(s.collection.name, () async {
        final List<AuthOrigin> result = app.findAllAuthOriginsByCollection(
          s.collection,
        );

        if (result.length != s.expected.length) {
          fail(
            'Expected total origins ${s.expected.length}, got ${result.length}',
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

  group('FindAuthOriginById', () {
    final List<_FindAuthOriginById0> scenarios = <_FindAuthOriginById0>[
      (id: '', expectError: true),
      (id: '84nmscqy84lsi1t', expectError: true),
      (id: '9r2j0m74260ur8i', expectError: false),
    ];

    for (final _FindAuthOriginById0 s in scenarios) {
      test(s.id, () async {
        Object? err;
        final TestApp app = await newTestApp();
        addTearDown(app.cleanup);
        late AuthOrigin result;
        err = await errOf(() async {
          result = app.findAuthOriginById(s.id);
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

  test('FindAuthOriginByRecordAndFingerprint', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final Record demo1 = app.findRecordById('demo1', '84nmscqy84lsi1t');

    final Record superuser2 = app.findAuthRecordByEmail(
      collectionNameSuperusers,
      'test2@example.com',
    );

    final List<_FindAuthOriginByRecordAndFingerprint0> scenarios =
        <_FindAuthOriginByRecordAndFingerprint0>[
          (
            record: demo1,
            fingerprint: '6afbfe481c31c08c55a746cccb88ece0',
            expectError: true,
          ),
          (record: superuser2, fingerprint: '', expectError: true),
          (record: superuser2, fingerprint: 'abc', expectError: true),
          (
            record: superuser2,
            fingerprint: '22bbbcbed36e25321f384ccf99f60057',
            expectError: false,
          ),
          (
            record: superuser2,
            fingerprint: '6afbfe481c31c08c55a746cccb88ece0',
            expectError: false,
          ),
        ];

    for (int i = 0; i < scenarios.length; i++) {
      final _FindAuthOriginByRecordAndFingerprint0 s = scenarios[i];
      await step(sprintf_('%d_%s_%s', i, s.record.id, s.fingerprint), () async {
        Object? err;
        late AuthOrigin result;
        err = await errOf(() async {
          result = app.findAuthOriginByRecordAndFingerprint(
            s.record,
            s.fingerprint,
          );
        });

        final bool hasErr = err != null;
        if (hasErr != s.expectError) {
          fail('Expected hasErr ${s.expectError}, got $hasErr ($err)');
        }

        if (hasErr) {
          return;
        }

        if (result.fingerprint() != s.fingerprint) {
          fail(
            'Expected origin with fingerprint ${s.fingerprint}, got ${result.fingerprint()}',
          );
        }

        if (result.recordRef() != s.record.id ||
            result.collectionRef() != s.record.collection().id) {
          fail(
            'Expected record ${s.record.id} (${s.record.collection().id}), got ${result.recordRef()} (${result.collectionRef()})',
          );
        }
      });
    }
  });

  test('DeleteAllAuthOriginsByRecord', () async {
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

    final Record client1 = app.findAuthRecordByEmail(
      'clients',
      'test@example.com',
    );

    final List<_DeleteAllAuthOriginsByRecord0> scenarios =
        <_DeleteAllAuthOriginsByRecord0>[
          (record: demo1, deletedIds: <String>[]),
          (
            record: superuser2,
            deletedIds: <String>[
              '5798yh833k6w6w0',
              'ic55o70g4f8pcl4',
              'dmy260k6ksjr4ib',
            ],
          ),
          (record: superuser4, deletedIds: <String>[]),
          (record: client1, deletedIds: <String>['9r2j0m74260ur8i']),
        ];

    for (int i = 0; i < scenarios.length; i++) {
      final _DeleteAllAuthOriginsByRecord0 s = scenarios[i];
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

          await app.deleteAllAuthOriginsByRecord(s.record);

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
