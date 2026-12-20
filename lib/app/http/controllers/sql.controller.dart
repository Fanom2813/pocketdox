// Ported from: apis/sql.go
//
// Differences: a query that reads runs in its own isolate with its own connection, so a slow one does not
// hold up the other requests. The 3 minutes limit only ends the wait, SQLite can not be interrupted from here.
import 'dart:async';
import 'dart:isolate';

import 'package:pocketdox/app/http/controllers/collection.controller.dart' show queryFromBody;
import 'package:pocketdox/app/services/record_helpers.dart';
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/db_connect.dart';
import 'package:pocketdox/src/core/db_tx.dart';
import 'package:pocketdox/src/core/errors.dart';
import 'package:pocketdox/src/core/event_request.dart';
import 'package:pocketdox/src/tools/dbx/dbx.dart';

/// POST /api/sql
abstract final class SqlController {
  static Future<void> run(RequestEvent e) async {
    // extra precaution in case manually invoked from somewhere else
    if (!e.hasSuperuserAuth()) throw e.forbiddenError();

    final String query = await queryFromBody(e);
    final Map<String, Object?> result;
    try {
      result = await executeQuery(e.app, query, _runSQLMaxRows);
    } on Exception catch (err) {
      throw firstApiError(err, e.badRequestError('Failed to execute query. Raw error:\n$err'));
    }
    e.json(200, result);
  }
}

const int _runSQLMaxRows = 1000;
const Duration _runSQLMaxTimeout = Duration(minutes: 3);

const List<String> _knownWriteQueryPrefixes = <String>[
  'INSERT', 'CREATE', 'UPDATE', 'DELETE', //
  'DROP', 'DETACH', 'ALTER', 'REPLACE',
];

/// Runs [query]. The result has the keys execTime, affectedRows, columns and rows.
Future<Map<String, Object?>> executeQuery(App app, String query, int maxRows) async {
  query = query.trim();
  if (query == '') throw const AppError('empty query');

  final Stopwatch watch = Stopwatch()..start();
  int affectedRows = 0;
  _ReadResult read = (columns: const <(String, String)>[], rows: const <List<String?>>[]);

  // loosely check the query type
  final String ucQuery = query.toUpperCase();
  if (_knownWriteQueryPrefixes.any(ucQuery.startsWith)) {
    // auto wrap in transaction in case there are multiple inline queries
    await app.runInTransaction((App txApp) async {
      affectedRows = await txApp.nonconcurrentDB().newQuery(query).execute();
    });
  } else {
    // assume query returning rows
    final Query q = app.concurrentDB().newQuery(query);
    final (String sql, List<Object?> params) = q.build();
    final DbExecutor db = q.executor;
    read = db is DbConnection
        ? await _readLater(db.path, sql, params, maxRows).timeout(_runSQLMaxTimeout)
        : _toResult(db.query(sql, params), const <String>[], maxRows); // inside of a transaction
  }

  return <String, Object?>{
    'execTime': watch.elapsedMilliseconds,
    'affectedRows': affectedRows,
    'columns': <Map<String, Object?>>[
      for (final (String name, String type) in read.columns)
        <String, Object?>{'name': name, 'type': type, 'nullable': true},
    ],
    'rows': read.rows,
  };
}

typedef _ReadResult = ({List<(String, String)> columns, List<List<String?>> rows});

Future<_ReadResult> _readLater(String path, String sql, List<Object?> params, int maxRows) => Isolate.run(() {
  // (the isolate must not go on after the answer)
  final DbConnection db = DbConnection(path, queryTimeout: _runSQLMaxTimeout);
  try {
    final QueryRows rows = db.query(sql, params, limit: maxRows);
    return _toResult(rows, _columnTypes(db, db.statementsOf(sql).last), maxRows);
  } finally {
    db.close();
  }
});

/// The declared types of the columns. SQLite gives them for a view of the query.
List<String> _columnTypes(DbConnection db, String sql) {
  try {
    db.query('CREATE TEMP VIEW `__pb_sql` AS $sql', const <Object?>[]);
    return <String>[
      for (final List<Object?> r in db.query('PRAGMA temp.table_info(`__pb_sql`)', const <Object?>[]).rows)
        '${r[2]}'.toUpperCase(),
    ];
  } on Exception {
    return const <String>[]; // not a SELECT, or with params
  }
}

_ReadResult _toResult(QueryRows r, List<String> types, int maxRows) => (
  columns: <(String, String)>[
    for (final (int i, String name) in r.columns.indexed) (name, i < types.length ? types[i] : ''),
  ],
  rows: <List<String?>>[
    for (final List<Object?> row in r.rows.take(maxRows)) <String?>[for (final Object? v in row) _scanString(v)],
  ],
);

/// What Go's database/sql gives for a column that is scanned into a string.
String? _scanString(Object? v) => switch (v) {
  null => null,
  final String s => s,
  final double d => _formatG(d),
  final List<int> b => String.fromCharCodes(b),
  _ => '$v',
};

/// Go's strconv.FormatFloat(d, 'g', -1, 64).
String _formatG(double d) {
  if (d.isNaN) return 'NaN';
  if (d.isInfinite) return d > 0 ? '+Inf' : '-Inf';
  if (d == 0) return d.isNegative ? '-0' : '0';
  final String s = d.toStringAsExponential();
  final int e = s.indexOf('e');
  final int exponent = int.parse(s.substring(e + 1));
  // the shortest format uses the exponent from 7 digits on
  if (exponent < -4 || exponent >= 6) {
    final String digits = '${exponent.abs()}'.padLeft(2, '0');
    return '${s.substring(0, e)}e${exponent < 0 ? '-' : '+'}$digits';
  }
  final String plain = d.toString();
  return plain.endsWith('.0') ? plain.substring(0, plain.length - 2) : plain;
}
