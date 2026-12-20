// Ported from: tools/search/simple_field_resolver.go

import '../cast.dart';
import '../dbx/expression.dart';
import '../dbx/select.dart';
import '../errors.dart';
import '../inflector/inflector.dart';
import '../list/list.dart';
import 'multi_match_subquery.dart';

enum NullFallbackPreference { auto, disabled, enforced }

const NullFallbackPreference nullFallbackAuto = NullFallbackPreference.auto;
const NullFallbackPreference nullFallbackDisabled =
    NullFallbackPreference.disabled;
const NullFallbackPreference nullFallbackEnforced =
    NullFallbackPreference.enforced;

/// A single [FieldResolver.resolve] successfully parsed result.
final class ResolverResult {
  ResolverResult({
    required this.identifier,
    this.nullFallback = NullFallbackPreference.auto,
    this.params = const <String, Object?>{},
    this.multiMatchSubQuery,
    this.afterBuild,
  });

  /// The plain SQL identifier/column that will be used in the final db
  /// expression as left or right operand.
  String identifier;

  /// How NULL or empty values should be resolved (default to "auto").
  ///
  /// Set to `disabled` to prevent any COALESCE or NULL fallbacks.
  /// Set to `enforced` to prefer COALESCE or NULL fallbacks when needed.
  NullFallbackPreference nullFallback;

  /// The db placeholder->value pairs that will be added to the query when
  /// building both resolved operands/sides in a single expression.
  ///
  /// The map can be shared, so replace it and do not change it.
  Params params;

  /// An optional sub query expression that will be added in addition to the
  /// combined result expression during build.
  MultiMatchSubquery? multiMatchSubQuery;

  /// An optional function that will be called after building and combining the
  /// result of both resolved operands/sides in a single expression.
  Expression Function(Expression expr)? afterBuild;
}

/// Manages the search fields.
abstract interface class FieldResolver {
  /// Updates the provided db query based on the resolved search fields
  /// (eg. adding joins aliases, etc.).
  ///
  /// Called internally by the search provider before executing the request.
  void updateQuery(SelectQuery query);

  /// Parses the provided field and returns a properly formatted db identifier
  /// (eg. NULL, quoted column, placeholder parameter, etc.).
  ///
  /// Throws an exception when the field can not be resolved.
  ResolverResult resolve(String field);
}

/// A generic search resolver that allows only its listed fields to be resolved
/// and take part in a search query.
///
/// Each allowed field could be a plain string (eg. "name") or a regexp pattern
/// (eg. `^\w+[\w\.]*$`).
class SimpleFieldResolver implements FieldResolver {
  SimpleFieldResolver(this.allowedFields);

  final List<String> allowedFields;

  @override
  void updateQuery(SelectQuery query) {
    // nothing to update...
  }

  /// Throws if [field] is not in the allowed fields.
  @override
  ResolverResult resolve(String field) {
    if (!existInSliceWithRegex(field, allowedFields)) {
      throw MessageException('failed to resolve field ${goQuote(field)}');
    }

    // single regular field
    if (!field.contains('.')) {
      return ResolverResult(identifier: '[[${columnify(field)}]]');
    }

    // treat as json path
    final List<String> parts = field.split('.');
    final StringBuffer sql = StringBuffer('JSON_EXTRACT([[')
      ..write(columnify(parts[0]))
      ..write("]], '\$");
    for (int i = 1; i < parts.length; i++) {
      final String part = columnify(parts[i]);
      sql.write(atoi(parts[i]) != null ? '[$part]' : '.$part');
    }
    sql.write("')");
    return ResolverResult(
      nullFallback: NullFallbackPreference.disabled,
      identifier: sql.toString(),
    );
  }
}
