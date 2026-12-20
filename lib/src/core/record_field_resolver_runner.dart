// Ported from: core/record_field_resolver_runner.go
import '../tools/cast.dart';
import '../tools/dbutils/dbutils.dart';
import '../tools/dbx/dbx.dart';
import '../tools/inflector/inflector.dart';
import '../tools/list/list.dart';
import '../tools/search/search.dart';
import '../tools/types/types.dart';
import 'collection_model.dart';
import 'errors.dart';
import 'field.dart';
import 'field_geo_point.dart';
import 'field_json.dart';
import 'field_relation.dart';
import 'record_field_resolver.dart';
import 'record_model.dart';

/// maxNestedRels defines the max allowed nested relations depth.
const int maxNestedRels = 6;

/// concatDelimiter is a special delimiter used when combining existing
/// collection and field names to create aliases (e.g. for joins).
///
/// It deliberately contains invalid collection/field name characters
/// to minimize the risk of accidental collisions.
const String concatDelimiter = '-';

/// list of auth filter fields that don't require join with the auth
/// collection or any other extra checks to be resolved.
const Set<String> _plainRequestAuthFields = <String>{
  '@request.auth.$fieldNameId',
  '@request.auth.$fieldNameCollectionId',
  '@request.auth.$fieldNameCollectionName',
  '@request.auth.$fieldNameEmail',
  '@request.auth.$fieldNameEmailVisibility',
  '@request.auth.$fieldNameVerified',
};

final RegExp _viaRegex = RegExp(r'^(\w+)_via_(\w+)$');

ResolverResult _null() => ResolverResult(identifier: 'NULL');

/// Resolves a single field expression. Use it once.
class FieldRunner {
  FieldRunner(this.fieldName, this.resolver);

  /// the shared expression fields resolver
  final RecordFieldResolver resolver;

  /// the name of the single field expression the runner is responsible for
  final String fieldName;

  // shared processing state
  // ---------------------------------------------------------------
  /// holds the active props that remains to be processed
  late List<String> _props = fieldName.split('.');

  /// the last used collection name
  late String _collectionName = resolver.baseCollection.name;

  /// the last used table alias
  late String _alias = resolver.baseCollectionAlias == ''
      ? columnify(_collectionName)
      : resolver.baseCollectionAlias;

  /// indicating whether to return null on missing field or return an error.
  ///
  /// It is enabled for missing @request.* fields for backward
  /// compatibility and consistency with all @request.* filter fields and types
  // (evaluated eagerly in run(), before _props is consumed)
  late final bool _nullifyMissing = fieldName.split('.').first == '@request';

  /// indicates whether to attach a MultiMatchSubquery condition to the ResolverResult
  bool _withMultiMatch = false;

  /// the multi-match subquery expression generated from the fieldName
  late final MultiMatchSubquery _mm = MultiMatchSubquery(
    targetTableAlias: _alias,
    fromTableName: columnify(_collectionName),
    fromTableAlias: '__mm$concatDelimiter$_alias',
  );

  /// the last used multi-match table alias
  late String _mmAlias = _mm.fromTableAlias;

  ResolverResult run() {
    final List<String> allowed = resolver.allowedFields;
    if (allowed.isNotEmpty && !existInSliceWithRegex(fieldName, allowed)) {
      throw AppError('failed to resolve field "$fieldName"');
    }
    _mmAlias; // the first values depend on the start state

    // check for @collection field (aka. non-relational join)
    // must be in the format "@collection.COLLECTION_NAME.FIELD[.FIELD2....]"
    if (_props.first == '@collection') return _collectionField();
    if (_props.first == '@request') return _requestField();
    // regular field
    return _activeProps();
  }

  ResolverResult _requestField() {
    // @todo consider returning an error instead?
    if (resolver.requestInfo == null) return _null();
    if (fieldName.startsWith('@request.auth.')) return _requestAuthField();

    final int total = _props.length;
    if (total > 2 && fieldName.startsWith('@request.body.')) {
      final (String name, String modifier) = splitModifier(_props[2]);
      final Field? field = resolver.baseCollection.fields.getByName(name);
      if (field != null) {
        // check for body relation field
        if (field is RelationField && total > 3) return _bodyRelationField(field);
        if (total == 3) {
          // aka. last prop
          switch (modifier) {
            case eachModifier:
              return _bodyEach(field);
            case lengthModifier:
              return _bodyLength(field);
            case lowerModifier:
              return _bodyLower(field);
            case changedModifier:
              return _bodyChanged(field);
          }
        }
      }
    }
    // some other @request.* static field
    return resolver.resolveStaticRequestField(_props.sublist(1));
  }

  ResolverResult _collectionField() {
    if (_props.length < 3) throw AppError('invalid @collection field path in "$fieldName"');

    // nameOrId or nameOrId:alias
    final int colon = _props[1].indexOf(':');
    final String nameOrId = colon < 0 ? _props[1] : _props[1].substring(0, colon);
    final String customAlias = colon < 0 ? '' : _props[1].substring(colon + 1);

    final Collection collection;
    try {
      collection = resolver.loadCollection(nameOrId);
    } on Exception {
      throw AppError('failed to load collection "${_props[1]}" from field path "$fieldName"');
    }
    _collectionName = collection.name;
    final String base = customAlias != ''
        ? '__collection_alias$concatDelimiter$customAlias'
        : '__collection$concatDelimiter$_collectionName';
    _alias = columnify(base) + resolver.joinAliasSuffix;
    _withMultiMatch = true;

    // join the collection to the main query
    resolver.registerJoin(columnify(collection.name), _alias);

    // join the collection to the multi-match subquery
    _mmAlias = '__mm$concatDelimiter$_alias';
    _mm.joins.add(Join(tableName: columnify(collection.name), tableAlias: _mmAlias));

    // leave only the collection fields
    // aka. @collection.someCollection.fieldA.fieldB -> fieldA.fieldB
    _props = _props.sublist(2);
    return _activeProps();
  }

  ResolverResult _requestAuthField() {
    final Record? auth = resolver.requestInfo!.auth;
    if (auth == null) return _null();

    // plain auth field
    // ---
    if (_plainRequestAuthFields.contains(fieldName)) {
      return resolver.resolveStaticRequestField(_props.sublist(1));
    }

    // resolve the auth collection field
    // ---
    _collectionName = auth.collection().name;
    final String table = columnify(_collectionName);
    _alias = '__auth$concatDelimiter$table${resolver.joinAliasSuffix}';

    // join the auth collection to the main query
    // aka. __auth-users.id = :userId
    resolver.registerJoin(table, _alias, hashExp(<String, Object?>{'$_alias.id': auth.id}));

    // join the auth collection to the multi-match subquery
    _mmAlias = '__mm$concatDelimiter$_alias';
    _mm.joins.add(
      Join(tableName: table, tableAlias: _mmAlias, on: hashExp(<String, Object?>{'$_mmAlias.id': auth.id})),
    );

    // leave only the auth relation fields
    // aka. @request.auth.fieldA.fieldB -> fieldA.fieldB
    _props = _props.sublist(2);
    return _activeProps();
  }

  Object? _bodyValue(Field f) => resolver.requestInfo!.body[f.name];

  /// note: null value is returned as empty slice
  static List<Object?> _toSlice(Object? v) => v == null ? const <Object?>[] : (v is List<Object?> ? v : <Object?>[v]);

  ResolverResult _bodyChanged(Field field) {
    final String name = field.name;
    final Expression expr = FilterData(
      '@request.body.$name:isset = true && @request.body.$name != $name',
    ).buildExpr(resolver);

    final String placeholder = uniqueParam('@changed@$name@');
    return ResolverResult(
      identifier: '$placeholder@',
      nullFallback: nullFallbackDisabled,
      afterBuild: (Expression e) => ReplaceWithExpression('$placeholder@', e, expr),
    );
  }

  ResolverResult _bodyLower(Field field) {
    final String p = uniqueParam('infoLower${field.name}');
    return ResolverResult(
      identifier: 'LOWER({:$p})',
      params: <String, Object?>{p: toStringValue(_bodyValue(field))},
    );
  }

  MultiValuer _multiValuer(Field field) {
    if (field is MultiValuer) return field as MultiValuer;
    throw AppError('field "${field.name}" doesn\'t support multivalue operations');
  }

  ResolverResult _bodyLength(Field field) {
    _multiValuer(field);
    return ResolverResult(identifier: '${_toSlice(_bodyValue(field)).length}');
  }

  ResolverResult _bodyEach(Field field) {
    final bool multiple = _multiValuer(field).isMultiple();
    final String raw = encodeJson(_toSlice(_bodyValue(field)));

    final String p = uniqueParam('dataEach');
    final String alias = '__dataEach_je$concatDelimiter${columnify(field.name)}${resolver.joinAliasSuffix}';
    resolver.registerJoin('json_each({:$p})', alias);

    final ResolverResult result = ResolverResult(
      identifier: '[[$alias.value]]',
      params: <String, Object?>{p: raw},
    );
    if (multiple) _withMultiMatch = true;
    if (_withMultiMatch) {
      final String p2 = 'mm$p';
      final String alias2 = '__mm$concatDelimiter$alias';
      _mm.joins.add(Join(tableName: 'json_each({:$p2})', tableAlias: alias2));
      _mm.params[p2] = raw;
      _mm.valueIdentifier = '[[$alias2.value]]';
      result.multiMatchSubQuery = _mm;
    }
    return result;
  }

  ResolverResult _bodyRelationField(RelationField field) {
    final Collection collection;
    try {
      collection = resolver.loadCollection(field.collectionId);
    } on Exception {
      throw AppError('failed to load collection "${field.collectionId}" from data field "${field.name}"');
    }
    final List<String> ids = toUniqueStringSlice(_bodyValue(field));
    if (ids.isEmpty) return _null();

    _collectionName = collection.name;
    _alias =
        columnify('__data$concatDelimiter${collection.name}$concatDelimiter${field.name}') + resolver.joinAliasSuffix;

    // join the data rel collection to the main collection
    resolver.registerJoin(_collectionName, _alias, inExp('[[$_alias.id]]', ids));

    if (field.isMultiple()) _withMultiMatch = true;

    // join the data rel collection to the multi-match subquery
    _mmAlias = '__mm$concatDelimiter$_alias';
    _mm.joins.add(Join(tableName: _collectionName, tableAlias: _mmAlias, on: inExp('[[$_mmAlias.id]]', ids)));

    // leave only the data relation fields
    // aka. @request.body.someRel.fieldA.fieldB -> fieldA.fieldB
    _props = _props.sublist(3);
    return _activeProps();
  }

  // @todo refactor and abstract lastProp processing with the support of field plugins
  ResolverResult _activeProps() {
    final int total = _props.length;
    for (int i = 0; i < total; i++) {
      final String prop = _props[i];
      final Collection collection;
      try {
        collection = resolver.loadCollection(_collectionName);
      } on Exception {
        throw AppError('failed to resolve field "$prop"');
      }

      // last prop
      if (i == total - 1) return _finalize(collection, prop);

      final Field? field = collection.fields.getByName(prop);
      if (field != null && field.hidden && !resolver.allowHiddenFields) {
        throw AppError('non-filterable field "$prop"');
      }

      // @todo consider moving to the finalizer and converting to "JSONExtractable" interface with optional extra validation for the remaining props?
      // json or geoPoint field -> treat the rest of the props as json path
      if (field is JSONField || field is GeoPointField) return _jsonPath(prop, _props.sublist(i + 1));

      if (i >= maxNestedRels) throw AppError('max nested relations reached for field "$prop"');

      // check for back relation (eg. yourCollection_via_yourRelField)
      // -----------------------------------------------------------
      if (field == null) {
        if (!_backRelation(collection, prop)) return _null();
        continue;
      }
      // -----------------------------------------------------------

      // check for direct relation
      if (field is! RelationField) throw AppError('field "$prop" is not a valid relation');

      final Collection rel;
      try {
        rel = resolver.loadCollection(field.collectionId);
      } on Exception {
        throw AppError('failed to load field "$prop" collection');
      }

      // "id" lookups optimization for single relations to avoid unnecessary joins,
      // aka. "user.id" and "user" should produce the same query identifier
      if (!field.isMultiple() &&
          // the penultimate prop is "id"
          i == total - 2 &&
          _props[i + 1] == fieldNameId) {
        return _finalize(collection, field.name);
      }
      _relation(field, rel);
    }
    throw AppError('failed to resolve field "$fieldName"');
  }

  ResolverResult _jsonPath(String prop, List<String> rest) {
    final StringBuffer path = StringBuffer();
    for (int j = 0; j < rest.length; j++) {
      final String p = columnify(rest[j]);
      if (atoi(rest[j]) != null) {
        path.write('[$p]');
      } else {
        if (j > 0) path.write('.');
        path.write(p);
      }
    }
    final String column = columnify(prop);
    final ResolverResult result = ResolverResult(
      nullFallback: nullFallbackDisabled,
      identifier: jsonExtract('$_alias.$column', path.toString()),
    );
    if (_withMultiMatch) {
      _mm.valueIdentifier = jsonExtract('$_mmAlias.$column', path.toString());
      result.multiMatchSubQuery = _mm;
    }
    return result;
  }

  /// Joins the collection of a "collection_via_field" [prop].
  /// It gives false when the missing field has to be handled as null.
  bool _backRelation(Collection collection, String prop) {
    bool missing(String message) => _nullifyMissing ? false : throw AppError(message);

    final Match? m = _viaRegex.firstMatch(prop);
    if (m == null) return missing('failed to resolve field "$prop"');

    final Collection back;
    try {
      back = resolver.loadCollection(m[1]!);
    } on Exception {
      return missing('failed to load back relation field "$prop" collection');
    }
    final Field? field = back.fields.getByName(m[2]!);
    if (field == null) return missing('missing back relation field "${m[2]}"');
    if (field is! RelationField) return missing('invalid back relation field "${m[2]}"');
    if (field.hidden && !resolver.allowHiddenFields) {
      throw AppError('non-filterable back relation field "${field.name}"');
    }
    if (field.collectionId != collection.id) {
      // https://ganigeorgiev.com/pocketbase/discussions/6590#discussioncomment-12496581
      return missing('invalid collection reference of a back relation field "${field.name}"');
    }

    final String cleanProp = columnify(prop);
    final String cleanField = columnify(field.name);
    final String table = columnify(back.name);
    final bool multiple = field.isMultiple();

    Expression on(String newAlias, String parentAlias) {
      if (!multiple) return newExp('[[$newAlias.$cleanField]] = [[$parentAlias.id]]');
      final String je = '__je$concatDelimiter$newAlias';
      return newExp(
        '[[$parentAlias.id]] IN (SELECT [[$je.value]] FROM ${jsonEach('$newAlias.$cleanField')} {{$je}})',
      );
    }

    // join the back relation to the main query
    // ---
    final String newAlias = '$_alias$concatDelimiter$cleanProp${resolver.joinAliasSuffix}';
    resolver.registerJoin(table, newAlias, on(newAlias, _alias));
    _collectionName = table;
    _alias = newAlias;

    // join the back relation to the multi-match subquery
    // ---
    // a single rel field without a single column unique index needs the multi-match check too
    _withMultiMatch =
        _withMultiMatch || multiple || findSingleColumnUniqueIndex(back.indexes, field.name) == null;

    final String newAlias2 = '$_mmAlias$concatDelimiter$cleanProp${resolver.joinAliasSuffix}';
    _mm.joins.add(Join(tableName: table, tableAlias: newAlias2, on: on(newAlias2, _mmAlias)));
    _mmAlias = newAlias2;
    return true;
  }

  void _relation(RelationField field, Collection rel) {
    final String name = columnify(field.name);
    final String table = columnify(rel.name);
    final bool multiple = field.isMultiple();

    // join the relation to the main query
    // ---
    final String column = '$_alias.$name';
    final String newAlias = '$_alias$concatDelimiter$name${resolver.joinAliasSuffix}';
    if (multiple) {
      final String je = '__je$concatDelimiter$newAlias';
      resolver
        ..registerJoin(jsonEach(column), je)
        ..registerJoin(table, newAlias, newExp('[[$newAlias.id]] = [[$je.value]]'));
    } else {
      resolver.registerJoin(table, newAlias, newExp('[[$newAlias.id]] = [[$column]]'));
    }
    _collectionName = rel.name;
    _alias = newAlias;

    // join the relation to the multi-match subquery
    // ---
    if (multiple) _withMultiMatch = true; // enable multimatch if not already

    final String column2 = '$_mmAlias.$name';
    final String newAlias2 = '$_mmAlias$concatDelimiter$name';
    if (multiple) {
      final String je = '$newAlias2${concatDelimiter}je';
      _mm.joins
        ..add(Join(tableName: jsonEach(column2), tableAlias: je))
        ..add(Join(tableName: table, tableAlias: newAlias2, on: newExp('[[$newAlias2.id]] = [[$je.value]]')));
    } else {
      _mm.joins.add(
        Join(tableName: table, tableAlias: newAlias2, on: newExp('[[$newAlias2.id]] = [[$column2]]')),
      );
    }
    _mmAlias = newAlias2;
  }

  ResolverResult _finalize(Collection collection, String prop) {
    final (String name, String modifier) = splitModifier(prop);
    final Field? field = collection.fields.getByName(name);
    if (field == null) return _nullifyMissing ? _null() : throw AppError('unknown field "$name"');
    if (field.hidden && !resolver.allowHiddenFields) throw AppError('non-filterable field "$name"');

    final String column = '$_alias.${columnify(field.name)}';
    final String column2 = '$_mmAlias.${columnify(field.name)}';

    // arrayable fields with ":length" modifier
    // -------------------------------------------------------
    if (modifier == lengthModifier && field is MultiValuer) {
      final ResolverResult result = ResolverResult(identifier: jsonArrayLength(column));
      if (_withMultiMatch) {
        _mm.valueIdentifier = jsonArrayLength(column2);
        result.multiMatchSubQuery = _mm;
      }
      return result;
    }

    // arrayable fields with ":each" modifier
    // -------------------------------------------------------
    if (modifier == eachModifier && field is MultiValuer) {
      String jeAlias(String alias) =>
          '__je$concatDelimiter$alias$concatDelimiter${columnify(field.name)}${resolver.joinAliasSuffix}';

      final String je = jeAlias(_alias);
      resolver.registerJoin(jsonEach(column), je);
      final ResolverResult result = ResolverResult(identifier: '[[$je.value]]');
      if ((field as MultiValuer).isMultiple()) _withMultiMatch = true;
      if (_withMultiMatch) {
        final String je2 = jeAlias(_mmAlias);
        _mm.joins.add(Join(tableName: jsonEach(column2), tableAlias: je2));
        _mm.valueIdentifier = '[[$je2.value]]';
        result.multiMatchSubQuery = _mm;
      }
      return result;
    }

    // default
    // -------------------------------------------------------
    final ResolverResult result = ResolverResult(identifier: '[[$column]]');
    if (_withMultiMatch) {
      _mm.valueIdentifier = '[[$column2]]';
      result.multiMatchSubQuery = _mm;
    }

    // allow querying only auth records with emails marked as public
    if (field.name == fieldNameEmail && !resolver.allowHiddenFields && collection.isAuth()) {
      final String visibility = '$_alias.$fieldNameEmailVisibility';
      result.afterBuild = (Expression e) => enclose(and(<Expression?>[e, newExp('[[$visibility]] = TRUE')]));
    }

    // wrap in json_extract to ensure that top-level primitives
    // stored as json work correctly when compared to their SQL equivalent
    // (https://ganigeorgiev.com/pocketbase/discussions/4068)
    if (field is JSONField) {
      result
        ..nullFallback = nullFallbackDisabled
        ..identifier = jsonExtract(column, '');
      if (_withMultiMatch) _mm.valueIdentifier = jsonExtract(column2, '');
    }

    // account for the ":lower" modifier
    if (modifier == lowerModifier) {
      result.identifier = 'LOWER(${result.identifier})';
      if (_withMultiMatch) _mm.valueIdentifier = 'LOWER(${_mm.valueIdentifier})';
    }
    return result;
  }
}
