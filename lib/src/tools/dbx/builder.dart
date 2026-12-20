// Dart only: port of dbx builder.go and builder_sqlite.go.

import 'executor.dart';
import 'expression.dart';
import 'query.dart';
import 'quote.dart' as q;
import 'select.dart';

/// Builds the SQL statements for SQLite.
class Builder {
  Builder(this.executor);

  final DbExecutor executor;

  /// Returns a new SELECT query. A column can have an alias: "my_name AS name".
  SelectQuery select([List<String> cols = const <String>[]]) =>
      SelectQuery(executor).select(cols);

  /// Returns a new SELECT * query from the [tables].
  SelectQuery from(List<String> tables) => SelectQuery(executor).from(tables);

  /// Returns a query with the given SQL statement.
  /// `{{name}}` and `[[name]]` are quoted, `{:name}` are params.
  Query newQuery(String sql) => Query(executor, sql);

  String quote(String s) => q.quote(s);
  String quoteSimpleTableName(String s) => q.quoteSimpleTableName(s);
  String quoteSimpleColumnName(String s) => q.quoteSimpleColumnName(s);
  String quoteTableName(String s) => q.quoteTableName(s);
  String quoteColumnName(String s) => q.quoteColumnName(s);

  static String _value(Params params, Object? value) {
    if (value is Expression) return value.build(params);
    final String name = 'p${params.length}';
    params[name] = value;
    return '{:$name}';
  }

  /// Returns an INSERT query. A value can be an [Expression].
  Query insert(String table, Map<String, Object?> cols) {
    final StringBuffer sql = StringBuffer(
      'INSERT INTO ${q.quoteTableName(table)}',
    );
    if (cols.isEmpty) return newQuery((sql..write(' DEFAULT VALUES')).toString());
    final List<String> names = cols.keys.toList()..sort();
    final Params params = <String, Object?>{};
    for (int i = 0; i < names.length; i++) {
      sql
        ..write(i == 0 ? ' (' : ', ')
        ..write(q.quoteColumnName(names[i]));
    }
    for (int i = 0; i < names.length; i++) {
      sql
        ..write(i == 0 ? ') VALUES (' : ', ')
        ..write(_value(params, cols[names[i]]));
    }
    sql.write(')');
    return Query(executor, sql.toString(), params);
  }

  /// Not supported for SQLite, as in Go: the query throws when it runs.
  Query upsert(
    String table,
    Map<String, Object?> cols, [
    List<String> constraints = const <String>[],
  ]) => Query.failed(executor, 'Upsert is not supported');

  /// Returns an UPDATE query. A value can be an [Expression].
  Query update(String table, Map<String, Object?> cols, [Expression? where]) {
    final List<String> names = cols.keys.toList()..sort();
    final Params params = <String, Object?>{};
    final StringBuffer sql = StringBuffer(
      'UPDATE ${q.quoteTableName(table)} SET ',
    );
    for (int i = 0; i < names.length; i++) {
      if (i > 0) sql.write(', ');
      sql
        ..write(q.quoteColumnName(names[i]))
        ..write('=')
        ..write(_value(params, cols[names[i]]));
    }
    return _where(sql, where, params);
  }

  /// Returns a DELETE query.
  Query delete(String table, [Expression? where]) => _where(
    StringBuffer('DELETE FROM ${q.quoteTableName(table)}'),
    where,
    <String, Object?>{},
  );

  Query _where(StringBuffer sql, Expression? where, Params params) {
    final String w = where?.build(params) ?? '';
    if (w.isNotEmpty) {
      sql
        ..write(' WHERE ')
        ..write(w);
    }
    return Query(executor, sql.toString(), params);
  }

  /// Returns a CREATE TABLE query. The columns are the names with their types.
  Query createTable(
    String table,
    Map<String, String> cols, [
    List<String> options = const <String>[],
  ]) {
    final List<String> names = cols.keys.toList()..sort();
    final String columns = names
        .map((String n) => '${q.quoteColumnName(n)} ${cols[n]}')
        .join(', ');
    return newQuery(
      <String>[
        'CREATE TABLE ${q.quoteTableName(table)} ($columns)',
        ...options,
      ].join(' '),
    );
  }

  Query renameTable(String oldName, String newName) => newQuery(
    'ALTER TABLE ${q.quoteTableName(oldName)} RENAME TO ${q.quoteTableName(newName)}',
  );

  Query dropTable(String table) =>
      newQuery('DROP TABLE ${q.quoteTableName(table)}');

  Query truncateTable(String table) =>
      newQuery('DELETE FROM ${q.quoteTableName(table)}');

  Query addColumn(String table, String col, String type) => newQuery(
    'ALTER TABLE ${q.quoteTableName(table)} ADD ${q.quoteColumnName(col)} $type',
  );

  Query dropColumn(String table, String col) => newQuery(
    'ALTER TABLE ${q.quoteTableName(table)} DROP COLUMN ${q.quoteColumnName(col)}',
  );

  Query renameColumn(String table, String oldName, String newName) => newQuery(
    'ALTER TABLE ${q.quoteTableName(table)} RENAME COLUMN '
    '${q.quoteColumnName(oldName)} TO ${q.quoteColumnName(newName)}',
  );

  Query alterColumn(String table, String col, String type) =>
      Query.failed(executor, 'SQLite does not support altering column');

  Query addPrimaryKey(String table, String name, List<String> cols) =>
      Query.failed(executor, 'SQLite does not support adding primary key');

  Query dropPrimaryKey(String table, String name) =>
      Query.failed(executor, 'SQLite does not support dropping primary key');

  Query addForeignKey(
    String table,
    String name,
    List<String> cols,
    List<String> refCols,
    String refTable, [
    List<String> options = const <String>[],
  ]) => Query.failed(executor, 'SQLite does not support adding foreign keys');

  Query dropForeignKey(String table, String name) =>
      Query.failed(executor, 'SQLite does not support dropping foreign keys');

  Query createIndex(String table, String name, List<String> cols) =>
      _index('INDEX', table, name, cols);

  Query createUniqueIndex(String table, String name, List<String> cols) =>
      _index('UNIQUE INDEX', table, name, cols);

  Query _index(String type, String table, String name, List<String> cols) =>
      newQuery(
        'CREATE $type ${q.quoteColumnName(name)} ON ${q.quoteTableName(table)} '
        '(${cols.map(q.quoteColumnName).join(', ')})',
      );

  Query dropIndex(String table, String name) =>
      newQuery('DROP INDEX ${q.quoteColumnName(name)}');
}
