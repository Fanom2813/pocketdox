// Ported from: tools/search/filter.go
//
// Differences:
// - The cache of the parsed filters drops the oldest entry when it is full.
// - The param names and the table aliases are not random. The same filter gives
//   the same SQL text, so SQLite can use its prepared statement again.

import '../cast.dart';
import '../dbx/expression.dart';
import '../errors.dart';
import '../fexpr/parser.dart' as fexpr;
import '../fexpr/scanner.dart';
import '../lru_cache.dart';
import '../types/json_raw.dart';
import 'identifier_macros.dart';
import 'provider.dart' show defaultFilterExprLimit, errFilterExprLimit;
import 'simple_field_resolver.dart';
import 'token_functions.dart';

/// The previously parsed filter data expressions.
final LruCache<String, List<fexpr.ExprGroup>> _parsedFilterData =
    LruCache<String, List<fexpr.ExprGroup>>(500);

final RegExp _replacement = RegExp(r'\{:([^{}]*)\}');

/// A filter expression string following the `fexpr` package grammar.
///
/// The filter string can also contain dbx placeholder parameters (eg.
/// "title = {:name}"), that will be safely replaced and properly quoted inplace
/// with the placeholder replacements values.
///
/// ```dart
/// const FilterData filter = FilterData("id = null || (total >= {:min})");
/// final Expression expr = filter.buildExpr(
///   SimpleFieldResolver(<String>['id', 'total']),
///   <Params>[<String, Object?>{'min': 100}],
/// );
/// ```
extension type const FilterData(String raw) {
  /// Parses the current filter data and returns a new db WHERE expression.
  ///
  /// The parsed expressions are limited up to [defaultFilterExprLimit].
  /// Use [buildExprWithLimit] if you want to set a custom limit.
  Expression buildExpr(
    FieldResolver fieldResolver, [
    List<Params> placeholderReplacements = const <Params>[],
  ]) => buildExprWithLimit(
    fieldResolver,
    defaultFilterExprLimit,
    placeholderReplacements,
  );

  /// Same as [buildExpr] with a custom limit.
  Expression buildExprWithLimit(
    FieldResolver fieldResolver,
    int maxExpressions, [
    List<Params> placeholderReplacements = const <Params>[],
  ]) {
    final String filter = placeholderReplacements.isEmpty
        ? raw
        : raw.replaceAllMapped(_replacement, (Match m) {
            for (final Params p in placeholderReplacements) {
              if (p.containsKey(m[1])) return _replacementText(m[1]!, p[m[1]]);
            }
            return m[0]!;
          });

    List<fexpr.ExprGroup>? data = _parsedFilterData.get(filter);
    if (data == null) {
      data = fexpr.parse(filter);
      _parsedFilterData.set(filter, data);
    }
    return _Builder(fieldResolver, maxExpressions).build(data);
  }

  /// Dart only: the parts of a filter that only compares a path with a constant that is not empty, eg.
  /// `author.organization.name != "test"`. Then [head] is `author` and [build] makes the same comparison for
  /// `organization.name`. Else null.
  ({String head, bool equal, Expression Function(FieldResolver) build})? pathComparison() {
    final List<fexpr.ExprGroup> data = _parsedFilterData.get(raw) ?? fexpr.parse(raw);
    if (data.length != 1) return null;
    final Object item = data.single.item;
    if (item is! fexpr.Expr || item.left.type != TokenType.identifier) return null;
    final bool? equal = switch (item.op) {
      SignOp.eq || SignOp.anyEq => true,
      SignOp.neq || SignOp.anyNeq => false,
      _ => null,
    };
    final Token right = item.right;
    final bool constant = switch (right.type) {
      TokenType.text => right.literal.isNotEmpty,
      TokenType.number => true,
      TokenType.identifier => right.literal == 'true' || right.literal == 'false',
      _ => false,
    };
    // (a modifier can give a value for a missing record, eg. the length 0)
    final RegExpMatch? path = _plainPath.firstMatch(item.left.literal);
    if (equal == null || !constant || path == null) return null;
    final fexpr.Expr rest = fexpr.Expr(Token(TokenType.identifier, path[2]!), item.op, right);
    return (
      head: path[1]!,
      equal: equal,
      build: (FieldResolver r) =>
          _Builder(r, 1).build(<fexpr.ExprGroup>[fexpr.ExprGroup(JoinOp.and, rest)]),
    );
  }
}

final RegExp _plainPath = RegExp(r'^(\w+)\.(\w+(?:\.\w+)*)$');

String _replacementText(String key, Object? v) {
  if (v == null) return 'null';
  if (v is bool || v is num) return toStringValue(v);
  String casted;
  try {
    casted = toStringValueE(v);
  } on CastException {
    // try to json serialize as fallback
    try {
      casted = encodeJson(v);
    } on Object catch (e) {
      // Dart throws an Error for a value that has no JSON
      throw MessageException(
        'failed to serialize param ${goQuote(key)}: $e',
        e,
      );
    }
  }
  return goQuote(casted);
}

class _Builder {
  _Builder(this.fieldResolver, this.maxExpressions);

  final FieldResolver fieldResolver;
  int maxExpressions;

  Expression build(List<fexpr.ExprGroup> data) {
    if (data.isEmpty) throw fexpr.errEmpty;
    final List<Expression> parts = <Expression>[];
    for (final fexpr.ExprGroup group in data) {
      final Object item = group.item;
      final Expression expr;
      if (item is fexpr.Expr) {
        if (maxExpressions <= 0) throw errFilterExprLimit;
        maxExpressions--;
        expr = _resolveTokenizedExpr(item);
      } else {
        expr = build(item as List<fexpr.ExprGroup>);
      }
      if (parts.isNotEmpty) {
        parts.add(Exp(group.join == JoinOp.or ? 'OR' : 'AND'));
      }
      parts.add(expr);
    }
    return _ConcatExpr(parts, ' ');
  }

  Expression _resolveTokenizedExpr(fexpr.Expr expr) => _buildResolversExpr(
    _resolveOperand(expr.left, 'left'),
    expr.op,
    _resolveOperand(expr.right, 'right'),
  );

  ResolverResult _resolveOperand(Token token, String side) {
    Object? error;
    try {
      final ResolverResult result = resolveToken(token);
      if (result.identifier.isNotEmpty) return result;
    } on Exception catch (e) {
      error = e;
    }
    throw MessageException(
      'invalid $side operand ${goQuote(token.literal)} - ${error ?? '<nil>'}',
      error,
    );
  }

  ResolverResult resolveToken(Token token) {
    switch (token.type) {
      case TokenType.identifier:
        // check for macros
        final Object? Function()? macro = identifierMacros[token.literal];
        if (macro != null) return _param(macro());

        // custom resolver
        Object? error;
        try {
          final ResolverResult result = fieldResolver.resolve(token.literal);
          if (result.identifier.isNotEmpty) return result;
        } on Exception catch (e) {
          error = e;
        }
        // if the field is missing, treat them as the NULL, TRUE and FALSE tokens
        switch (token.literal.toLowerCase()) {
          case 'null':
            return ResolverResult(identifier: 'NULL');
          case 'true':
            return ResolverResult(identifier: '1');
          case 'false':
            return ResolverResult(identifier: '0');
        }
        throw error ?? const MessageException('empty identifier');
      case TokenType.text:
        return _param(token.literal);
      case TokenType.number:
        return _param(toDouble(token.literal));
      case TokenType.function:
        final TokenFunction? fn = tokenFunctions[token.literal];
        if (fn == null) {
          throw MessageException('unknown function ${goQuote(token.literal)}');
        }
        return fn(
          resolveToken,
          token.meta as List<Token>? ?? const <Token>[],
        );
      default:
        throw MessageException(
          'unsupported token type ${goQuote(token.type.name)}',
        );
    }
  }
}

int _lastParam = 0;

/// Wraps a value in a param with a name that no other param has. The names are
/// not in the executed SQL, which has only `?`.
ResolverResult _param(Object? value) {
  final String name = 't${_lastParam++}';
  return ResolverResult(
    identifier: '{:$name}',
    params: <String, Object?>{name: value},
  );
}

Expression _buildResolversExpr(
  ResolverResult left,
  SignOp op,
  ResolverResult right,
) {
  Expression expr = switch (op) {
    SignOp.eq || SignOp.anyEq => _resolveEqualExpr(true, left, right),
    SignOp.neq || SignOp.anyNeq => _resolveEqualExpr(false, left, right),
    SignOp.like || SignOp.anyLike => _likeExpr('LIKE', left, right),
    SignOp.nlike || SignOp.anyNlike => _likeExpr('NOT LIKE', left, right),
    SignOp.lt || SignOp.anyLt => _compareExpr('<', left, right),
    SignOp.lte || SignOp.anyLte => _compareExpr('<=', left, right),
    SignOp.gt || SignOp.anyGt => _compareExpr('>', left, right),
    SignOp.gte || SignOp.anyGte => _compareExpr('>=', left, right),
  };

  // multi-match expressions
  if (!op.isAny &&
      (left.multiMatchSubQuery != null || right.multiMatchSubQuery != null)) {
    final Expression mm = left.multiMatchSubQuery == null
        ? _ManyVsOneExpr(right, op, left, inverse: true)
        : right.multiMatchSubQuery == null
        ? _ManyVsOneExpr(left, op, right, inverse: false)
        : _ManyVsManyExpr(left, op, right);
    expr = enclose(and(<Expression>[expr, mm]));
  }

  expr = left.afterBuild?.call(expr) ?? expr;
  return right.afterBuild?.call(expr) ?? expr;
}

Expression _compareExpr(String op, ResolverResult left, ResolverResult right) =>
    Exp(
      '${left.identifier} $op ${right.identifier}',
      _mergeTwo(left.params, right.params),
    );

Expression _likeExpr(String op, ResolverResult left, ResolverResult right) {
  // the right side is a column and therefor wrap it with "%" for contains like
  // behavior
  if (right.params.isEmpty) {
    return Exp(
      "${left.identifier} $op ('%' || ${right.identifier} || '%') ESCAPE '\\'",
      left.params,
    );
  }
  return Exp(
    "${left.identifier} $op ${right.identifier} ESCAPE '\\'",
    _mergeTwo(left.params, _wrapLikeParams(right.params)),
  );
}

/// Resolves = and != expressions in an attempt to minimize the COALESCE usage
/// and to gracefully handle null vs empty string normalizations.
///
/// The expression `a = "" OR a is null` tends to perform better than
/// `COALESCE(a, "") = ""` since the direct match can be accomplished with a seek
/// while the COALESCE will induce a table scan.
Expression _resolveEqualExpr(
  bool equal,
  ResolverResult left,
  ResolverResult right,
) {
  // always use `IS NOT` instead of `!=` because direct non-equal comparisons to
  // nullable column values that are actually NULL yields to NULL instead of TRUE
  final String equalOp = equal ? '=' : 'IS NOT';
  final String nullEqualOp = equal ? 'IS' : equalOp;
  final String concatOp = equal ? 'OR' : 'AND';
  final String nullExpr = equal ? 'IS NULL' : 'IS NOT NULL';
  final String l = left.identifier;
  final String r = right.identifier;
  final Params params = _mergeTwo(left.params, right.params);

  // no coalesce fallback (eg. compare to a json field)
  if (left.nullFallback == NullFallbackPreference.disabled ||
      right.nullFallback == NullFallbackPreference.disabled) {
    return Exp('$l $nullEqualOp $r', params);
  }

  final bool isLeftEmpty = _isEmptyOperand(left);
  final bool isRightEmpty = _isEmptyOperand(right);

  // both operands are empty
  if (isLeftEmpty && isRightEmpty) return Exp("'' $equalOp ''", params);

  // direct compare since at least one of the operands is known to be non-empty
  // eg. a = 'example'
  if (_isKnownNonEmpty(left) || _isKnownNonEmpty(right)) {
    return Exp(
      "${isLeftEmpty ? "''" : l} $equalOp ${isRightEmpty ? "''" : r}",
      params,
    );
  }

  // "" = b OR b IS NULL
  if (isLeftEmpty) {
    return Exp("('' $equalOp $r $concatOp $r $nullExpr)", params);
  }
  // a = "" OR a IS NULL
  if (isRightEmpty) {
    return Exp("($l $equalOp '' $concatOp $l $nullExpr)", params);
  }
  // fallback to a COALESCE comparison
  return Exp("COALESCE($l, '') $equalOp COALESCE($r, '')", params);
}

bool _isEmptyOperand(ResolverResult result) =>
    _isEmptyIdentifier(result) ||
    result.nullFallback == NullFallbackPreference.auto &&
        result.params.length == 1 &&
        _hasEmptyParamValue(result);

bool _hasEmptyParamValue(ResolverResult result) {
  if (result.params.isEmpty) return false;
  return result.params.values.any((Object? v) => v == null || v == '');
}

bool _isKnownNonEmpty(ResolverResult result) {
  if (result.nullFallback == NullFallbackPreference.enforced) return false;
  switch (result.identifier) {
    case '1' || '0':
      return true;
    case final String s
        when s.length < 6 &&
            (s.toLowerCase() == 'true' || s.toLowerCase() == 'false'):
      return true;
  }
  return result.params.isNotEmpty &&
      !_hasEmptyParamValue(result) &&
      !_isEmptyIdentifier(result);
}

bool _isEmptyIdentifier(ResolverResult result) => switch (result.identifier) {
  '' || "''" || '""' || '``' => true,
  final String s => s.length == 4 && s.toLowerCase() == 'null',
};

/// Same as [mergeParams] for 2 maps. It copies nothing when one is empty.
Params _mergeTwo(Params a, Params b) => a.isEmpty
    ? b
    : b.isEmpty
    ? a
    : <String, Object?>{...a, ...b};

/// Returns new params where each provided params item is merged in the order they
/// are specified.
Params mergeParams(List<Params> params) => <String, Object?>{
  for (final Params p in params) ...p,
};

/// Wraps each provided param value string with `%` if the param doesn't contain
/// an explicit wildcard (`%`) character already.
Params _wrapLikeParams(Params params) => params.map((String k, Object? v) {
  String s = toStringValue(v);
  if (!_containsUnescapedPercent(s)) {
    // note: this is done to minimize the breaking changes and to preserve the
    // original autoescape behavior
    s = '%${_escapeUnescaped(s)}%';
  }
  return MapEntry<String, Object?>(k, s);
});

bool _isLikeSpecial(int c) => c == 0x5C || c == 0x25 || c == 0x5F;

/// Escapes the `\`, `%` and `_` characters that are not escaped yet.
String _escapeUnescaped(String s) {
  int special = 0;
  while (special < s.length && !_isLikeSpecial(s.codeUnitAt(special))) {
    special++;
  }
  if (special == s.length) return s;

  final List<int> reversed = <int>[];
  bool match = false;
  for (int i = s.length - 1; i >= 0; i--) {
    final int c = s.codeUnitAt(i);
    if (match) {
      // check if already escaped
      if (c != 0x5C) reversed.add(0x5C);
      match = false;
    } else {
      match = _isLikeSpecial(c);
    }
    reversed.add(c);
    // in case the matching char is at the beginning
    if (i == 0 && match) reversed.add(0x5C);
  }
  return String.fromCharCodes(reversed.reversed);
}

bool _containsUnescapedPercent(String s) {
  if (!s.contains('%')) return false;
  int prev = 0;
  for (int i = 0; i < s.length; i++) {
    final int c = s.codeUnitAt(i);
    if (c == 0x25 && prev != 0x5C) return true;
    // reset the escape sequence after a double backslash
    prev = c == 0x5C && prev == 0x5C ? 0 : c;
  }
  return false;
}

// -------------------------------------------------------------------

/// Concatenates multiple other expressions with a specified separator.
final class _ConcatExpr extends Expression {
  const _ConcatExpr(this.parts, this.separator);

  final List<Expression> parts;
  final String separator;

  static final RegExp _concatenated = RegExp(
    ' (?:and|or) ',
    caseSensitive: false,
  );

  @override
  String build(Params params) {
    final List<String> sql = <String>[];
    for (final Expression p in parts) {
      final String s = p.build(params);
      if (s.isNotEmpty) sql.add(s);
    }
    if (parts.isEmpty) return '';
    // skip extra parenthesis for single concat expression
    if (sql.length == 1 && !_concatenated.hasMatch(sql[0])) return sql[0];
    return '(${sql.join(separator)})';
  }
}

/// Constructs a multi-match many<->many db where expression.
///
/// Expects the subqueries to return a single "multiMatchValue" column.
final class _ManyVsManyExpr extends Expression {
  const _ManyVsManyExpr(this.left, this.op, this.right);

  final ResolverResult left;
  final SignOp op;
  final ResolverResult right;

  @override
  String build(Params params) {
    final int n = params.length;
    final String lAlias = '__ml$n';
    final String rAlias = '__mr$n';
    final Expression where = _buildResolversExpr(
      ResolverResult(
        nullFallback: left.nullFallback,
        identifier: '[[$lAlias.multiMatchValue]]',
      ),
      op,
      ResolverResult(
        nullFallback: right.nullFallback,
        identifier: '[[$rAlias.multiMatchValue]]',
        // note: the AfterBuild needs to be handled only once and it doesn't
        // matter whether it is applied on the left or right subquery operand
        afterBuild: not, // inverse for the not-exist expression
      ),
    );
    return 'NOT EXISTS (SELECT 1 FROM (${left.multiMatchSubQuery!.build(params)}) {{$lAlias}} '
        'LEFT JOIN (${right.multiMatchSubQuery!.build(params)}) {{$rAlias}} '
        'WHERE ${where.build(params)})';
  }
}

/// Constructs a multi-match many<->one db where expression.
///
/// Expects the subquery to return a single "multiMatchValue" column.
///
/// You can set inverse=true to reverse the condition sides (aka. one<->many).
final class _ManyVsOneExpr extends Expression {
  const _ManyVsOneExpr(this.many, this.op, this.one, {required this.inverse});

  final ResolverResult many;
  final SignOp op;
  final ResolverResult one;
  final bool inverse;

  @override
  String build(Params params) {
    final String alias = '__sm${params.length}';
    final ResolverResult r1 = ResolverResult(
      nullFallback: many.nullFallback,
      identifier: '[[$alias.multiMatchValue]]',
      afterBuild: not, // inverse for the not-exist expression
    );
    final ResolverResult r2 = ResolverResult(
      identifier: one.identifier,
      params: one.params,
    );
    final Expression where = inverse
        ? _buildResolversExpr(r2, op, r1)
        : _buildResolversExpr(r1, op, r2);
    return 'NOT EXISTS (SELECT 1 FROM (${many.multiMatchSubQuery!.build(params)}) {{$alias}} '
        'WHERE ${where.build(params)})';
  }
}
