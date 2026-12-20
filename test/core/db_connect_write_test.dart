// Dart only: PocketBase has no counterpart. Go's dualDBBuilder routes a statement with a SELECT or WITH prefix to the
// concurrent pool; WriteDb does the same, except for a WITH ... INSERT/UPDATE/DELETE, which would block the isolate
// inside of SQLite (see WriteDb.isConcurrent).
import 'dart:async';
import 'dart:io';

import 'package:pocketdox/src/core/db_connect.dart';
import 'package:pocketdox/src/tools/dbx/executor.dart' show DbExecutor;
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
}
