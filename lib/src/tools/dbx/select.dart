// Dart only: port of dbx select.go, query_builder.go and builder_sqlite.go.

import 'executor.dart';
import 'expression.dart';
import 'query.dart';
import 'quote.dart';

/// The specification of a JOIN clause.
final class JoinInfo {
  const JoinInfo(this.join, this.table, this.on);

  final String join;
  final String table;
  final Expression? on;
}

/// The specification of a UNION clause.
final class UnionInfo {
  const UnionInfo(this.query, {required this.all});

  final Query query;
  final bool all;
}

/// The current parts of a [SelectQuery]. Do not change its lists.
final class QueryInfo {
  QueryInfo._(SelectQuery q)
    : preFragment = q._preFragment,
      postFragment = q._postFragment,
      executor = q.executor,
      selects = q._selects,
      distinct = q._distinct,
      selectOption = q._selectOption,
      from = q._from,
      where = q._where,
      join = q._join,
      orderBy = q._orderBy,
      groupBy = q._groupBy,
      having = q._having,
      union = q._union,
      limit = q._limit,
      offset = q._offset,
      params = q._params;

  final String preFragment;
  final String postFragment;
  final DbExecutor executor;
  final List<String> selects;
  final bool distinct;
  final String selectOption;
  final List<String> from;
  final Expression? where;
  final List<JoinInfo> join;
  final List<String> orderBy;
  final List<String> groupBy;
  final Expression? having;
  final List<UnionInfo> union;
  final int limit;
  final int offset;
  final Params params;
}

/// A SELECT query. The methods change the query and return it.
///
/// Use [clone] to change a copy. The lists are never changed in place, so a
/// copy shares them.
class SelectQuery {
  SelectQuery(this.executor);

  DbExecutor executor;

  /// See [Query.deadline].
  DateTime? deadline;

  String _preFragment = '';
  String _postFragment = '';
  List<String> _selects = const <String>[];
  bool _distinct = false;
  String _selectOption = '';
  List<String> _from = const <String>[];
  Expression? _where;
  List<JoinInfo> _join = const <JoinInfo>[];
  List<String> _orderBy = const <String>[];
  List<String> _groupBy = const <String>[];
  Expression? _having;
  List<UnionInfo> _union = const <UnionInfo>[];
  int _limit = -1;
  int _offset = 0;
  Params _params = const <String, Object?>{};

  /// Returns a copy with the same parts.
  SelectQuery clone() => SelectQuery(executor)
    ..deadline = deadline
    .._preFragment = _preFragment
    .._postFragment = _postFragment
    .._selects = _selects
    .._distinct = _distinct
    .._selectOption = _selectOption
    .._from = _from
    .._where = _where
    .._join = _join
    .._orderBy = _orderBy
    .._groupBy = _groupBy
    .._having = _having
    .._union = _union
    .._limit = _limit
    .._offset = _offset
    .._params = _params;

  /// The current parts of the query.
  QueryInfo info() => QueryInfo._(this);

  /// Sets who runs the query.
  SelectQuery withExecutor(DbExecutor executor) {
    this.executor = executor;
    return this;
  }

  /// Sets the SQL before the select query (eg. a WITH clause).
  SelectQuery preFragment(String fragment) {
    _preFragment = fragment;
    return this;
  }

  /// Sets the SQL at the end of the main select query, before the unions.
  SelectQuery postFragment(String fragment) {
    _postFragment = fragment;
    return this;
  }

  /// Sets the columns to be selected. The names are quoted.
  SelectQuery select(List<String> cols) {
    _selects = cols;
    return this;
  }

  SelectQuery andSelect(List<String> cols) {
    _selects = <String>[..._selects, ...cols];
    return this;
  }

  SelectQuery distinct(bool v) {
    _distinct = v;
    return this;
  }

  /// Sets an option that goes after "SELECT".
  SelectQuery selectOption(String option) {
    _selectOption = option;
    return this;
  }

  /// Sets the tables to select from. The names are quoted.
  SelectQuery from(List<String> tables) {
    _from = tables;
    return this;
  }

  SelectQuery where(Expression? e) {
    _where = e;
    return this;
  }

  SelectQuery andWhere(Expression? e) {
    _where = and(<Expression?>[_where, e]);
    return this;
  }

  SelectQuery orWhere(Expression? e) {
    _where = or(<Expression?>[_where, e]);
    return this;
  }

  /// Adds a JOIN clause. The [type] is for example "INNER JOIN".
  SelectQuery join(String type, String table, [Expression? on]) {
    _join = <JoinInfo>[..._join, JoinInfo(type, table, on)];
    return this;
  }

  SelectQuery innerJoin(String table, [Expression? on]) =>
      join('INNER JOIN', table, on);

  SelectQuery leftJoin(String table, [Expression? on]) =>
      join('LEFT JOIN', table, on);

  SelectQuery rightJoin(String table, [Expression? on]) =>
      join('RIGHT JOIN', table, on);

  /// Sets the ORDER BY columns. A name can end with "ASC" or "DESC".
  SelectQuery orderBy(List<String> cols) {
    _orderBy = cols;
    return this;
  }

  SelectQuery andOrderBy(List<String> cols) {
    _orderBy = <String>[..._orderBy, ...cols];
    return this;
  }

  SelectQuery groupBy(List<String> cols) {
    _groupBy = cols;
    return this;
  }

  SelectQuery andGroupBy(List<String> cols) {
    _groupBy = <String>[..._groupBy, ...cols];
    return this;
  }

  SelectQuery having(Expression? e) {
    _having = e;
    return this;
  }

  SelectQuery andHaving(Expression? e) {
    _having = and(<Expression?>[_having, e]);
    return this;
  }

  SelectQuery orHaving(Expression? e) {
    _having = or(<Expression?>[_having, e]);
    return this;
  }

  SelectQuery union(Query q) {
    _union = <UnionInfo>[..._union, UnionInfo(q, all: false)];
    return this;
  }

  SelectQuery unionAll(Query q) {
    _union = <UnionInfo>[..._union, UnionInfo(q, all: true)];
    return this;
  }

  /// A negative limit means no limit.
  SelectQuery limit(int limit) {
    _limit = limit;
    return this;
  }

  SelectQuery offset(int offset) {
    _offset = offset;
    return this;
  }

  /// Replaces the values of the `{:name}` params.
  SelectQuery bind(Params params) {
    _params = params;
    return this;
  }

  /// Adds values for the `{:name}` params.
  SelectQuery andBind(Params params) {
    _params = <String, Object?>{..._params, ...params};
    return this;
  }

  /// Builds an executable [Query] (Go's `Build`).
  Query toQuery() {
    final Params params = <String, Object?>{..._params};
    final StringBuffer sql = StringBuffer();
    if (_preFragment.isNotEmpty) sql.write('$_preFragment ');

    sql.write(_distinct ? 'SELECT DISTINCT ' : 'SELECT ');
    if (_selectOption.isNotEmpty) sql.write('$_selectOption ');
    if (_selects.isEmpty) sql.write('*');
    for (int i = 0; i < _selects.length; i++) {
      if (i > 0) sql.write(', ');
      final (String name, String? alias) = splitAlias(_selects[i]);
      sql.write(quoteColumnName(name));
      if (alias != null) {
        sql
          ..write(' AS ')
          ..write(quoteSimpleColumnName(alias));
      }
    }

    for (int i = 0; i < _from.length; i++) {
      sql.write(i == 0 ? ' FROM ' : ', ');
      _writeTable(sql, _from[i]);
    }

    for (final JoinInfo join in _join) {
      sql
        ..write(' ')
        ..write(join.join)
        ..write(' ');
      _writeTable(sql, join.table);
      final String on = join.on?.build(params) ?? '';
      if (on.isNotEmpty) {
        sql
          ..write(' ON ')
          ..write(on);
      }
    }

    final String where = _where?.build(params) ?? '';
    if (where.isNotEmpty) {
      sql
        ..write(' WHERE ')
        ..write(where);
    }

    for (int i = 0; i < _groupBy.length; i++) {
      sql
        ..write(i == 0 ? ' GROUP BY ' : ', ')
        ..write(quoteColumnName(_groupBy[i]));
    }

    final String having = _having?.build(params) ?? '';
    if (having.isNotEmpty) {
      sql
        ..write(' HAVING ')
        ..write(having);
    }

    for (int i = 0; i < _orderBy.length; i++) {
      sql.write(i == 0 ? ' ORDER BY ' : ', ');
      final (String name, String? direction) = splitDirection(_orderBy[i]);
      sql.write(quoteColumnName(name));
      if (direction != null) sql.write(' $direction');
    }

    if (_limit >= 0) {
      sql.write(' LIMIT $_limit');
    } else if (_offset > 0) {
      // SQLite requires LIMIT when OFFSET is present
      sql.write(' LIMIT 9223372036854775807');
    }
    if (_offset > 0) sql.write(' OFFSET $_offset');

    if (_postFragment.isNotEmpty) sql.write(' $_postFragment');

    for (final UnionInfo u in _union) {
      params.addAll(u.query.params);
      sql
        ..write(u.all ? ' UNION ALL ' : ' UNION ')
        ..write(u.query.sql);
    }
    return Query(executor, sql.toString(), params)..deadline = deadline;
  }

  static void _writeTable(StringBuffer sql, String table) {
    final (String name, String? alias) = splitAlias(table);
    sql.write(quoteTableName(name));
    if (alias != null) {
      sql
        ..write(' ')
        ..write(quoteSimpleTableName(alias));
    }
  }

  /// The executed SQL and its positional params.
  (String, List<Object?>) build() => toQuery().build();

  /// Same as [Query.rows].
  QueryRows rows() => toQuery().rows();

  /// Same as [Query.all].
  List<DbRow> all() => toQuery().all();

  /// Same as [Query.one].
  DbRow one() => toQuery().one();

  /// Same as [Query.row].
  List<Object?> row() => toQuery().row();

  /// Same as [Query.column].
  List<T> column<T>() => toQuery().column<T>();
}
