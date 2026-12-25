// Ported from: core/db_connect.go
// Ported from: core/db_retry.go
//
// Each isolate has its own connections, as Dox advises for SQLite: one for reads (WAL readers never
// wait for a writer) and one for writes. SQLite has one writer at a time, so a write may have to wait
// for another request of this isolate (the lock below) or for another isolate (SQLITE_BUSY). Both
// waits give the isolate back, where Go blocks a goroutine.
import 'dart:async';
import 'dart:collection';
import 'dart:ffi';

import 'package:sqlite3/sqlite3.dart';

import '../native/bindings.dart';
import '../tools/dbx/dbx.dart';
import '../tools/errors.dart';

/// An error of SQLite, with the text of the Go driver. Some API answers show it. The SQL itself is not a
/// part of it.
class DbError implements Exception {
  const DbError(this.cause);

  DbError.locked() : this(SqliteException(extendedResultCode: SqlError.SQLITE_BUSY, message: 'database is locked'));

  final SqliteException cause;

  @override
  String toString() {
    final int code = cause.extendedResultCode;
    // SQLite adds the code to its own description, eg. "SQL logic error (code 1)"
    final String kind = (cause.explanation ?? '').replaceFirst(RegExp(r' \(code \d+\)$'), '');
    return kind == '' || kind == cause.message ? '${cause.message} ($code)' : '$kind: ${cause.message} ($code)';
  }
}

/// One SQLite connection with its prepared statements.
class DbConnection implements DbExecutor {
  DbConnection(
    this.path, {
    int busyTimeout = 10000,
    this.onQuery,
    this.queryTimeout = Duration.zero,
    this.manualCheckpoint = false,
  })
    // (no mutex: only the isolate that opened it uses it, and sqlite3_interrupt of the watcher needs none)
    : _db = sqlite3.open(path, mutex: false) {
    _db.execute(
      'PRAGMA busy_timeout=$busyTimeout;'
      'PRAGMA journal_mode=WAL;'
      'PRAGMA journal_size_limit=200000000;'
      'PRAGMA synchronous=NORMAL;'
      'PRAGMA wal_autocheckpoint=${manualCheckpoint ? 0 : 1000};'
      'PRAGMA foreign_keys=ON;'
      'PRAGMA temp_store=MEMORY;'
      'PRAGMA cache_size=-32000;',
    );
    _db.config.setIntConfig(_sqliteDbconfigDefensive, 1);
    if (queryTimeout > Duration.zero) {
      _watch = watchNew(
        _db.handle.cast(),
        Native.addressOf<NativeFunction<Void Function(Pointer<Void>)>>(sqliteInterrupt),
      );
    }
  }

  static const int _sqliteDbconfigDefensive = 1010;
  static const int _maxStatements = 256;

  final String path;
  final Database _db;

  /// Dart only: SQLite does not checkpoint the WAL after a commit of this connection ([WriteDb] does it, off the
  /// write gate). The automatic one runs inside of the commit, so every writer waited for its copy and fsync.
  final bool manualCheckpoint;

  /// A [query] that takes longer fails with "interrupted". Zero: no limit.
  final Duration queryTimeout;
  Pointer<Void> _watch = nullptr;

  /// The statements in order of use, the oldest first.
  final LinkedHashMap<String, PreparedStatement> _statements = LinkedHashMap<String, PreparedStatement>();

  /// Called with each statement and its time, for the --dev flag.
  void Function(String sql, List<Object?> params, Duration time)? onQuery;

  PreparedStatement _prepare(String sql) {
    PreparedStatement? s = _statements.remove(sql);
    if (s == null) {
      s = _db.prepare(sql, persistent: true);
      if (_statements.length >= _maxStatements) {
        _statements.remove(_statements.keys.first)!.close();
      }
    }
    return _statements[sql] = s;
  }

  T _timed<T>(String sql, List<Object?> params, T Function() op) {
    final void Function(String, List<Object?>, Duration)? log = onQuery;
    if (log == null) return _checked(op);
    final Stopwatch w = Stopwatch()..start();
    try {
      return _checked(op);
    } finally {
      log(sql, params, w.elapsed);
    }
  }

  static T _checked<T>(T Function() op) {
    try {
      return op();
    } on SqliteException catch (e) {
      throw DbError(e);
    }
  }

  bool isReadOnly(String sql) => _checked(() => _prepare(sql).isReadOnly);

  @override
  QueryRows query(String sql, List<Object?> params, {int? limit}) {
    if (_watch == nullptr) return _query(sql, params, limit);
    final Duration? shorter = queryLimit;
    final Duration time = shorter != null && shorter < queryTimeout ? shorter : queryTimeout;
    watchSet(_watch, time.inMilliseconds < 1 ? 1 : time.inMilliseconds);
    try {
      return _query(sql, params, limit);
    } finally {
      watchSet(_watch, 0);
    }
  }

  /// Runs [sql]. With several statements the result is the one of the last, like in Go.
  QueryRows _query(String sql, List<Object?> params, int? limit) {
    if (params.isEmpty && sql.contains(';') && !_statements.containsKey(sql)) {
      final List<String> all = statementsOf(sql);
      if (all.length > 1) {
        for (int i = 0; i < all.length - 1; i++) {
          _queryOne(all[i], params, limit);
        }
        return _queryOne(all.last, params, limit);
      }
    }
    return _queryOne(sql, params, limit);
  }

  /// The statements of [sql], in order.
  List<String> statementsOf(String sql) => _checked(() {
    final List<String> out = <String>[];
    for (final PreparedStatement s in _db.prepareMultiple(sql)) {
      out.add(s.sql);
      s.close();
    }
    return out;
  });

  QueryRows _queryOne(String sql, List<Object?> params, int? limit) => _timed(sql, params, () {
    if (limit != null) {
      // reads the rows one by one and stops
      final IteratingCursor cursor = _prepare(sql).selectCursor(params);
      final List<List<Object?>> rows = <List<Object?>>[];
      while (rows.length < limit && cursor.moveNext()) {
        rows.add(cursor.current.values);
      }
      return QueryRows(cursor.columnNames, rows);
    }
    final ResultSet r = _prepare(sql).select(params);
    return QueryRows(r.columnNames, r.rows);
  });

  /// Runs a statement, or several when there are no [params].
  @override
  int execute(String sql, List<Object?> params) => _timed(sql, params, () {
    if (params.isEmpty && sql.contains(';')) {
      _db.execute(sql);
    } else {
      _prepare(sql).execute(params);
    }
    return _db.updatedRows;
  });

  /// Runs the statements of [script] that are not done yet.
  int _executeScript(_Script script) => _timed(script.sql, const <Object?>[], () {
    while (script.moveToNext()) {
      final PreparedStatement s = _db.prepare(script.rest);
      try {
        s.execute();
      } finally {
        s.close();
      }
      script.rest = script.rest.substring(s.sql.length);
    }
    return _db.updatedRows;
  });

  void close() {
    for (final PreparedStatement s in _statements.values) {
      s.close();
    }
    _statements.clear();
    if (_watch != nullptr) {
      watchFree(_watch);
      _watch = nullptr;
    }
    _db.close();
  }
}

/// Several statements without params. Each one that is done is committed, so when the next one finds the database
/// locked, the new try must go on with that one.
class _Script {
  _Script(this.sql) : rest = sql;

  final String sql;

  /// The statements that are not done yet.
  String rest;

  // (SQLite skips these too, but then its text of the statement does not say where that starts)
  static final RegExp _blank = RegExp(r'(?:[\s;]|--[^\n]*|/\*[\s\S]*?(?:\*/|$))+');

  bool moveToNext() {
    final Match? m = _blank.matchAsPrefix(rest);
    if (m != null) rest = rest.substring(m.end);
    return rest != '';
  }
}

/// True for "database is locked" and "table is locked".
bool isLockError(Object e) =>
    e is DbError && (e.cause.resultCode == SqlError.SQLITE_BUSY || e.cause.resultCode == SqlError.SQLITE_LOCKED);

/// The time before try [attempt] (from 1) of a write that another isolate or process holds up.
Duration lockRetryDelay(int attempt) =>
    Duration(milliseconds: const <int>[1, 1, 2, 3, 5, 8, 12, 20, 30, 50][attempt > 10 ? 9 : attempt - 1]);

/// The connection of one transaction. Code that still runs after the end (eg. after the timeout of a batch)
/// gets an error, because its statements would run outside of the transaction.
class _Tx implements DbExecutor {
  _Tx(this._conn);

  final DbConnection _conn;
  bool done = false;

  void _check() {
    if (done) throw const MessageException('sql: transaction has already been committed or rolled back');
  }

  @override
  int execute(String sql, List<Object?> params) {
    _check();
    return _conn.execute(sql, params);
  }

  @override
  QueryRows query(String sql, List<Object?> params) {
    _check();
    return _conn.query(sql, params);
  }
}

/// Runs a statement on the [db] that [WriteDb.run] gives, which never waits.
int executeNow(DbExecutor db, String sql, List<Object?> params) =>
    db is _Tx ? db.execute(sql, params) : (db as DbConnection).execute(sql, params);

/// Runs a statement and gives the number of affected rows and the id of the last new row.
FutureOr<(int, int)> executeResult(DbExecutor db, String sql, List<Object?> params) {
  final int Function(DbExecutor db) execute = db is WriteDb ? _write(sql, params) : (DbExecutor db) => executeNow(db, sql, params);
  (int, int) on(DbExecutor db) {
    final int rows = execute(db);
    return (rows, (db is _Tx ? db._conn : db as DbConnection)._db.lastInsertRowId);
  }

  if (db is! WriteDb) return on(db);
  return db.isConcurrent(sql) ? on(db._reader) : db._runWrite(sql, params, on);
}

/// What [WriteDb.run] needs to execute [sql]. It can be called again after a lock error.
int Function(DbExecutor db) _write(String sql, List<Object?> params) {
  if (params.isNotEmpty || !sql.contains(';')) return (DbExecutor db) => executeNow(db, sql, params);
  final _Script script = _Script(sql);
  return (DbExecutor db) => (db as DbConnection)._executeScript(script);
}

/// Gives the rows of a statement. One that also writes (eg. INSERT ... RETURNING) waits for its turn, where
/// [DbExecutor.query] fails when the database is locked.
FutureOr<QueryRows> queryWhenFree(DbExecutor db, String sql, List<Object?> params) =>
    db is! WriteDb || db.isConcurrent(sql) || db._reader.isReadOnly(sql)
    ? db.query(sql, params)
    : db.run((DbExecutor conn) => conn.query(sql, params));

/// A statement that waits for its group (see [WriteDb._runWrite]).
class _Grouped<T> {
  _Grouped(this._op);

  final T Function(DbExecutor db) _op;
  final Completer<T> done = Completer<T>();
  late T _result;
  Object? _error;
  StackTrace? _stack;

  /// Keeps the result or the error for [finish].
  void run(DbExecutor db, {bool rethrowLock = false}) {
    _error = null;
    try {
      _result = _op(db);
    } catch (e, st) {
      if (rethrowLock && isLockError(e)) rethrow;
      _error = e;
      _stack = st;
    }
  }

  void fail(Object e, StackTrace st) {
    _error = e;
    _stack = st;
  }

  void finish() => _error == null ? done.complete(_result) : done.completeError(_error!, _stack);
}

/// The write connection of this isolate.
class WriteDb implements DbExecutor {
  WriteDb(this._conn, this._reader, {this.lockTimeout = const Duration(seconds: 30)}) : _gate = gateOf(_conn.path);

  /// The gate (see pd_gate_acquire) of the file: the isolates write one at a time, without a sleep in between.
  final int _gate;

  /// The slot of the file (-1 without a gate: then only SQLite's lock and the retries keep the writers apart).
  static int gateOf(String path) {
    int h = 0xcbf29ce484222325; // FNV-1a, 64 bits
    for (final int c in path.codeUnits) {
      h = (h ^ c) * 0x100000001b3;
    }
    return gateSlot(h);
  }

  /// The token of the gate while this connection holds it.
  int _token = 0;

  /// Takes the gate: a short wait of the thread, then a wait of the event loop. A [background] write (the logs) never
  /// stops the thread, because requests are served by it: it waits only on the event loop.
  FutureOr<void> _enter({bool background = false}) {
    if (_gate < 0 || (_token = gateAcquire(_gate, background ? 0 : 1000)) != 0) return null;
    return _enterLater(background);
  }

  Future<void> _enterLater(bool background) async {
    final Stopwatch w = Stopwatch()..start();
    while ((_token = gateAcquire(_gate, background ? 0 : 1000)) == 0) {
      if (w.elapsed >= lockTimeout) throw DbError.locked();
      await Future<void>.delayed(Duration(milliseconds: background ? 2 : 1));
    }
  }

  void _leave() {
    if (_token != 0) gateRelease(_gate, _token);
    _token = 0;
    if (_conn.manualCheckpoint && ++_writes >= _checkpointEvery) {
      _writes = 0;
      _checkpoint();
    }
  }

  static const int _checkpointEvery = 256;
  int _writes = 0;
  bool _checkpointing = false;

  /// A passive checkpoint (it never blocks a writer) after some writes, on the event loop and not in the gate.
  void _checkpoint() {
    if (_checkpointing) return;
    _checkpointing = true;
    Timer.run(() {
      try {
        _reader.query('PRAGMA wal_checkpoint(PASSIVE)', const <Object?>[]);
      } on DbError {
        // another isolate checkpoints, or the file is closed: the next one does it
      } finally {
        _checkpointing = false;
      }
    });
  }

  final DbConnection _conn;
  final DbConnection _reader;

  /// How long a write waits before it fails with "database is locked".
  final Duration lockTimeout;

  bool _busy = false;
  final Queue<Completer<void>> _line = Queue<Completer<void>>();

  Future<void> _wait() {
    final Completer<void> c = Completer<void>();
    _line.add(c);
    final Timer t = Timer(lockTimeout, () {
      if (_line.remove(c)) {
        c.completeError(DbError.locked());
      }
    });
    return c.future.whenComplete(t.cancel);
  }

  void _release() {
    // The lock goes straight to the next in line, so nobody can jump the queue.
    if (_line.isEmpty) {
      _busy = false;
    } else {
      _line.removeFirst().complete();
    }
  }

  /// Runs [op] alone on the write connection. The result is synchronous when nobody is in the way.
  FutureOr<T> run<T>(T Function(DbExecutor db) op) {
    if (_busy) return _runLater(op, true);
    if (_gate < 0 || (_token = gateAcquire(_gate, 1000)) != 0) {
      try {
        return op(_conn);
      } catch (e) {
        if (!isLockError(e)) rethrow;
      } finally {
        _leave();
      }
    }
    _busy = true;
    return _runLater(op, false);
  }

  // ---- group commit
  //
  // A commit costs more than a small INSERT. When other isolates write, the single statements of this one wait
  // together (the thread goes on with other requests) and then share one transaction. SQLite takes back only the
  // statement that failed, so each of them still succeeds or fails alone, and nobody gets an answer before the commit.

  static final RegExp _groupable = RegExp(r'\s*(?:insert|update|delete)\s', caseSensitive: false);
  static const int _maxGroup = 128;
  final List<_Grouped<Object?>> _group = <_Grouped<Object?>>[];

  /// [run] for the statement [sql]. It may be a part of a group.
  FutureOr<T> _runWrite<T>(String sql, List<Object?> params, T Function(DbExecutor db) op) {
    if (_gate < 0 || (params.isEmpty && sql.contains(';')) || !sql.startsWith(_groupable)) return run(op);
    if (!_busy && _group.isEmpty && (_token = gateAcquire(_gate, 0)) != 0) {
      try {
        return op(_conn);
      } catch (e) {
        if (!isLockError(e)) rethrow;
      } finally {
        _leave();
      }
      return run(op); // (another process has the lock)
    }
    final _Grouped<T> g = _Grouped<T>(op);
    _group.add(g);
    // (after the requests that have arrived already, they may write too)
    if (_group.length == 1) Timer.run(_runGroups);
    return g.done.future;
  }

  Future<void> _runGroups() async {
    if (_busy) {
      try {
        await _wait();
      } on DbError catch (e, st) {
        // (the lock timeout)
        final List<_Grouped<Object?>> late = _takeGroup();
        if (_group.isNotEmpty) Timer.run(_runGroups);
        for (final _Grouped<Object?> g in late) {
          g
            ..fail(e, st)
            ..finish();
        }
        return;
      }
    } else {
      _busy = true;
    }
    List<_Grouped<Object?>> all = const <_Grouped<Object?>>[];
    try {
      await _enter();
      all = _takeGroup();
      try {
        await _commitGroup(all);
      } finally {
        _leave();
      }
    } catch (e, st) {
      if (all.isEmpty) all = _takeGroup();
      for (final _Grouped<Object?> g in all) {
        g.fail(e, st);
      }
    } finally {
      _release();
      if (_group.isNotEmpty) Timer.run(_runGroups);
    }
    for (final _Grouped<Object?> g in all) {
      g.finish();
    }
  }

  List<_Grouped<Object?>> _takeGroup() {
    final int n = _group.length > _maxGroup ? _maxGroup : _group.length;
    final List<_Grouped<Object?>> all = _group.sublist(0, n);
    _group.removeRange(0, n);
    return all;
  }

  Future<void> _commitGroup(List<_Grouped<Object?>> all) async {
    if (all.length > 1) {
      await _retry(() => _conn.execute('BEGIN IMMEDIATE', const <Object?>[]));
      bool open = true;
      for (final _Grouped<Object?> g in all) {
        g.run(_conn);
        // (a full disk or a trigger with RAISE(ROLLBACK) ends the whole transaction)
        if (_conn._db.autocommit) {
          open = false;
          break;
        }
      }
      if (open) {
        try {
          return await _retry(() => _conn.execute('COMMIT', const <Object?>[]));
        } catch (_) {
          _rollback();
        }
      }
    }
    // each one alone, so that only the ones with a problem fail
    for (final _Grouped<Object?> g in all) {
      try {
        await _retry(() => g.run(_conn, rethrowLock: true));
      } on DbError catch (e, st) {
        g.fail(e, st);
      }
    }
  }

  Future<T> _runLater<T>(T Function(DbExecutor db) op, bool inLine) async {
    if (inLine) await _wait();
    try {
      await _enter();
      try {
        return await _retry(() => op(_conn));
      } finally {
        _leave();
      }
    } finally {
      _release();
    }
  }

  Future<T> _retry<T>(T Function() op) async {
    final Stopwatch w = Stopwatch()..start();
    for (int attempt = 1; ; attempt++) {
      try {
        return op();
      } catch (e) {
        if (!isLockError(e) || w.elapsed >= lockTimeout) rethrow;
      }
      await Future<void>.delayed(lockRetryDelay(attempt));
    }
  }

  /// Runs [fn] in a transaction. The write lock is taken at the start, so a transaction never fails
  /// half way because of another writer.
  Future<T> transaction<T>(FutureOr<T> Function(DbExecutor tx) fn, {bool background = false}) async {
    if (_busy) {
      await _wait();
    } else {
      _busy = true;
    }
    bool entered = false;
    try {
      await _enter(background: background);
      entered = true;
      await _retry(() => _conn.execute('BEGIN IMMEDIATE', const <Object?>[]));
      final _Tx tx = _Tx(_conn);
      final T result;
      try {
        result = await fn(tx);
      } catch (_) {
        tx.done = true;
        _rollback();
        rethrow;
      }
      tx.done = true;
      try {
        await _retry(() => _conn.execute('COMMIT', const <Object?>[]));
      } catch (_) {
        _rollback();
        rethrow;
      }
      return result;
    } finally {
      if (entered) _leave();
      _release();
    }
  }

  void _rollback() {
    try {
      _conn.execute('ROLLBACK', const <Object?>[]);
    } on DbError {
      // SQLite already rolled back, for example when the disk is full.
    }
  }

  /// Whether [sql] goes to the concurrent (reader) connection.
  ///
  /// Go's dualDBBuilder.NewQuery sends every statement with a (case insensitive) SELECT or WITH prefix there.
  /// Dart: a WITH goes there only when it is read-only. A WITH ... INSERT/UPDATE/DELETE on the reader would wait
  /// inside of SQLite for the busy timeout and block the whole isolate (in Go only a goroutine waits), and when the
  /// open write transaction belongs to this isolate it could never finish. So it takes the write lock like any write.
  bool isConcurrent(String sql) {
    int i = 0;
    while (i < sql.length && _isSpace(sql.codeUnitAt(i))) {
      i++;
    }
    if (sql.startsWith(_select, i)) return true;
    return sql.startsWith(_with, i) && _reader.isReadOnly(sql);
  }

  static bool _isSpace(int c) => c == 0x20 || (c >= 0x09 && c <= 0x0D) || c == 0x85 || c == 0xA0 || c == 0x1680 ||
      (c >= 0x2000 && c <= 0x200A) || c == 0x2028 || c == 0x2029 || c == 0x202F || c == 0x205F || c == 0x3000;

  static final RegExp _select = RegExp('select', caseSensitive: false);
  static final RegExp _with = RegExp('with', caseSensitive: false);

  @override
  FutureOr<int> execute(String sql, List<Object?> params) =>
      isConcurrent(sql) ? executeNow(_reader, sql, params) : _runWrite(sql, params, _write(sql, params));

  /// A query that only reads uses the read connection, so it never sees an open transaction.
  /// Use [run] or [queryWhenFree] for a statement that writes and returns rows.
  @override
  QueryRows query(String sql, List<Object?> params) {
    // (the read-only check adds the PRAGMAs and such to the SELECT/WITH of Go)
    if (isConcurrent(sql) || _reader.isReadOnly(sql)) return _reader.query(sql, params);
    if (_busy) {
      throw DbError.locked();
    }
    return _conn.query(sql, params);
  }

  void close() => _conn.close();
}
