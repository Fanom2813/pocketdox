// Dart only: the counterpart of the dbx Executor and Rows.

import 'dart:async';
import 'dart:collection';

import '../errors.dart';

/// Runs the SQL statements. The params are for the `?` placeholders, in order.
abstract interface class DbExecutor {
  QueryRows query(String sql, List<Object?> params);

  /// Returns the number of affected rows. It is a future only when the write
  /// has to wait.
  FutureOr<int> execute(String sql, List<Object?> params);
}

/// Thrown when a query has no rows (Go's `sql.ErrNoRows`).
class NoRowsException implements Exception {
  const NoRowsException();

  @override
  String toString() => 'sql: no rows in result set';
}

/// The raw result of a query: the column names and the values of each row.
final class QueryRows {
  QueryRows(this.columns, this.rows);

  final List<String> columns;
  final List<List<Object?>> rows;

  /// The position of each column by name.
  late final Map<String, int> indexes = <String, int>{
    for (int i = 0; i < columns.length; i++) columns[i]: i,
  };

  bool get isEmpty => rows.isEmpty;
  bool get isNotEmpty => rows.isNotEmpty;
  int get length => rows.length;

  /// The row at [i] as a map.
  DbRow operator [](int i) => DbRow(this, rows[i]);
}

/// A read only map over one row. It copies nothing.
final class DbRow extends UnmodifiableMapBase<String, Object?> {
  DbRow(this._rows, this.values);

  final QueryRows _rows;

  /// The values in the order of the columns.
  @override
  final List<Object?> values;

  @override
  Iterable<String> get keys => _rows.indexes.keys;

  @override
  int get length => _rows.indexes.length;

  @override
  bool containsKey(Object? key) => _rows.indexes.containsKey(key);

  @override
  Object? operator [](Object? key) {
    final int? i = _rows.indexes[key];
    return i == null ? null : values[i];
  }
}

/// How long the query that starts now can take, when that is less than the limit of its connection. (A query
/// blocks its isolate, so only one runs at a time.)
Duration? queryLimit;

/// Runs [op] with the time that is left until [deadline].
T withDeadline<T>(DateTime? deadline, T Function() op) {
  if (deadline == null) return op();
  final Duration left = deadline.difference(DateTime.now());
  if (left <= Duration.zero) throw const MessageException('context deadline exceeded');
  queryLimit = left;
  try {
    return op();
  } finally {
    queryLimit = null;
  }
}
