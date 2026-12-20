// Ported from: core/db_tx_test.go
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/core/record_model_superusers.dart';
import 'package:pocketdox/src/tools/hook/tagged.dart';
import 'package:test/test.dart';

import '../support/request.dart';
import '../support/test_app.dart';

/// The Go tests ignore the error of "FindAuthRecordByEmail" and compare the record with nil.
Record? _findSuperuser(App app) {
  try {
    return app.findAuthRecordByEmail(
      collectionNameSuperusers,
      'test@example.com',
    );
  } on Object {
    return null;
  }
}

void main() {
  group('RunInTransaction', () {
    late TestApp app;
    setUpAll(() async => app = await newTestApp());
    tearDownAll(() => app.cleanup());

    test('failed nested transaction', () async {
      // the error of the outer transaction is ignored (like in Go)
      await errOf(
        () => app.runInTransaction((App txApp) async {
          final Record? superuser = _findSuperuser(txApp);

          await txApp.runInTransaction((App tx2Dao) async {
            await tx2Dao.delete(superuser!);
            throw Exception('test error');
          });
        }),
      );

      // superuser should still exist
      expect(
        _findSuperuser(app),
        isNotNull,
        reason: 'Expected superuser test@example.com to not be deleted',
      );
    });

    test('successful nested transaction', () async {
      await errOf(
        () => app.runInTransaction((App txApp) async {
          final Record? superuser = _findSuperuser(txApp);

          await txApp.runInTransaction(
            (App tx2Dao) => tx2Dao.delete(superuser!),
          );
        }),
      );

      // superuser should have been deleted
      final Record? superuser = _findSuperuser(app);
      expect(
        superuser,
        isNull,
        reason:
            'Expected superuser test@example.com to be deleted, found $superuser',
      );
    });
  });

  for (final bool success in <bool>[false, true]) {
    test(
      success
          ? 'TransactionHooksCallsOnSuccess'
          : 'TransactionHooksCallsOnFailure',
      () async {
        final TestApp app = await newTestApp();
        addTearDown(app.cleanup);

        int createHookCalls = 0;
        int updateHookCalls = 0;
        int deleteHookCalls = 0;
        int afterCreateHookCalls = 0;
        int afterUpdateHookCalls = 0;
        int afterDeleteHookCalls = 0;

        app.onModelCreate().bindFunc((ModelEvent e) {
          createHookCalls++;
          return e.next();
        });

        app.onModelUpdate().bindFunc((ModelEvent e) {
          updateHookCalls++;
          return e.next();
        });

        app.onModelDelete().bindFunc((ModelEvent e) {
          deleteHookCalls++;
          return e.next();
        });

        app.onModelAfterCreateSuccess().bindFunc((ModelEvent e) {
          if (success && e.app.isTransactional()) {
            fail('Expected e.App to be non-transactional');
          }

          afterCreateHookCalls++;
          return e.next();
        });

        app.onModelAfterUpdateSuccess().bindFunc((ModelEvent e) {
          if (success && e.app.isTransactional()) {
            fail('Expected e.App to be non-transactional');
          }

          afterUpdateHookCalls++;
          return e.next();
        });

        app.onModelAfterDeleteSuccess().bindFunc((ModelEvent e) {
          if (success && e.app.isTransactional()) {
            fail('Expected e.App to be non-transactional');
          }

          afterDeleteHookCalls++;
          return e.next();
        });

        final Record existingModel = app.findAuthRecordByEmail(
          collectionNameSuperusers,
          'test@example.com',
        );

        await errOf(
          () => app.runInTransaction(
            (App txApp1) => txApp1.runInTransaction((App txApp2) async {
              // test create
              // ---
              final Record newModel = Record(existingModel.collection())
                ..setEmail('test_new1@example.com')
                ..setPassword('1234567890');
              await txApp2.save(newModel);

              // test update (twice)
              // ---
              await txApp2.save(existingModel);
              await txApp2.save(existingModel);

              // test delete
              // ---
              await txApp2.delete(newModel);

              if (!success) throw Exception('test_tx_error');
            }),
          ),
        );

        expect(
          createHookCalls,
          1,
          reason: 'Expected createHookCalls to be called 1 time',
        );
        expect(
          updateHookCalls,
          2,
          reason: 'Expected updateHookCalls to be called 2 times',
        );
        expect(
          deleteHookCalls,
          1,
          reason: 'Expected deleteHookCalls to be called 1 time',
        );
        expect(
          afterCreateHookCalls,
          success ? 1 : 0,
          reason: 'afterCreateHookCalls',
        );
        expect(
          afterUpdateHookCalls,
          success ? 2 : 0,
          reason: 'afterUpdateHookCalls',
        );
        expect(
          afterDeleteHookCalls,
          success ? 1 : 0,
          reason: 'afterDeleteHookCalls',
        );
      },
    );
  }

  /// the shared body of the TestTransactionFromInner*Hook tests
  void innerHookTest(
    String name, {
    required String executeEvent,
    required String afterEvent,
    required Future<void> Function(TestApp app) run,
  }) {
    test(name, () async {
      final TestApp app = await newTestApp();
      addTearDown(app.cleanup);

      final TaggedHook<RecordEvent> execute = switch (executeEvent) {
        'OnRecordCreateExecute' => app.onRecordCreateExecute(<String>['demo2']),
        'OnRecordUpdateExecute' => app.onRecordUpdateExecute(<String>['demo2']),
        _ => app.onRecordDeleteExecute(<String>['demo2']),
      };
      execute.bindFunc((RecordEvent e) {
        final App originalApp = e.app;
        return e.app.runInTransaction((App txApp) async {
          e.app = txApp;
          try {
            await e.next();
          } finally {
            e.app = originalApp;
          }
        });
      });

      final TaggedHook<RecordEvent> after = switch (afterEvent) {
        'OnRecordAfterCreateSuccess' => app.onRecordAfterCreateSuccess(<String>[
          'demo2',
        ]),
        'OnRecordAfterUpdateSuccess' => app.onRecordAfterUpdateSuccess(<String>[
          'demo2',
        ]),
        _ => app.onRecordAfterDeleteSuccess(<String>['demo2']),
      };
      after.bindFunc((RecordEvent e) {
        if (e.app.isTransactional()) {
          fail('Expected e.App to be non-transactional');
        }

        // perform a db query with the app instance to ensure that it is still valid
        e.app.findFirstRecordByFilter('demo2', '1=1');

        return e.next();
      });

      await run(app);

      final Map<String, int> expectedHookCalls = <String, int>{
        executeEvent: 1,
        afterEvent: 1,
      };
      for (final MapEntry<String, int> entry in expectedHookCalls.entries) {
        final int? found = app.eventCalls[entry.key];
        expect(
          found,
          entry.value,
          reason: 'Expected "${entry.key}" ${entry.value} calls, got $found',
        );
      }
    });
  }

  innerHookTest(
    'TransactionFromInnerCreateHook',
    executeEvent: 'OnRecordCreateExecute',
    afterEvent: 'OnRecordAfterCreateSuccess',
    run: (TestApp app) async {
      final Collection collection = app.findCollectionByNameOrId('demo2');

      final Record record = Record(collection)..set('title', 'test_inner_tx');

      await app.save(record);
    },
  );

  innerHookTest(
    'TransactionFromInnerUpdateHook',
    executeEvent: 'OnRecordUpdateExecute',
    afterEvent: 'OnRecordAfterUpdateSuccess',
    run: (TestApp app) async {
      final Record existingModel = app.findFirstRecordByFilter('demo2', '1=1');

      await app.save(existingModel);
    },
  );

  innerHookTest(
    'TransactionFromInnerDeleteHook',
    executeEvent: 'OnRecordDeleteExecute',
    afterEvent: 'OnRecordAfterDeleteSuccess',
    run: (TestApp app) async {
      final Record existingModel = app.findFirstRecordByFilter('demo2', '1=1');

      await app.delete(existingModel);
    },
  );
}
