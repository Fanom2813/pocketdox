// Dart only: port of dbx expression.go.

import 'dart:typed_data';

import 'quote.dart';

/// The values to bind by param name.
typedef Params = Map<String, Object?>;

/// A DB expression that can be embedded in a SQL statement.
abstract class Expression {
  const Expression();

  /// Converts the expression into a SQL fragment.
  /// Its binding parameters are added to [params].
  String build(Params params);
}

/// Adds [value] with the next free `p` name and returns its placeholder.
String _bind(Params params, Object? value) {
  final String name = 'p${params.length}';
  params[name] = value;
  return '{:$name}';
}

/// Generates an expression with the specified SQL fragment and the optional
/// binding parameters (Go's `NewExp`).
Expression exp(String sql, [Params? params]) => Exp(sql, params);

/// Same as [exp], with the Go name.
Expression newExp(String sql, [Params? params]) => Exp(sql, params);

/// Generates the AND of `column = value` pairs, ordered by name.
///
/// Null values are `IS NULL`, lists are `IN (...)` and an [Expression] is
/// added in parenthesis.
Expression hashExp(Map<String, Object?> pairs) => HashExp(pairs);

/// Prefixes "NOT" to the specified expression.
Expression not(Expression e) => NotExp(e);

/// Concatenates the given expressions with "AND".
Expression and(List<Expression?> exps) => AndOrExp(exps, 'AND');

/// Concatenates the given expressions with "OR".
Expression or(List<Expression?> exps) => AndOrExp(exps, 'OR');

/// Generates an IN expression (Go's `In`, which is a reserved word in Dart).
/// Without values it is `0=1`.
Expression inExp(String col, List<Object?> values) =>
    InExp(col, values, not: false);

/// Generates a NOT IN expression. Without values it is empty.
Expression notIn(String col, List<Object?> values) =>
    InExp(col, values, not: true);

/// Generates a LIKE expression. The column should be like *all* of the values.
///
/// By default, each value is surrounded by "%" and its special characters are
/// escaped. Call [LikeExp.escape] and [LikeExp.match] to change that.
LikeExp like(String col, List<String> values) => LikeExp(col, values, 'LIKE');

/// Generates a NOT LIKE expression.
LikeExp notLike(String col, List<String> values) =>
    LikeExp(col, values, 'NOT LIKE');

/// Same as [like], but the column should be like one of the values.
LikeExp orLike(String col, List<String> values) =>
    LikeExp(col, values, 'LIKE', or: true);

/// Same as [notLike], but the expressions are concatenated with "OR".
LikeExp orNotLike(String col, List<String> values) =>
    LikeExp(col, values, 'NOT LIKE', or: true);

/// Prefixes "EXISTS" to the given expression.
Expression exists(Expression e) => ExistsExp(e, not: false);

/// Prefixes "NOT EXISTS" to the given expression.
Expression notExists(Expression e) => ExistsExp(e, not: true);

/// Generates a BETWEEN expression.
Expression between(String col, Object? from, Object? to) =>
    BetweenExp(col, from, to, not: false);

/// Generates a NOT BETWEEN expression.
Expression notBetween(String col, Object? from, Object? to) =>
    BetweenExp(col, from, to, not: true);

/// Surrounds the provided nonempty expression with parenthesis "()".
Expression enclose(Expression e) => EncloseExp(e);

/// A SQL fragment with a list of optional binding parameters.
final class Exp extends Expression {
  const Exp(this.sql, [this.params]);

  final String sql;
  final Params? params;

  @override
  String build(Params params) {
    final Params? own = this.params;
    if (own != null && own.isNotEmpty) params.addAll(own);
    return sql;
  }
}

final class HashExp extends Expression {
  const HashExp(this.pairs);

  final Map<String, Object?> pairs;

  @override
  String build(Params params) {
    if (pairs.isEmpty) return '';
    if (pairs.length == 1) {
      return _part(pairs.keys.first, pairs.values.first, params);
    }
    // ensure the hash exp generates the same SQL for different runs
    final List<String> names = pairs.keys.toList()..sort();
    final StringBuffer sql = StringBuffer();
    for (final String name in names) {
      final String part = _part(name, pairs[name], params);
      if (part.isEmpty) continue;
      if (sql.isNotEmpty) sql.write(' AND ');
      sql.write(part);
    }
    return sql.toString();
  }

  static String _part(String name, Object? value, Params params) {
    if (value == null) return '${quoteColumnName(name)} IS NULL';
    if (value is Expression) {
      final String sql = value.build(params);
      return sql.isEmpty ? '' : '($sql)';
    }
    if (value is List && value is! Uint8List) {
      return InExp(name, value, not: false).build(params);
    }
    return '${quoteColumnName(name)}=${_bind(params, value)}';
  }
}

final class NotExp extends Expression {
  const NotExp(this.e);

  final Expression e;

  @override
  String build(Params params) {
    final String sql = e.build(params);
    return sql.isEmpty ? '' : 'NOT ($sql)';
  }
}

final class AndOrExp extends Expression {
  const AndOrExp(this.exps, this.op);

  final List<Expression?> exps;
  final String op;

  @override
  String build(Params params) {
    if (exps.isEmpty) return '';
    final List<String> parts = <String>[];
    for (final Expression? e in exps) {
      final String sql = e?.build(params) ?? '';
      if (sql.isNotEmpty) parts.add(sql);
    }
    if (parts.length == 1) return parts[0];
    return '(${parts.join(') $op (')})';
  }
}

final class InExp extends Expression {
  const InExp(this.col, this.values, {required this.not});

  final String col;
  final List<Object?> values;
  final bool not;

  @override
  String build(Params params) {
    if (values.isEmpty) return not ? '' : '0=1';
    final StringBuffer sql = StringBuffer(quoteColumnName(col));
    final bool single = values.length == 1;
    sql.write(single ? (not ? '<>' : '=') : (not ? ' NOT IN (' : ' IN ('));
    for (int i = 0; i < values.length; i++) {
      if (i > 0) sql.write(', ');
      final Object? v = values[i];
      sql.write(
        v == null
            ? 'NULL'
            : v is Expression
            ? v.build(params)
            : _bind(params, v),
      );
    }
    if (!single) sql.write(')');
    return sql.toString();
  }
}

/// The default special character escaping for LIKE expressions: each character
/// is followed by its escaped form.
const List<String> defaultLikeEscape = <String>[
  r'\', r'\\', '%', r'\%', '_', r'\_', //
];

final class LikeExp extends Expression {
  LikeExp(this.col, this.values, this.operator, {this.or = false});

  final String col;
  final List<String> values;

  /// "LIKE" or "NOT LIKE"
  final String operator;
  final bool or;

  bool _left = true;
  bool _right = true;
  List<String> _escape = defaultLikeEscape;

  /// Sets the special characters, each followed by its escaped form.
  LikeExp escape(List<String> chars) {
    _escape = chars;
    return this;
  }

  /// Sets whether to match any text at the left and/or right of the values.
  LikeExp match(bool left, bool right) {
    _left = left;
    _right = right;
    return this;
  }

  @override
  String build(Params params) {
    if (values.isEmpty) return '';
    if (_escape.length.isOdd) {
      throw ArgumentError(
        'LikeExp.escape must be a list of even number of strings',
      );
    }
    final String name = quoteColumnName(col);
    final StringBuffer sql = StringBuffer();
    for (String value in values) {
      for (int i = 0; i < _escape.length; i += 2) {
        value = value.replaceAll(_escape[i], _escape[i + 1]);
      }
      if (sql.isNotEmpty) sql.write(or ? ' OR ' : ' AND ');
      sql.write('$name $operator ');
      sql.write(_bind(params, '${_left ? '%' : ''}$value${_right ? '%' : ''}'));
    }
    return sql.toString();
  }
}

final class ExistsExp extends Expression {
  const ExistsExp(this.e, {required this.not});

  final Expression e;
  final bool not;

  @override
  String build(Params params) {
    final String sql = e.build(params);
    if (sql.isEmpty) return not ? '' : '0=1';
    return '${not ? 'NOT ' : ''}EXISTS ($sql)';
  }
}

final class BetweenExp extends Expression {
  const BetweenExp(this.col, this.from, this.to, {required this.not});

  final String col;
  final Object? from;
  final Object? to;
  final bool not;

  @override
  String build(Params params) {
    final String a = _bind(params, from);
    final String b = _bind(params, to);
    return '${quoteColumnName(col)} ${not ? 'NOT ' : ''}BETWEEN $a AND $b';
  }
}

final class EncloseExp extends Expression {
  const EncloseExp(this.e);

  final Expression e;

  @override
  String build(Params params) {
    final String sql = e.build(params);
    return sql.isEmpty ? '' : '($sql)';
  }
}
