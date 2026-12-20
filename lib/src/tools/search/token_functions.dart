// Ported from: tools/search/token_functions.go

import '../dbx/expression.dart';
import '../errors.dart';
import '../fexpr/scanner.dart';
import 'filter.dart' show mergeParams;
import 'multi_match_subquery.dart';
import 'simple_field_resolver.dart';

typedef TokenFunction =
    ResolverResult Function(
      ResolverResult Function(Token arg) argTokenResolver,
      List<Token> args,
    );

/// The functions that can be used in a filter.
final Map<String, TokenFunction> tokenFunctions = <String, TokenFunction>{
  'geoDistance': _geoDistance,
  'strftime': _strftime,
};

/// geoDistance(lonA, latA, lonB, latB) calculates the Haversine distance between
/// 2 points in kilometres (https://www.movable-type.co.uk/scripts/latlong.html).
///
/// The accepted arguments at the moment could be either a plain number or a
/// column identifier (including NULL). If the column identifier cannot be
/// resolved and converted to a numeric value, it resolves to NULL.
///
/// Similar to the built-in SQLite functions, geoDistance doesn't apply a
/// "match-all" constraints in case there are multiple relation fields arguments.
ResolverResult _geoDistance(
  ResolverResult Function(Token arg) argTokenResolver,
  List<Token> args,
) {
  if (args.length != 4) {
    throw MessageException(
      '[geoDistance] expected 4 arguments, got ${args.length}',
    );
  }
  final List<ResolverResult> r = <ResolverResult>[];
  for (int i = 0; i < 4; i++) {
    final TokenType type = args[i].type;
    if (type != TokenType.identifier && type != TokenType.number) {
      throw MessageException(
        '[geoDistance] argument $i must be an identifier or number',
      );
    }
    r.add(
      _resolve(
        argTokenResolver,
        args[i],
        '[geoDistance] failed to resolve argument $i',
      ),
    );
  }
  final String lonA = r[0].identifier;
  final String latA = r[1].identifier;
  final String lonB = r[2].identifier;
  final String latB = r[3].identifier;
  return ResolverResult(
    nullFallback: NullFallbackPreference.disabled,
    // the clamping is to prevent floating point rounding errors for values like
    // "1.0002" that could occur for example when comparing identical points
    // (see the NULL note for arccosine in https://sqlite.org/lang_mathfunc.html#overview)
    identifier:
        '(6371 * acos(min(1, max(-1, '
        'cos(radians($latA)) * cos(radians($latB)) * '
        'cos(radians($lonB) - radians($lonA)) + '
        'sin(radians($latA)) * sin(radians($latB))'
        '))))',
    params: mergeParams(<Params>[
      for (final ResolverResult v in r) v.params,
    ]),
  );
}

/// strftime(format, [timeValue, modifier1, modifier2, ...]) returns a date string
/// formatted according to the specified format argument.
///
/// It is similar to the builtin SQLite strftime function
/// (https://sqlite.org/lang_datefunc.html) with the main difference that NULL
/// results will be normalized for consistency with the non-nullable PocketBase
/// "text" and "date" fields.
///
/// The format must be a string. The optional time value is a date string, number
/// or field. The optional modifiers are strings.
///
/// A multi-match constraint will be also applied in case the time-value is an
/// identifier as a result of a multi-value relation field.
ResolverResult _strftime(
  ResolverResult Function(Token arg) argTokenResolver,
  List<Token> args,
) {
  final int total = args.length;
  if (total < 1) {
    throw MessageException(
      '[strftime] expected at least 1 arguments, got $total',
    );
  }
  // limit the number of arguments to prevent abuse
  if (total > 10) {
    throw MessageException(
      '[strftime] too many arguments (max allowed 10, got $total)',
    );
  }

  // format arg
  if (args[0].type != TokenType.text) {
    throw const MessageException(
      '[strftime] expects the first argument to be a format string',
    );
  }
  final ResolverResult format = _resolve(
    argTokenResolver,
    args[0],
    '[strftime] failed to resolve format argument',
  );

  // no further arguments
  if (total == 1) {
    return format
      ..nullFallback = NullFallbackPreference.enforced
      ..identifier = 'strftime(${format.identifier})';
  }

  // time-value arg
  final TokenType timeType = args[1].type;
  if (timeType != TokenType.text &&
      timeType != TokenType.identifier &&
      timeType != TokenType.number) {
    throw const MessageException(
      '[strftime] expects the second argument to be of a valid time-value type',
    );
  }
  final ResolverResult timeValue = _resolve(
    argTokenResolver,
    args[1],
    '[strftime] failed to resolve time-value argument',
  );

  final List<String> identifiers = <String>[
    format.identifier,
    timeValue.identifier,
  ];
  final Params params = <String, Object?>{};

  // modifiers args
  final List<ResolverResult> modifiers = <ResolverResult>[];
  for (int i = 2; i < total; i++) {
    if (args[i].type != TokenType.text) {
      throw MessageException(
        '[strftime] invalid modifier argument ${i - 2} - can be only string',
      );
    }
    final ResolverResult m = _resolve(
      argTokenResolver,
      args[i],
      '[strftime] failed to resolve modifier argument ${i - 2}',
    );
    modifiers.add(m);
    identifiers.add(m.identifier);
  }

  _concatUniqueParams(params, format.params);
  _concatUniqueParams(params, timeValue.params);
  for (final ResolverResult m in modifiers) {
    _concatUniqueParams(params, m.params);
  }

  final ResolverResult result = ResolverResult(
    nullFallback: NullFallbackPreference.enforced,
    identifier: 'strftime(${identifiers.join(',')})',
    params: params,
  );

  final MultiMatchSubquery? multi = timeValue.multiMatchSubQuery;
  if (multi != null) {
    // replace the regular time-value identifier with the multi-match one
    identifiers[1] = multi.valueIdentifier;
    multi.valueIdentifier = 'strftime(${identifiers.join(',')})';
    _concatUniqueParams(multi.params, params);
    result.multiMatchSubQuery = multi;
  }
  return result;
}

ResolverResult _resolve(
  ResolverResult Function(Token arg) argTokenResolver,
  Token arg,
  String error,
) {
  try {
    return argTokenResolver(arg);
  } on Exception catch (e) {
    throw MessageException('$error: $e', e);
  }
}

void _concatUniqueParams(Params dest, Params params) {
  params.forEach((String k, Object? v) {
    if (dest.containsKey(k) && dest[k] != v) {
      throw MessageException('conflicting param key $k');
    }
    dest[k] = v;
  });
}
