// Ported from: core/record_field_resolver.go
// Ported from: core/record_field_resolver_replace_expr.go
//
// Difference: Go makes random aliases and parameter names. Here they are
// counted, so the same filter gives the same SQL and its prepared statement is
// used again.
import '../tools/cast.dart';
import '../tools/dbx/dbx.dart';
import '../tools/search/search.dart';
import '../tools/types/types.dart';
import 'base.dart';
import 'collection_model.dart';
import 'errors.dart';
import 'event_request.dart';
import 'field_number.dart';
import 'record_field_resolver_runner.dart';
import 'record_model.dart';
import 'record_query.dart';

/// filter modifiers
const String eachModifier = 'each';
const String issetModifier = 'isset';
const String lengthModifier = 'length';
const String lowerModifier = 'lower';
const String changedModifier = 'changed';

const Set<String> _modifiers = <String>{
  eachModifier,
  issetModifier,
  lengthModifier,
  lowerModifier,
  changedModifier,
};

const List<String> _defaultAllowedFields = <String>[
  r'^\w+[\w\.\:]*$',
  r'^\@request\.context$',
  r'^\@request\.method$',
  r'^\@request\.auth\.[\w\.\:]*\w+$',
  r'^\@request\.body\.[\w\.\:]*\w+$',
  r'^\@request\.query\.[\w\.\:]*\w+$',
  r'^\@request\.headers\.[\w\.\:]*\w+$',
  r'^\@collection\.\w+(\:\w+)?\.[\w\.\:]*\w+$',
];

int _lastParam = 0;

/// A parameter name that no other part of a query uses.
String uniqueParam(String prefix) => '$prefix${_lastParam = (_lastParam + 1) & 0x3FFFFFFF}';

/// RecordFieldResolver defines a custom search resolver struct for
/// managing Record model search fields.
///
/// Usually used together with `search.Provider`.
/// Example:
///
///	final resolver = RecordFieldResolver(app, myCollection, requestInfo, true)
///	final provider = search.Provider(resolver)
class RecordFieldResolver implements FieldResolver {
  /// NewRecordFieldResolver creates and initializes a new RecordFieldResolver.
  RecordFieldResolver(this.app, this.baseCollection, this.requestInfo, this.allowHiddenFields)
    : allowedFields = _defaultAllowedFields,
      baseCollectionAlias = '',
      joinAliasSuffix = '';

  RecordFieldResolver._forListRule(RecordFieldResolver r, this.baseCollection, this.baseCollectionAlias, int number)
    : app = r.app,
      requestInfo = r.requestInfo,
      _static = r._static,
      allowedFields = r.allowedFields,
      allowHiddenFields = true, // bypass the hidden fields and list rules check
      // uniquify the joins of the rule, because it is flattened in the main query
      joinAliasSuffix = '_r$number';

  final App app;
  final Collection baseCollection;
  final RequestInfo? requestInfo;

  /// AllowedFields is the list of the allowed fields patterns. Replace the list to change it.
  List<String> allowedFields;

  /// AllowHiddenFields indicates whether the resolver allows filtering hidden fields.
  bool allowHiddenFields;

  /// used for uniqueness in the flatten collection list rule join
  final String joinAliasSuffix;
  final String baseCollectionAlias;

  // we cannot use a map because the insertion order is not preserved in Go; here it is also by alias
  final Map<String, Join> _joins = <String, Join>{};
  final Map<String, Collection> _listRuleJoins = <String, Collection>{};

  Map<String, Object?>? _static;

  /// The plain `@request.*` values.
  Map<String, Object?> get _staticRequestInfo => _static ??= () {
    final RequestInfo? info = requestInfo;
    if (info == null) return <String, Object?>{};
    final Record? auth = info.auth;
    return <String, Object?>{
      'context': info.context,
      'method': info.method,
      'query': info.query,
      'headers': info.headers,
      'body': info.body,
      'auth': auth
          ?.clone()
          // mark all fields as visible (the hidden state is managed by the resolver)
          .unhide(auth.collection().fields.fieldNames())
          .ignoreEmailVisibility(true)
          .publicExport(),
    };
  }();

  /// UpdateQuery conditionally updates the provided search query based on the
  /// resolved fields (eg. dynamically joining relations).
  @override
  void updateQuery(SelectQuery query) {
    _addJoins(query);
    int number = 0;
    _listRuleJoins.forEach((String alias, Collection c) => _addListRule(c, alias, query, ++number));
  }

  void _addJoins(SelectQuery query) {
    if (_joins.isEmpty) return;
    // note: for now always use DISTINCT, as GROUP BY is not always the faster option
    query.distinct(true);
    for (final Join j in _joins.values) {
      query.leftJoin('${j.tableName} ${j.tableAlias}', j.on);
    }
  }

  void _addListRule(Collection c, String alias, SelectQuery query, int number) {
    final String? rule = c.listRule;
    if (allowHiddenFields || rule == null || rule == '') return;

    final RecordFieldResolver r = RecordFieldResolver._forListRule(this, c, alias, number);
    final Expression expr;
    try {
      expr = FilterData("id='' || (\n$rule\n)").buildExpr(r);
    } on Exception catch (e) {
      throw AppError('failed to build "${c.name}" ListRule join subquery filter expression: $e', e);
    }
    query.andWhere(expr);
    r._addJoins(query);
  }

  /// Resolve implements search.FieldResolver interface.
  ///
  /// Example of some resolvable fieldName formats:
  ///
  ///	id
  ///	someSelect.each
  ///	project.screen.status
  ///	screen.project_via_prototype.name
  ///	@request.context
  ///	@request.method
  ///	@request.query.filter
  ///	@request.headers.x_token
  ///	@request.auth.someRelation.name
  ///	@request.body.someRelation.name
  ///	@request.body.someField
  ///	@request.body.someSelect:each
  ///	@request.body.someField:isset
  ///	@collection.product.name
  @override
  ResolverResult resolve(String field) => FieldRunner(field, this).run();

  ResolverResult resolveStaticRequestField(List<String> path) {
    if (path.isEmpty) throw const AppError('at least one path key should be provided');

    final (String lastProp, String modifier) = splitModifier(path.last);
    final List<String> keys = <String>[...path.take(path.length - 1), lastProp];

    // extract value
    Object? value;
    bool found = true;
    try {
      value = extractNestedVal(_staticRequestInfo, keys);
    } on AppError catch (e) {
      found = false;
      app.logger().debug('resolveStaticRequestField graceful fallback', <Object?>['error', e.message]);
    }

    if (modifier == issetModifier) return ResolverResult(identifier: found ? 'TRUE' : 'FALSE');

    // note: we are ignoring the error because requestInfo is dynamic
    // and some of the lookup keys may not be defined for the request
    switch (value) {
      case null || bool() || num():
        // no further processing is needed...
        break;
      case String():
        // check if the value matches a number field to allow numeric string comparison
        // (the values from the query and the headers are always strings)
        if (baseCollection.fields.getByName(lastProp) is NumberField) value = parseFloat(value) ?? value;
      default:
        // non-plain value
        // try casting to string (in case for exampe Stringer is implemented)
        // and fallback to its json representation
        try {
          value = toStringValueE(value);
        } on Exception {
          value = encodeJson(value);
        }
    }

    // unsupported modifier
    // @todo consider deprecating with the introduction of filter functions
    if (modifier != '' && modifier != lowerModifier) {
      throw AppError('invalid modifier sequence $lastProp:$modifier');
    }

    // no need to wrap as placeholder if we already know that it is null
    if (value == null) return ResolverResult(identifier: 'NULL');

    final String p = uniqueParam('f');
    return ResolverResult(
      identifier: modifier == lowerModifier ? 'LOWER({:$p})' : '{:$p}',
      params: <String, Object?>{p: value},
    );
  }

  Collection loadCollection(String nameOrId) =>
      nameOrId == baseCollection.name || nameOrId == baseCollection.id
      ? baseCollection
      : getCollectionByModelOrIdentifier(app, nameOrId);

  void registerJoin(String tableName, String tableAlias, [Expression? on]) {
    // (see updateQueryWithCollectionListRule)
    if (!allowHiddenFields) {
      Collection? c;
      try {
        c = loadCollection(tableName);
      } on Exception {
        // a json_each join
      }
      if (c != null) {
        // treat all fields as if they are hidden
        if (c.listRule == null) {
          throw AppError(
            '"${c.name}" fields can be accessed only when allowHiddenFields is enabled or by superusers',
          );
        }
        _listRuleJoins[tableAlias] = c;
      }
    }
    // replace existing join, or register a new one
    _joins[tableAlias] = Join(tableName: tableName, tableAlias: tableAlias, on: on);
  }
}

/// extractNestedVal returns the value at [keys] from nested maps and lists.
Object? extractNestedVal(Object? data, List<String> keys) {
  if (keys.isEmpty) throw const AppError('at least one key should be provided');
  Object? current = data;
  for (final String key in keys) {
    if (current is JsonRaw) current = current.decoded;
    if (current is GeoPoint) current = current.toJson();
    switch (current) {
      case Map<Object?, Object?>():
        if (!current.containsKey(key)) throw AppError('invalid key path - missing key "$key"');
        current = current[key];
      case List<Object?>():
        final int? i = atoi(key);
        if (i == null || i < 0 || i >= current.length) {
          throw AppError('invalid key path - invalid or missing array index "$key"');
        }
        current = current[i];
      default:
        throw AppError('expected map or array, got $current');
    }
  }
  return current;
}

(String name, String modifier) splitModifier(String combined) {
  final List<String> parts = combined.split(':');
  if (parts.length != 2) return (combined, '');
  // validate modifier
  if (_modifiers.contains(parts[1])) return (parts[0], parts[1]);
  throw AppError('unknown modifier in "$combined"');
}

/// replaceWithExpression defines a custom expression that will replace
/// a placeholder identifier found in "old" with the result of "new".
final class ReplaceWithExpression extends Expression {
  ReplaceWithExpression(this.placeholder, this.oldExpr, this.newExpr);

  final String placeholder;
  final Expression oldExpr;
  final Expression newExpr;

  @override
  String build(Params params) {
    final String oldResult = oldExpr.build(params);
    return oldResult.replaceAll(placeholder, newExpr.build(params));
  }
}
