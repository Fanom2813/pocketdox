// Ported from: core/record_query.go
import '../tools/cast.dart';
import '../tools/dbutils/dbutils.dart';
import '../tools/dbx/dbx.dart';
import '../tools/inflector/inflector.dart';
import '../tools/search/search.dart';
import '../tools/security/security.dart';
import 'base.dart';
import 'errors.dart';
import 'event_request.dart';
import 'field.dart';
import 'record_field_resolver.dart';
import 'record_model.dart';
import 'record_tokens.dart';

/// Changes a record query before it runs.
typedef QueryFilter = void Function(SelectQuery q);

/// Dart has no reflection, so the queries of records say what they give.
extension RecordRows on SelectQuery {
  /// The rows as records of [collection] (Go's `All(&records)`).
  List<Record> records(Collection collection) => newRecordsFromRows(collection, rows());

  /// The first row as a record of [collection]. Throws a [NoRowsException] when there is none.
  Record record(Collection collection) {
    final List<Record> list = records(collection);
    return list.isEmpty ? throw const NoRowsException() : list.first;
  }
}

/// The collection behind a collection model, name or id.
Collection getCollectionByModelOrIdentifier(App app, Object? collectionModelOrIdentifier) =>
    switch (collectionModelOrIdentifier) {
      final Collection c => c,
      final String s => app.findCachedCollectionByNameOrId(s),
      _ => throw const AppError('unknown collection identifier - must be collection model, id or name'),
    };

extension AppRecords on BaseApp {
  Collection _collection(Object? x) => getCollectionByModelOrIdentifier(this, x);

  /// RecordQuery returns a new Record select query from a collection model, id or name.
  ///
  /// Difference: an unknown collection throws here and not when the query runs.
  SelectQuery recordQuery(Object? collectionModelOrIdentifier) {
    final String table = _collection(collectionModelOrIdentifier).name;
    return concurrentDB().select(<String>['`$table`.*']).from(<String>[table]);
  }

  /// FindRecordById finds the Record model by its id.
  ///
  /// Throws a [NoRowsException] if there is none.
  Record findRecordById(
    Object? collectionModelOrIdentifier,
    String recordId, [
    List<QueryFilter> filters = const <QueryFilter>[],
  ]) {
    final Collection c = _collection(collectionModelOrIdentifier);
    final SelectQuery q = recordQuery(c).andWhere(hashExp(<String, Object?>{'${c.name}.id': recordId}));
    for (final QueryFilter f in filters) {
      f(q);
    }
    return q.limit(1).record(c);
  }

  /// FindRecordsByIds finds all records by the specified ids.
  /// If no records are found, returns an empty slice.
  List<Record> findRecordsByIds(
    Object? collectionModelOrIdentifier,
    List<String> recordIds, [
    List<QueryFilter> filters = const <QueryFilter>[],
  ]) {
    final Collection c = _collection(collectionModelOrIdentifier);
    if (filters.isEmpty && recordIds.length > 1) {
      // the same statement as below, with no name for each id
      final String t = quoteSimpleTableName(c.name);
      final String marks = '?${', ?' * (recordIds.length - 1)}';
      return newRecordsFromRows(c, concurrentDB().executor.query('SELECT $t.* FROM $t WHERE $t.`id` IN ($marks)', recordIds));
    }
    final SelectQuery q = recordQuery(c).andWhere(inExp('${c.name}.id', recordIds));
    for (final QueryFilter f in filters) {
      f(q);
    }
    return q.records(c);
  }

  /// FindAllRecords finds all records matching specified db expressions.
  ///
  /// Returns all collection records if no expression is provided.
  ///
  /// Returns an empty slice if no records are found.
  ///
  /// Example:
  ///
  ///	// no extra expressions
  ///	app.findAllRecords("example")
  ///
  ///	// with extra expressions
  ///	final expr1 = hashExp({"email": "test@example.com"})
  ///	final expr2 = newExp("LOWER(username) = {:username}", {"username": "test"})
  ///	app.findAllRecords("example", [expr1, expr2])
  List<Record> findAllRecords(Object? collectionModelOrIdentifier, [List<Expression?> exprs = const <Expression?>[]]) {
    final Collection c = _collection(collectionModelOrIdentifier);
    return _where(recordQuery(c), exprs).records(c);
  }

  static SelectQuery _where(SelectQuery q, List<Expression?> exprs) {
    // add only the non-nil expressions
    exprs.nonNulls.forEach(q.andWhere);
    return q;
  }

  /// FindFirstRecordByData returns the first found record matching
  /// the provided key-value pair.
  Record findFirstRecordByData(Object? collectionModelOrIdentifier, String key, Object? value) {
    final Collection c = _collection(collectionModelOrIdentifier);
    if (c.fields.getByName(key) == null) throw AppError('invalid or missing field $key');
    return recordQuery(c).andWhere(hashExp(<String, Object?>{columnify(key): value})).limit(1).record(c);
  }

  /// FindRecordsByFilter returns limit number of records matching the
  /// provided string filter.
  ///
  /// NB! Use the last "params" argument to bind untrusted user variables!
  ///
  /// The filter argument is optional and can be empty string to target
  /// all available records.
  ///
  /// The sort argument is optional and can be empty string OR the same format
  /// used in the web APIs, ex. "-created,title".
  ///
  /// If the limit argument is <= 0, no limit is applied to the query and
  /// all matching records are returned.
  ///
  /// Returns an empty slice if no records are found.
  ///
  /// Example:
  ///
  ///	app.findRecordsByFilter(
  ///		"posts",
  ///		"title ~ {:title} && visible = {:visible}",
  ///		"-created",
  ///		10,
  ///		0,
  ///		[{"title": "lorem ipsum", "visible": true}],
  ///	)
  List<Record> findRecordsByFilter(
    Object? collectionModelOrIdentifier,
    String filter, [
    String sort = '',
    int limit = 0,
    int offset = 0,
    List<Params> params = const <Params>[],
  ]) {
    final Collection c = _collection(collectionModelOrIdentifier);
    final SelectQuery q = recordQuery(c);
    final RecordFieldResolver resolver = RecordFieldResolver(
      this,
      c, // the base collection
      null, // no request data
      true, // allow searching hidden/protected fields like "email"
    );

    if (filter != '') {
      final Expression expr;
      try {
        expr = FilterData(filter).buildExpr(resolver, params);
      } on Exception catch (e) {
        throw AppError('invalid filter expression: $e', e);
      }
      q.andWhere(expr);
    }
    if (sort != '') {
      for (final SortField s in parseSortFromString(sort)) {
        final String expr = s.buildExpr(resolver);
        if (expr != '') q.andOrderBy(<String>[expr]);
      }
    }
    resolver.updateQuery(q); // attaches any adhoc joins and aliases
    if (offset > 0) q.offset(offset);
    if (limit > 0) q.limit(limit);
    return q.records(c);
  }

  /// FindFirstRecordByFilter returns the first available record matching the provided filter (if any).
  ///
  /// NB! Use the last params argument to bind untrusted user variables!
  ///
  /// Throws a [NoRowsException] if no record is found.
  ///
  /// Example:
  ///
  ///	app.findFirstRecordByFilter("posts", "")
  ///	app.findFirstRecordByFilter("posts", "slug={:slug} && status='public'", [{"slug": "test"}])
  Record findFirstRecordByFilter(
    Object? collectionModelOrIdentifier,
    String filter, [
    List<Params> params = const <Params>[],
  ]) {
    final List<Record> result = findRecordsByFilter(collectionModelOrIdentifier, filter, '', 1, 0, params);
    return result.isEmpty ? throw const NoRowsException() : result.first;
  }

  /// CountRecords returns the total number of records in a collection.
  int countRecords(Object? collectionModelOrIdentifier, [List<Expression?> exprs = const <Expression?>[]]) => toInt(
    _where(recordQuery(collectionModelOrIdentifier).select(<String>['count(*)']), exprs).rows().rows.first.first,
  );

  /// FindAuthRecordByToken finds the auth record associated with the provided JWT
  /// (auth, file, verifyEmail, changeEmail, passwordReset types).
  ///
  /// Optionally specify a list of validTypes to check tokens only from those types.
  ///
  /// Throws an error if the JWT is invalid, expired or not associated to an auth collection record.
  Record findAuthRecordByToken(String token, [List<String> validTypes = const <String>[]]) {
    if (token == '') throw const AppError('missing token');

    final Map<String, Object?> claims = parseUnverifiedJWT(token);

    // check required claims
    final Object? id = claims[tokenClaimId];
    final Object? collectionId = claims[tokenClaimCollectionId];
    final Object? type = claims[tokenClaimType];
    if (id is! String || id == '' || collectionId is! String || collectionId == '' || type is! String || type == '') {
      throw const AppError('missing or invalid token claims');
    }

    // check types (if explicitly set)
    if (validTypes.isNotEmpty && !validTypes.contains(type)) {
      throw AppError('invalid token type "$type", expects "${validTypes.join(',')}"');
    }

    final Record record = findRecordById(collectionId, id);
    final Collection c = record.collection();
    if (!c.isAuth()) throw const AppError('the token is not associated to an auth collection record');

    final TokenConfig config = switch (type) {
      tokenTypeAuth => c.authToken,
      tokenTypeFile => c.fileToken,
      tokenTypeVerification => c.verificationToken,
      tokenTypePasswordReset => c.passwordResetToken,
      tokenTypeEmailChange => c.emailChangeToken,
      _ => throw AppError('unknown token type $type'),
    };

    // verify token signature
    parseJWT(token, record.tokenKey() + config.secret);
    return record;
  }

  /// FindAuthRecordByEmail finds the auth record associated with the provided email.
  ///
  /// The email check would be case-insensitive if the related collection
  /// email unique index has COLLATE NOCASE specified for the email column.
  ///
  /// Throws an error if it is not an auth collection or the record is not found.
  Record findAuthRecordByEmail(Object? collectionModelOrIdentifier, String email) {
    final Collection c;
    try {
      c = _collection(collectionModelOrIdentifier);
    } on Exception catch (e) {
      throw AppError('failed to fetch auth collection: $e', e);
    }
    if (!c.isAuth()) throw AppError('"${c.name}" is not an auth collection');

    final Index? index = findSingleColumnUniqueIndex(c.indexes, fieldNameEmail);
    final bool noCase = index != null && index.columns.first.collate.toLowerCase() == 'nocase';
    // case-insensitive search
    final Expression expr = noCase
        ? newExp('[[$fieldNameEmail]] = {:email} COLLATE NOCASE', <String, Object?>{'email': email})
        : hashExp(<String, Object?>{fieldNameEmail: email});
    return recordQuery(c).andWhere(expr).limit(1).record(c);
  }

  /// CanAccessRecord checks if a record is allowed to be accessed by the
  /// specified requestInfo and accessRule.
  ///
  /// Rule and db checks are ignored in case requestInfo.auth is a superuser.
  ///
  /// The returned error indicate that something unexpected happened during
  /// the check (eg. invalid rule or db query error).
  ///
  /// The method always return false on invalid rule or db error.
  bool canAccessRecord(Record record, RequestInfo requestInfo, String? accessRule) {
    // superusers can access everything
    if (requestInfo.hasSuperuserAuth()) return true;
    // only superusers can access this record
    if (accessRule == null) return false;
    // empty public rule, aka. everyone can access
    if (accessRule == '') return true;

    final Collection c = record.collection();
    final SelectQuery q = recordQuery(
      c,
    ).select(<String>['(1)']).andWhere(hashExp(<String, Object?>{'${c.name}.id': record.id}));

    // parse and apply the access rule filter
    final RecordFieldResolver resolver = RecordFieldResolver(this, c, requestInfo, true);
    final Expression expr = FilterData(accessRule).buildExpr(resolver);
    resolver.updateQuery(q);
    return q.andWhere(expr).limit(1).rows().isNotEmpty;
  }
}
