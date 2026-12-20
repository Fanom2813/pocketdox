// Not an upstream file: the Go search tests share the helpers testDB, testFieldResolver and
// testTableStruct that live in provider_test.go (package search). The Dart tests are split in
// several files, so the helpers are in one place.
import 'package:pocketdox/src/core/db_connect.dart';
import 'package:pocketdox/src/tools/dbx/dbx.dart';
import 'package:pocketdox/src/tools/errors.dart';
import 'package:pocketdox/src/tools/search/provider.dart';
import 'package:pocketdox/src/tools/search/simple_field_resolver.dart';

/// Replaces the positional `?` of [sql] with the quoted [params] (what the Go dbx log shows).
String interpolateSql(String sql, List<Object?> params) {
  int i = 0;
  return sql.replaceAllMapped(RegExp(r'\?'), (Match m) {
    if (i >= params.length) {
      return m[0]!;
    }
    final Object? v = params[i++];
    if (v == null) {
      return 'NULL';
    }
    if (v is String) {
      return "'${v.replaceAll("'", "''")}'";
    }
    // Go float64 values like 2 are logged as "2"
    if (v is double && v.isFinite && v == v.truncateToDouble() && v.abs() < 1e15) {
      return v.toInt().toString();
    }
    return v.toString();
  });
}

/// An executor that logs the executed queries (like `testDB.CalledQueries`).
class RecordingExecutor implements DbExecutor {
  RecordingExecutor(this.inner);

  final DbExecutor inner;
  List<String> calledQueries = <String>[];

  @override
  QueryRows query(String sql, List<Object?> params) {
    calledQueries.add(interpolateSql(sql, params));
    return inner.query(sql, params);
  }

  @override
  Future<int> execute(String sql, List<Object?> params) async {
    calledQueries.add(interpolateSql(sql, params));
    return inner.execute(sql, params);
  }
}

/// An executor that doesn't touch a database and returns no rows
/// (Go's `dbx.NewFromDB(nil, "")`).
class NullExecutor implements DbExecutor {
  List<String> calledQueries = <String>[];

  @override
  QueryRows query(String sql, List<Object?> params) {
    calledQueries.add(interpolateSql(sql, params));
    return QueryRows(<String>['c'], <List<Object?>>[]);
  }

  @override
  int execute(String sql, List<Object?> params) => 0;
}

class TestDb {
  TestDb(this.conn) : db = RecordingExecutor(conn);

  final DbConnection conn;
  final RecordingExecutor db;

  Builder get builder => Builder(db);

  void close() {}
}

/// createTestDB creates an in-memory database with the "test" table.
TestDb createTestDb() {
  final DbConnection conn = DbConnection(':memory:');
  final String a = 'a' * maxSortFieldLength;
  final String b = 'b' * (maxSortFieldLength + 1);
  conn.execute(
    'CREATE TABLE `test` (`id` int default 0, `test1` int default 0, `test2` text default \'\', '
    '`test3` text default \'\', `$a` text default \'\', `$b` text default \'\')',
    <Object?>[],
  );
  conn.execute("INSERT INTO `test` (`id`, `test1`, `test2`) VALUES (1, 1, 'test2.1')", <Object?>[]);
  conn.execute("INSERT INTO `test` (`id`, `test1`, `test2`) VALUES (2, 2, 'test2.2')", <Object?>[]);
  return TestDb(conn);
}

/// Hydrates the rows as the Go `testTableStruct`.
List<Object?> testTableStructs(QueryRows rows) => <Object?>[
  for (final List<Object?> r in rows.rows)
    () {
      final DbRow row = DbRow(rows, r);
      return <String, Object?>{'test1': row['test1'], 'test2': row['test2'], 'test3': row['test3']};
    }(),
];

class TestFieldResolver implements FieldResolver {
  int updateQueryCalls = 0;
  int resolveCalls = 0;

  @override
  void updateQuery(SelectQuery query) {
    updateQueryCalls++;
  }

  @override
  ResolverResult resolve(String field) {
    resolveCalls++;

    if (field == 'unknown') {
      throw const MessageException('test error');
    }

    return ResolverResult(identifier: field);
  }
}
