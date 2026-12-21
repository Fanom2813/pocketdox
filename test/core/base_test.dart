// Partial port of: core/base_test.go (missing: TestBaseAppContext and TestBaseAppWithContext, because Dart has no
// context.Context and no WithContext; the synctest based logger tests run with the real clock instead)
import 'dart:async';
import 'dart:io';

import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/db_connect.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/tools/dbx/dbx.dart';
import 'package:pocketdox/src/tools/filesystem/filesystem.dart' as filesystem;
import 'package:pocketdox/src/tools/hook/hook.dart';
import 'package:pocketdox/src/tools/hook/tagged.dart';
import 'package:pocketdox/src/tools/logger/logger.dart';
import 'package:pocketdox/src/tools/mailer/mailer.dart';
import 'package:test/test.dart';

import '../support/request.dart';
import '../support/test_app.dart';

/// A fresh data dir for the apps of the tests that don't use the test data.
Directory _newDataDir() {
  final Directory d = Directory.systemTemp.createTempSync(
    'pb_base_app_test_data_dir_',
  );
  addTearDown(() {
    if (d.existsSync()) d.deleteSync(recursive: true);
  });
  return d;
}

BaseApp _newBaseApp({String encryptionEnv = '', bool isDev = false}) => BaseApp(
  BaseAppConfig(
    dataDir: _newDataDir().path,
    encryptionEnv: encryptionEnv,
    isDev: isDev,
  ),
);

Future<void> _assertLogsCount(App app, int expected) async {
  final int total = app.countLogs();
  expect(total, expected, reason: 'Expected $expected log(s), got $total');
}

/// Polls until [check] passes (the logs are written in the background).
Future<void> _eventually(
  FutureOr<bool> Function() check, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  final Stopwatch w = Stopwatch()..start();
  while (!await check()) {
    if (w.elapsed > timeout) fail('timeout');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  test('NewBaseApp', () {
    final Directory dir = _newDataDir();
    final BaseApp app = BaseApp(
      BaseAppConfig(dataDir: dir.path, encryptionEnv: 'test_env', isDev: true),
    );

    expect(
      app.dataDir(),
      dir.path,
      reason: 'expected DataDir ${dir.path}, got ${app.dataDir()}',
    );
    expect(
      app.encryptionEnv(),
      'test_env',
      reason: 'expected EncryptionEnv test_env, got ${app.encryptionEnv()}',
    );
    expect(
      app.isDev(),
      isTrue,
      reason: 'expected IsDev true, got ${app.isDev()}',
    );
    expect(app.store(), isNotNull, reason: 'expected Store to be set, got nil');
    expect(
      app.settings(),
      isNotNull,
      reason: 'expected Settings to be set, got nil',
    );
    expect(
      app.subscriptionsBroker(),
      isNotNull,
      reason: 'expected SubscriptionsBroker to be set, got nil',
    );
    expect(app.cron(), isNotNull, reason: 'expected Cron to be set, got nil');
  });

  test('bindSystemModelHooks does not count as a user hook', () {
    final BaseApp app = _newBaseApp();
    expect(app.hasModelHooks(), isFalse);
    app.bindSystemModelHooks(
      () => app.onModelAfterCreateSuccess().bind(Handler<ModelEvent>(func: (ModelEvent e) => e.next())),
    );
    expect(app.hasModelHooks(), isFalse);
    app.onModelAfterCreateSuccess().bind(Handler<ModelEvent>(func: (ModelEvent e) => e.next()));
    expect(app.hasModelHooks(), isTrue);
  });

  test('the stop writes every queued log before the db is closed', () async {
    final Directory dir = _newDataDir();
    final BaseApp app = BaseApp(BaseAppConfig(dataDir: dir.path));
    addTearDown(app.clearBootstrap);
    await app.bootstrap();
    // two full batches go to the background, and a rest waits in the queue
    for (int i = 0; i < 450; i++) {
      app.logger().warn('log $i');
    }
    await app.clearBootstrap();
    await app.bootstrap();
    expect(app.countLogs(), 450);
  });

  test('BaseAppBootstrap', () async {
    final Directory dir = _newDataDir();
    final BaseApp app = BaseApp(BaseAppConfig(dataDir: dir.path));
    addTearDown(app.clearBootstrap);

    expect(
      app.isBootstrapped(),
      isFalse,
      reason: "Didn't expect the application to be bootstrapped.",
    );

    await app.bootstrap();

    expect(
      app.isBootstrapped(),
      isTrue,
      reason: 'Expected the application to be bootstrapped.',
    );
    expect(
      dir.existsSync(),
      isTrue,
      reason: 'Expected test data directory to be created.',
    );

    // Go compares the DB builders with nil; in Dart they throw when the app is not bootstrapped
    final Map<String, Object? Function()> dbs = <String, Object? Function()>{
      'db': app.db,
      'concurrentDB': app.concurrentDB,
      'nonconcurrentDB': app.nonconcurrentDB,
      'auxDB': app.auxDB,
      'auxConcurrentDB': app.auxConcurrentDB,
      'auxNonconcurrentDB': app.auxNonconcurrentDB,
    };

    for (final MapEntry<String, Object? Function()> e in dbs.entries) {
      expect(
        await errOf(e.value),
        isNull,
        reason: '[before] ${e.key} expected to be set',
      );
    }
    expect(app.settings(), isNotNull, reason: '[before] settings');
    expect(app.logger(), isNotNull, reason: '[before] logger');
    expect(
      app.cachedCollections,
      isNotNull,
      reason: '[before] cached collections',
    );

    // reset
    await app.clearBootstrap();

    for (final MapEntry<String, Object? Function()> e in dbs.entries) {
      expect(
        await errOf(e.value),
        isNotNull,
        reason: '[after] ${e.key} expected to be nil',
      );
    }
    expect(app.settings(), isNotNull, reason: '[after] settings');
    expect(app.logger(), isNotNull, reason: '[after] logger');
    expect(
      app.cachedCollections,
      isNotNull,
      reason: '[after] cached collections',
    );
  });

  test('NewBaseAppTx', () async {
    final BaseApp app = _newBaseApp();
    addTearDown(app.clearBootstrap);

    await app.bootstrap();

    void mustNotHaveTx(App app) {
      expect(
        app.isTransactional(),
        isFalse,
        reason: "Didn't expect the app to be transactional",
      );
      expect(
        app.txInfo(),
        isNull,
        reason: "Didn't expect the app.txInfo to be loaded",
      );
    }

    void mustHaveTx(App app) {
      expect(
        app.isTransactional(),
        isTrue,
        reason: 'Expected the app to be transactional',
      );
      expect(
        app.txInfo(),
        isNotNull,
        reason: 'Expected the app.txInfo to be loaded',
      );
    }

    mustNotHaveTx(app);

    await app.runInTransaction((App txApp) {
      mustHaveTx(txApp);
    });

    mustNotHaveTx(app);
  });

  test("BaseAppNewMailClient", () {
    final BaseApp app = _newBaseApp(encryptionEnv: 'pb_test_env');

    final Mailer client1 = app.newMailClient();
    expect(
      client1,
      isA<Sendmail>(),
      reason: 'Expected mailer.Sendmail instance, got $client1',
    );
    expect(
      (client1 as Sendmail).onSend().length(),
      greaterThan(0),
      reason: 'Expected OnSend hook to be registered',
    );

    app.settings().smtp.enabled = true;

    final Mailer client2 = app.newMailClient();
    expect(
      client2,
      isA<SMTPClient>(),
      reason: 'Expected mailer.SMTPClient instance, got $client2',
    );
    expect(
      (client2 as SMTPClient).onSend().length(),
      greaterThan(0),
      reason: 'Expected OnSend hook to be registered',
    );
  });

  test('BaseAppNewFilesystem', () async {
    final BaseApp app = _newBaseApp();

    // local
    final filesystem.System local = app.newFilesystem();
    await local.close();

    // misconfigured s3
    app.settings().s3.enabled = true;
    final Object? s3Err = await errOf(app.newFilesystem);
    expect(s3Err, isNotNull, reason: 'Expected S3 error, got nil');
  });

  test('BaseAppNewBackupsFilesystem', () async {
    final BaseApp app = _newBaseApp();

    // local
    final filesystem.System local = app.newBackupsFilesystem();
    await local.close();

    // misconfigured s3
    app.settings().backups.s3.enabled = true;
    final Object? s3Err = await errOf(app.newBackupsFilesystem);
    expect(s3Err, isNotNull, reason: 'Expected S3 error, got nil');
  });

  const int logsThreshold = 200;

  group('BaseAppLoggerWrites', () {
    late TestApp app;
    setUpAll(() async {
      // note: Go runs these inside synctest with a fake clock; here the real clock is used
      // (the 3s flush timer is not reached because the checks are done right after the writes)
      app = await newTestApp();

      // clear old logs
      await app.deleteOldLogs(DateTime.now());
    });
    tearDownAll(() => app.cleanup());

    test('disabled logs retention', () async {
      app.settings().logs.maxDays = 0;

      for (int i = 0; i < logsThreshold + 1; i++) {
        app.logger().error('test');
      }

      // short delay for the non-blocking write
      await Future<void>.delayed(const Duration(milliseconds: 100));

      await _assertLogsCount(app, 0);
    });

    test('test batch logs writes', () async {
      app.settings().logs.maxDays = 2;

      for (int i = 0; i < logsThreshold - 1; i++) {
        app.logger().error('test');
      }

      // short delay for the non-blocking write
      await Future<void>.delayed(const Duration(milliseconds: 100));

      // below threshold
      await _assertLogsCount(app, 0);

      // threshold reached -> should trigger batch write
      app.logger().error('test');

      // should be skipped from this batch and added for the next
      app.logger().error('test');

      // short delay for the non-blocking write
      await _eventually(() => app.countLogs() == logsThreshold);

      await _assertLogsCount(app, logsThreshold);
    });
  });

  group('BaseAppLoggerWritesAwaited', () {
    late TestApp app;
    setUpAll(() async {
      app = await newTestApp();

      // clear old logs
      await app.deleteOldLogs(DateTime.now());

      // enable logs persistence
      app.settings().logs.maxDays = 1;
      await app.save(app.settings());
    });
    tearDownAll(() => app.cleanup());

    test('flush on timer tick', () async {
      final Completer<void> done = Completer<void>();

      final TaggedHook<ModelEvent> logsHook = app.onModelAfterCreateSuccess(
        <String>['_logs'],
      );
      final String hookId = logsHook.bindFunc((ModelEvent e) {
        if (!done.isCompleted) done.complete();
        return e.next();
      });
      addTearDown(() => logsHook.unbind(<String>[hookId]));

      app.logger().error('test');

      // short wait to ensure that there is no non-blocking write
      await Future<void>.delayed(const Duration(milliseconds: 500));

      await _assertLogsCount(app, 0);

      // wait for the ticker to write the db record
      await done.future.timeout(
        const Duration(seconds: 5),
        onTimeout: () => fail('ticker wait timeout'),
      );

      await _assertLogsCount(app, 1);
    });

    test('before ClearBootstrap flush', () async {
      app.logger().error('test');

      await app.bootstrap();

      await _assertLogsCount(app, 2);
    });

    test("batch flush inside aux transaction shouldn't hang", () async {
      final Completer<void> done = Completer<void>();
      int totalCreated = 0;

      final TaggedHook<ModelEvent> logsHook = app.onModelAfterCreateSuccess(
        <String>['_logs'],
      );
      final String hookId = logsHook.bindFunc((ModelEvent e) {
        totalCreated++;
        if (totalCreated == 200 && !done.isCompleted) done.complete();
        return e.next();
      });
      addTearDown(() => logsHook.unbind(<String>[hookId]));

      await app.auxRunInTransaction((App txApp) {
        for (int i = 0; i < logsThreshold; i++) {
          txApp.logger().error('test');
        }
      });

      // wait for the non-blocking write
      await done.future.timeout(
        const Duration(seconds: 1),
        onTimeout: () => fail('non-blocking write timeout'),
      );

      await _assertLogsCount(app, 202);

      // force clear to ensure that there are no other logs
      await app.bootstrap();

      await _assertLogsCount(app, 202);
    });
  });

  group('BaseAppRefreshSettingsLoggerMinLevelEnabled', () {
    final List<
      ({String name, bool isDev, int level, Map<int, bool> expectations})
    >
    scenarios =
        <({String name, bool isDev, int level, Map<int, bool> expectations})>[
          (
            name: 'dev mode',
            isDev: true,
            level: 4,
            expectations: <int, bool>{3: true, 4: true, 5: true},
          ),
          (
            name: 'nondev mode',
            isDev: false,
            level: 4,
            expectations: <int, bool>{3: false, 4: true, 5: true},
          ),
        ];

    for (final ({
          String name,
          bool isDev,
          int level,
          Map<int, bool> expectations,
        })
        s
        in scenarios) {
      test(s.name, () async {
        final BaseApp app = _newBaseApp(isDev: s.isDev);
        addTearDown(app.clearBootstrap);

        // silence the startup query logs of the dev mode
        await IOOverrides.runZoned(app.bootstrap, stdout: _SilentStdout.new);

        final BatchHandler handler = app.logger().handler;

        app.settings().logs.minLevel = s.level;

        await IOOverrides.runZoned(
          () => app.save(app.settings()),
          stdout: _SilentStdout.new,
        );

        for (final MapEntry<int, bool> e in s.expectations.entries) {
          final bool v = handler.enabled(e.key);
          expect(
            v,
            e.value,
            reason:
                'Expected level ${e.key} Enabled() to be ${e.value}, got $v',
          );
        }
      });
    }
  });

  // Go records the queries with QueryLogFunc/ExecLogFunc of the two *dbx.DB instances.
  // There is no such hook in Dart, so the route is observed through the connection types and the
  // visibility of the uncommitted data of an open transaction (a SELECT sent to the concurrent pool never sees it).
  group('BaseAppDBDualBuilder', () {
    test('builders', () async {
      final TestApp app = await newTestApp();
      addTearDown(app.cleanup);

      expect(app.concurrentDB().executor, isA<DbConnection>());
      expect(app.nonconcurrentDB().executor, isA<WriteDb>());
      expect(
        app.concurrentDB(),
        isNot(same(app.nonconcurrentDB())),
        reason: 'Expected data db builders to be different',
      );
      expect(
        app.auxConcurrentDB(),
        isNot(same(app.auxNonconcurrentDB())),
        reason: 'Expected auxiliary db builders to be different',
      );
    });

    final List<
      ({
        String name,
        Builder Function(App) db,
        Future<void> Function(App, Future<void> Function(App)) tx,
      })
    >
    scenarios =
        <
          ({
            String name,
            Builder Function(App) db,
            Future<void> Function(App, Future<void> Function(App)) tx,
          })
        >[
          (
            name: 'data',
            db: (App a) => a.db(),
            tx: (App a, Future<void> Function(App) fn) =>
                a.runInTransaction(fn),
          ),
          (
            name: 'aux',
            db: (App a) => a.auxDB(),
            tx: (App a, Future<void> Function(App) fn) =>
                a.auxRunInTransaction(fn),
          ),
        ];

    for (final ({
          String name,
          Builder Function(App) db,
          Future<void> Function(App, Future<void> Function(App)) tx,
        })
        s
        in scenarios) {
      test(s.name, () async {
        final TestApp app = await newTestApp();
        addTearDown(app.cleanup);

        // regular queries
        final List<String> regularTests = <String>[
          '  \n  sEleCt 1',
          'With abc(x) AS (select 2) SELECT x FROM abc',
          'create table t1(x int)',
          'insert into t1(x) values(1)',
          'update t1 set x = 2',
          'delete from t1',
        ];
        for (final String q in regularTests) {
          final Object? err = await errOf(
            () async => await s.db(app).newQuery(q).execute(),
          );
          expect(
            err,
            isNull,
            reason: 'Failed to execute query "$q" error: $err',
          );
        }

        await s.tx(app, (App txApp) async {
          final List<String> txTests = <String>[
            'select 3',
            ' \n WITH abc(x) AS (select 4) SELECT x FROM abc',
            'create table t2(x int)',
            'insert into t2(x) values(1)',
            'update t2 set x = 2',
            'delete from t2',
          ];
          for (final String q in txTests) {
            final Object? err = await errOf(
              () async => await s.db(txApp).newQuery(q).execute(),
            );
            expect(
              err,
              isNull,
              reason: 'Failed to execute query "$q" error: $err',
            );
          }

          // inside a transaction everything uses the tx connection, so the uncommitted table is visible...
          await s.db(txApp).newQuery('create table t3(x int)').execute();
          final Object? inTx = await errOf(
            () async =>
                await s.db(txApp).newQuery('select * from t3').execute(),
          );
          expect(
            inTx,
            isNull,
            reason:
                'Expected the uncommitted table to be visible in the transaction, got $inTx',
          );

          // ...while a select from the non-tx app is routed to the concurrent pool and must not see it
          final Object? outside = await errOf(
            () => s.db(app).newQuery('select * from t3').rows(),
          );
          expect(
            outside,
            isNotNull,
            reason: 'Expected the select outside of the transaction to use the concurrent pool',
          );

          // Go routes also the Execute() of a SELECT to the concurrent pool, so it must not wait for the open write transaction
          final Object? executed = await Future.any<Object?>(<Future<Object?>>[
            Future<Object?>(() => s.db(app).newQuery('select 1').execute()),
            Future<Object?>.delayed(
              const Duration(seconds: 1),
              () => 'timeout',
            ),
          ]);
          expect(
            executed,
            isNot('timeout'),
            reason: 'Expected Execute() of a SELECT to use the concurrent pool and not wait for the write lock',
          );
        });
      });
    }
  });

  test('BaseAppTriggerOnTerminate', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final TerminateEvent event = TerminateEvent()..app = app;

    // trigger OnTerminate multiple times to ensure that it doesn't deadlock
    // https://ganigeorgiev.com/pocketbase/pocketbase/pull/7305
    await app.onTerminate().trigger(event);
    await app.onTerminate().trigger(event);
    await app.onTerminate().trigger(event);
  });
}

/// A stdout that drops everything (the dev mode prints the queries).
class _SilentStdout implements Stdout {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;

  @override
  void write(Object? object) {}

  @override
  void writeln([Object? object = '']) {}
}
