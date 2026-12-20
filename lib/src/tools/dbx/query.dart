// Dart only: port of dbx query.go.
//
// Reads are synchronous. Only [Query.execute] can be a future, when the
// executor has to wait for the write lock.

import 'dart:async';
import 'dart:typed_data';

import '../cast.dart';
import '../errors.dart';
import '../types/datetime.dart';
import '../types/json_raw.dart';
import '../types/valuer.dart';
import 'executor.dart';
import 'expression.dart';
import 'quote.dart';

/// A SQL statement to be executed.
class Query {
  Query(this.executor, this.sql, [Params? params])
    : params = params ?? <String, Object?>{},
      _error = null;

  /// A statement that can not be built. Every method that runs it throws.
  Query.failed(this.executor, String error)
    : sql = '',
      params = <String, Object?>{},
      _error = MessageException(error);

  final DbExecutor executor;

  /// The SQL with the `{:name}` params and the `{{table}}` and `[[column]]`
  /// names.
  final String sql;

  /// The values of the named params.
  Params params;

  final MessageException? _error;

  /// The end of a context (if any). A query that still runs then is interrupted, a write that waits for its turn
  /// is not.
  DateTime? deadline;

  String? _rawSql;
  final List<String> _placeholders = <String>[];

  /// The SQL that is executed: quoted and with `?` placeholders.
  String get rawSql => _rawSql ??= processSQL(sql, _placeholders);

  /// Adds the values of the `{:name}` params.
  Query bind(Params values) {
    if (params.isEmpty) {
      params = values;
    } else {
      params.addAll(values);
    }
    return this;
  }

  /// The executed SQL and its positional params.
  (String, List<Object?>) build() {
    final MessageException? error = _error;
    if (error != null) throw error;
    final String raw = rawSql;
    final int n = _placeholders.length;
    if (n == 0) return (raw, const <Object?>[]);
    final List<Object?> values = List<Object?>.filled(n, null);
    for (int i = 0; i < n; i++) {
      final String name = _placeholders[i];
      final Object? v = params[name];
      if (v == null && !params.containsKey(name)) {
        throw MessageException('Named parameter not found: $name');
      }
      values[i] = toDbValue(v);
    }
    return (raw, values);
  }

  /// Executes the statement and returns the number of affected rows.
  FutureOr<int> execute() {
    final (String raw, List<Object?> values) = build();
    return withDeadline(deadline, () => executor.execute(raw, values));
  }

  /// Returns the column names and the raw rows. It makes no maps.
  QueryRows rows() {
    final (String raw, List<Object?> values) = build();
    return withDeadline(deadline, () => executor.query(raw, values));
  }

  /// Returns the rows as maps.
  List<DbRow> all() {
    final QueryRows r = rows();
    return <DbRow>[for (final List<Object?> row in r.rows) DbRow(r, row)];
  }

  /// Returns the first row as a map. Throws [NoRowsException] without rows.
  DbRow one() {
    final QueryRows r = rows();
    if (r.isEmpty) throw const NoRowsException();
    return r[0];
  }

  /// Returns the values of the first row.
  /// Throws [NoRowsException] without rows.
  List<Object?> row() {
    final QueryRows r = rows();
    if (r.isEmpty) throw const NoRowsException();
    return r.rows[0];
  }

  /// Returns the first column of all rows.
  List<T> column<T>() {
    final QueryRows r = rows();
    return <T>[for (final List<Object?> row in r.rows) row[0] as T];
  }

  /// The SQL with the values in it. It is only for logs, do not execute it.
  String logSql() {
    if (params.isEmpty) return sql;
    return sql.replaceAllMapped(_placeholder, (Match m) {
      if (!params.containsKey(m[1])) return m[0]!;
      final Object? raw = params[m[1]];
      final Object? v = raw is Valuer ? raw.value() : raw;
      if (v is String) return quote(v);
      if (v is Uint8List) {
        return '0x${v.map((int b) => b.toRadixString(16).padLeft(2, '0')).join()}';
      }
      return formatValue(v);
    });
  }

  static final RegExp _placeholder = RegExp(r'\{:(\w+)\}');
}

/// The value as SQLite stores it. Lists and maps become JSON text.
Object? toDbValue(Object? v) {
  if (v is String || v is int || v == null || v is double) return v;
  if (v is bool) return v ? 1 : 0;
  if (v is Uint8List) return v;
  if (v is Valuer) return toDbValue(v.value());
  if (v is DateTime) return formatDateTime(v);
  if (v is List || v is Map) return encodeJson(v);
  return v.toString();
}
