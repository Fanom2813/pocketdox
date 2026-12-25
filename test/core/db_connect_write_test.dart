// Dart only: PocketBase has no counterpart. Go's dualDBBuilder routes a statement with a SELECT or WITH prefix to the
// concurrent pool; WriteDb does the same, except for a WITH ... INSERT/UPDATE/DELETE, which would block the isolate
// inside of SQLite (see WriteDb.isConcurrent).
import 'dart:async';
import 'dart:io';

import 'package:pocketdox/src/core/db_connect.dart';
import 'package:pocketdox/src/native/bindings.dart' show gateAcquire, gateRelease, gateSlot;
import 'package:pocketdox/src/tools/dbx/executor.dart' show DbExecutor;
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

void main() {
  late Directory dir;
  late WriteDb write;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('pd_write_db');
    final String path = '${dir.path}/data.db';
    write = WriteDb(DbConnection(path, busyTimeout: 1), DbConnection(path));
    await write.execute('CREATE TABLE t (id INTEGER PRIMARY KEY, v TEXT)', const <Object?>[]);
  });

  tearDown(() {
    write.close();
    dir.deleteSync(recursive: true);
  });

  /// Holds the write lock of [path] with another connection for a while, as another isolate or process does.
  void holdLock(String path) {
    final Database other = sqlite3.open(path)..execute('BEGIN IMMEDIATE');
    addTearDown(other.close);
    Timer(const Duration(milliseconds: 400), () => other.execute('COMMIT'));
  }

  for (final (String name, FutureOr<Object?> Function() op) in <(String, FutureOr<Object?> Function())>[
    ('a write', () => write.execute("INSERT INTO t (v) VALUES ('a')", const <Object?>[])),
    ('a transaction', () => write.transaction((DbExecutor tx) => tx.execute("INSERT INTO t (v) VALUES ('a')", const <Object?>[]))),
  ]) {
    test('$name that waits for another connection leaves the isolate free', () async {
      holdLock('${dir.path}/data.db');
      final Stopwatch watch = Stopwatch()..start();
      int ticks = 0;
      final Timer timer = Timer.periodic(const Duration(milliseconds: 10), (_) => ticks++);
      await op();
      timer.cancel();
      expect(watch.elapsedMilliseconds, greaterThan(350));
      expect(ticks, greaterThan(10)); // (a wait inside of SQLite gives none)
      expect(write.query('SELECT * FROM t', const <Object?>[]).length, 1);
    });
  }

  test('a script that has to wait goes on with the statement that was locked', () async {
    // the lock of a second database, so the first statement is always done before the wait
    final String path = '${dir.path}/second.db';
    sqlite3.open(path)
      ..execute('PRAGMA journal_mode=WAL; CREATE TABLE u (v TEXT)')
      ..close();
    await write.execute("ATTACH '$path' AS second", const <Object?>[]);
    for (final FutureOr<Object?> Function(String sql) run in <FutureOr<Object?> Function(String sql)>[
      (String sql) => write.execute(sql, const <Object?>[]),
      (String sql) => executeResult(write, sql, const <Object?>[]),
    ]) {
      await write.execute('DELETE FROM t; DELETE FROM second.u', const <Object?>[]);
      holdLock(path);
      await run('''
        -- a comment; INSERT INTO t (v) VALUES ('no');
        /* INSERT INTO t (v) VALUES ('é;') */ ; INSERT INTO t (v) VALUES ('é;');
        CREATE TABLE IF NOT EXISTS later (v TEXT);
        INSERT INTO second.u VALUES ('b');
        SELECT 1;
        INSERT INTO later VALUES ('c'); -- the end
      ''');
      Future<int> count(String table) => Future<int>.value(
        write.run((DbExecutor db) => db.query('SELECT * FROM $table', const <Object?>[]).length),
      );
      expect((await count('t'), await count('second.u')), (1, 1));
    }
  });

  test('isConcurrent', () {
    expect(write.isConcurrent('  \n select 1'), isTrue);
    expect(write.isConcurrent('SELECT * FROM t'), isTrue);
    expect(write.isConcurrent('WITH a AS (SELECT 1) SELECT * FROM a'), isTrue);
    expect(write.isConcurrent("WITH a AS (SELECT 1) INSERT INTO t (v) SELECT 'x' FROM a"), isFalse);
    expect(write.isConcurrent("INSERT INTO t (v) VALUES ('x')"), isFalse);
    expect(write.isConcurrent('VACUUM'), isFalse);
  });

  test('during an open transaction a WITH ... INSERT waits without blocking the isolate and then succeeds', () async {
    final Completer<void> inTx = Completer<void>();
    final Completer<void> finish = Completer<void>();
    final Future<void> tx = write.transaction((DbExecutor db) async {
      executeNow(db, "INSERT INTO t (v) VALUES ('a')", const <Object?>[]);
      inTx.complete();
      await finish.future;
    });
    await inTx.future;

    // a plain SELECT does not wait for the transaction
    expect(write.execute('SELECT * FROM t', const <Object?>[]), isA<int>());

    // the WITH ... INSERT waits for the write lock, and the isolate stays free (the timer fires)
    final Future<int> insert = Future<int>.value(
      write.execute("WITH a AS (SELECT 'b' AS v) INSERT INTO t (v) SELECT v FROM a", const <Object?>[]),
    );
    bool done = false;
    unawaited(insert.then((_) => done = true));
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(done, isFalse);

    finish.complete();
    await tx;
    expect(await insert, 1);
    expect(write.query('SELECT v FROM t ORDER BY id', const <Object?>[]).length, 2);
  });

  // Writes that come while another one has the write gate share one transaction.
  group('writes at the same time', () {
    /// Starts [n] inserts that all have to wait.
    Future<List<Object?>> together(int n, FutureOr<Object?> Function(int i) op) async {
      final Completer<void> finish = Completer<void>(), inTx = Completer<void>();
      final Future<void> tx = write.transaction((DbExecutor db) {
        inTx.complete();
        return finish.future;
      });
      await inTx.future;
      final Future<List<Object?>> all = Future.wait(<Future<Object?>>[
        for (int i = 0; i < n; i++)
          Future<Object?>.sync(() => op(i)).then((Object? v) => v, onError: (Object e) => e),
      ]);
      finish.complete();
      await tx;
      return all;
    }

    test('are all done, and other connections see them after their answer', () async {
      final List<Object?> r = await together(
        500,
        (int i) => write.execute('INSERT INTO t (id, v) VALUES (?, ?)', <Object?>[i + 1, 'v$i']),
      );
      expect(r, everyElement(1));
      final Database other = sqlite3.open('${dir.path}/data.db');
      addTearDown(other.close);
      expect(other.select('SELECT count(*) AS n, max(id) AS m FROM t').first.values, <Object?>[500, 500]);
    });

    test('fail alone', () async {
      await write.execute("INSERT INTO t (id, v) VALUES (5, 'old')", const <Object?>[]);
      final List<Object?> r = await together(
        10,
        (int i) => write.execute('INSERT INTO t (id, v) VALUES (?, ?)', <Object?>[i, 'v$i']),
      );
      expect(r[5], isA<Exception>());
      expect(r.where((Object? v) => v == 1).length, 9);
      expect(write.query('SELECT v FROM t WHERE id = 5', const <Object?>[]).rows.first.first, 'old');
      expect(write.query('SELECT * FROM t', const <Object?>[]).length, 10);
    });

    test('are done alone when one of them ends the transaction', () async {
      await write.execute(
        "CREATE TRIGGER no BEFORE INSERT ON t WHEN NEW.v = 'v5' BEGIN SELECT RAISE(ROLLBACK, 'no v5'); END",
        const <Object?>[],
      );
      final List<Object?> r = await together(
        10,
        (int i) => write.execute('INSERT INTO t (id, v) VALUES (?, ?)', <Object?>[i, 'v$i']),
      );
      expect('${r[5]}', contains('no v5'));
      expect(r.where((Object? v) => v == 1).length, 9);
      expect(write.query('SELECT * FROM t', const <Object?>[]).length, 9);
    });

    test('are each done once, next to transactions and scripts', () async {
      await write.execute("INSERT INTO t (id, v) VALUES (1, '')", const <Object?>[]);
      await together(30, (int i) {
        final String add = "UPDATE t SET v = v || '${String.fromCharCode(65 + i)}' WHERE id = 1";
        return switch (i % 3) {
          0 => write.execute(add, const <Object?>[]),
          1 => write.transaction((DbExecutor tx) => tx.execute(add, const <Object?>[])),
          _ => write.execute('$add; SELECT 1', const <Object?>[]),
        };
      });
      final String v = write.query('SELECT v FROM t WHERE id = 1', const <Object?>[]).rows.first.first! as String;
      expect((v.split('')..sort()).join(), String.fromCharCodes(<int>[for (int i = 0; i < 30; i++) 65 + i]));
    });
  });

  test('the write gate of the isolates', () async {
    final int a = gateSlot(0x1234567890abcdef), b = gateSlot(0x1234567890abcdee);
    if (a < 0 || b < 0) {
      // the other tests of this process have used all gates (their files then write without one)
      markTestSkipped('all gates are used');
      return;
    }
    expect(a, isNot(b), reason: 'two files have two gates');
    expect(gateSlot(0x1234567890abcdef), a);

    final int t = gateAcquire(a, 0);
    expect(t, isNot(0));
    expect(gateAcquire(a, 0), 0, reason: 'closed');
    expect(gateAcquire(b, 0), isNot(0), reason: 'the other file is free');
    gateRelease(a, t + 1000);
    expect(gateAcquire(a, 0), 0, reason: 'only its token opens it');

    // a holder that is gone (an isolate that ended in a transaction) is taken over after a second
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    final int t2 = gateAcquire(a, 0);
    expect(t2, isNot(0));
    gateRelease(a, t); // the old holder changes nothing
    expect(gateAcquire(a, 0), 0);
    gateRelease(a, t2);
    expect(gateAcquire(a, 0), isNot(0));
  });
}
