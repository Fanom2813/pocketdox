// Ported from: apis/record_crud.go
import 'dart:async';
import 'dart:math';

import 'package:dox_core/dox_core.dart' show BodyKind;
import 'package:pocketdox/app/http/middleware/rate_limit.middleware.dart';
import 'package:pocketdox/app/services/record_helpers.dart';
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/collection_model.dart';
import 'package:pocketdox/src/core/errors.dart';
import 'package:pocketdox/src/core/event_request.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/core/field.dart';
import 'package:pocketdox/src/core/field_file.dart';
import 'package:pocketdox/src/core/field_password.dart';
import 'package:pocketdox/src/core/record_field_resolver.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/core/record_query.dart' show AppRecords;
import 'package:pocketdox/src/core/settings_model.dart';
import 'package:pocketdox/src/forms/record_upsert.dart';
import 'package:pocketdox/src/tools/dbx/dbx.dart';
import 'package:pocketdox/src/tools/filesystem/filesystem.dart' as filesystem;
import 'package:pocketdox/src/tools/inflector/inflector.dart';
import 'package:pocketdox/src/tools/list/list.dart';
import 'package:pocketdox/src/tools/router/router.dart';
import 'package:pocketdox/src/tools/search/search.dart' as search;
import 'package:pocketdox/src/tools/security/security.dart';

/// /api/collections/{collection}/records
abstract final class RecordController {
  static FutureOr<void> index(RequestEvent e) {
    final Collection collection = _collectionOf(e);
    checkCollectionRateLimit(e, collection, const <String>['list']);

    final RequestInfo requestInfo = _requestInfo(e);
    final bool superuser = requestInfo.hasSuperuserAuth();
    final String? listRule = collection.listRule;

    if (listRule == null && !superuser) throw e.forbiddenError('Only superusers can perform this action.');

    // forbid users and guests to query special filter/sort fields
    checkForSuperuserOnlyRuleFields(requestInfo);

    final SelectQuery query = e.app.recordQuery(collection);
    final RecordFieldResolver fieldsResolver = RecordFieldResolver(e.app, collection, requestInfo, true);

    final bool hasRule = !superuser && listRule != null && listRule != '';
    if (hasRule) {
      query.andWhere(search.FilterData(listRule).buildExpr(fieldsResolver));
      // will be applied by the search provider right before executing the query
      // fieldsResolver.updateQuery(query)
    }

    // hidden fields are searchable only by superusers
    fieldsResolver.allowHiddenFields = superuser;

    final search.Provider searchProvider = search.Provider(fieldsResolver).query(query);

    // use rowid when available to minimize the need of a covering index with the "id" field
    if (!collection.isView()) searchProvider.countCol('_rowid_');

    List<Record> records = const <Record>[];
    final search.Result result;
    try {
      result = searchProvider.parseAndExec(
        e.uri.query,
        (QueryRows rows) => records = newRecordsFromRows(collection, rows),
      );
    } on Exception catch (err) {
      throw firstApiError(err, e.badRequestError('', err));
    }

    final RecordsListRequestEvent event = RecordsListRequestEvent(e)
      ..collection = collection
      ..records = records
      ..result = result;

    return e.app.onRecordsListRequest().trigger(event, (RecordsListRequestEvent e) {
      // a hook can replace the list of either one
      if (!identical(e.records, records) && identical(e.result?.items, records)) e.result!.items = e.records;

      FutureOr<void> respond() {
        FutureOr<void> write() => execAfterSuccessTx(e.app, () => e.json(200, e.result));

        // Add a randomized throttle in case of too many empty search filter attempts.
        //
        // This is just for extra precaution since security researches raised concern regarding the possibility of eventual
        // timing attacks because the List API rule acts also as filter and executes in a single run with the client-side filters.
        // This is by design and it is an accepted trade off between performance, usability and correctness.
        //
        // While technically the below doesn't fully guarantee protection against filter timing attacks, in practice combined with the network latency it makes them even less feasible.
        // A properly configured rate limiter or individual fields Hidden checks are better suited if you are really concerned about eventual information disclosure by side-channel attacks.
        //
        // In all cases it doesn't really matter that much because it doesn't affect the builtin PocketBase security sensitive fields (e.g. password and tokenKey) since they
        // are not client-side filterable and in the few places where they need to be compared against an external value, a constant time check is used.
        if (hasRule &&
            !e.hasSuperuserAuth() &&
            e.records.isEmpty &&
            (requestInfo.query['filter'] ?? '') != '' &&
            !allowRate(e, '@pb_list_timing_check_${collection.id}', _listTimingRateLimitRule)) {
          e.app.logger().debug('Randomized throttle because of too many failed searches', <Object?>[
            'collectionId',
            collection.id,
          ]);
          return _randomizedThrottle(500).then((_) => write());
        }
        return write();
      }

      return _enriched(e, e.records, 'Failed to enrich records', respond);
    });
  }

  static FutureOr<void> show(RequestEvent e) {
    final Collection collection = _collectionOf(e);
    checkCollectionRateLimit(e, collection, const <String>['view']);

    final String recordId = e.pathValue('id');
    if (recordId == '') throw e.notFoundError();

    final RequestInfo requestInfo = _requestInfo(e);
    if (collection.viewRule == null && !requestInfo.hasSuperuserAuth()) {
      throw e.forbiddenError('Only superusers can perform this action.');
    }

    final Record record;
    try {
      record = e.app.findRecordById(
        collection,
        recordId,
        ruleFilter(e.app, collection, requestInfo, collection.viewRule),
      );
    } on Exception catch (err) {
      throw e.notFoundError('', err);
    }

    final RecordRequestEvent event = RecordRequestEvent(e)
      ..collection = collection
      ..record = record;

    return e.app
        .onRecordViewRequest()
        .trigger(
          event,
          (RecordRequestEvent e) => _enriched(
            e,
            <Record>[e.record!],
            'Failed to enrich record',
            () => execAfterSuccessTx(e.app, () => e.json(200, e.record)),
          ),
        );
  }

  static Future<void> Function(RequestEvent e) store({
    bool responseWriteAfterTx = true,
    RecordFinalizer? optFinalizer,
  }) => (RequestEvent e) async {
    final Collection collection = _collectionOf(e);
    if (collection.isView()) throw e.badRequestError('Unsupported collection type.');

    checkCollectionRateLimit(e, collection, const <String>['create']);

    final RequestInfo requestInfo = _requestInfo(e);
    final bool hasSuperuserAuth = requestInfo.hasSuperuserAuth();
    final String? createRule = collection.createRule;
    if (!hasSuperuserAuth && createRule == null) throw e.forbiddenError('Only superusers can perform this action.');

    final Record record = Record(collection);
    final Map<String, Object?> data = _dataOf(e, record);

    // set a random password for the OAuth2 ignoring its plain password validators
    bool skipPlainPasswordRecordValidators = false;
    if (requestInfo.context == requestInfoContextOAuth2 && !data.containsKey(fieldNamePassword)) {
      data[fieldNamePassword] = randomString(30);
      data['${fieldNamePassword}Confirm'] = data[fieldNamePassword];
      skipPlainPasswordRecordValidators = true;
    }

    // replace modifiers fields so that the resolved value is always
    // available when accessing requestInfo.body
    requestInfo.body = data;

    final RecordUpsert form = RecordUpsert(e.app, record);
    if (hasSuperuserAuth) form.grantSuperuserAccess();
    form.load(data);

    if (skipPlainPasswordRecordValidators) {
      // unset the plain value to skip the plain password field validators
      final Object? raw = record.getRaw(fieldNamePassword);
      if (raw is PasswordFieldValue) raw.plain = '';
    }

    // check the request and record data against the create and manage rules
    if (!hasSuperuserAuth && createRule != null) {
      _checkCreateRules(e, collection, record, requestInfo, createRule, form);
    }

    final _Finalizer finalizer = _Finalizer(optFinalizer);
    final RecordRequestEvent event = RecordRequestEvent(e)
      ..collection = collection
      ..record = record;

    await e.app
        .onRecordCreateRequest()
        .trigger(
          event,
          (RecordRequestEvent e) =>
              _submit(e, form, 'Failed to create record', finalizer, responseWriteAfterTx: responseWriteAfterTx),
        );

    // e.g. in case the regular hook chain was stopped and the finalizer cannot be executed as part of the last e.next() task
    await finalizer.call(e, event.record!);
  };

  static Future<void> Function(RequestEvent e) update({
    bool responseWriteAfterTx = true,
    RecordFinalizer? optFinalizer,
  }) => (RequestEvent e) async {
    final Collection collection = _collectionOf(e);
    if (collection.isView()) throw e.badRequestError('Unsupported collection type.');

    checkCollectionRateLimit(e, collection, const <String>['update']);

    final String recordId = e.pathValue('id');
    if (recordId == '') throw e.notFoundError();

    final RequestInfo requestInfo = _requestInfo(e);
    final bool hasSuperuserAuth = requestInfo.hasSuperuserAuth();
    if (!hasSuperuserAuth && collection.updateRule == null) {
      throw e.forbiddenError('Only superusers can perform this action.');
    }

    Record record;
    try {
      // eager fetch the record so that the modifiers field values can be resolved
      record = e.app.findRecordById(collection, recordId);
    } on Exception catch (err) {
      throw firstApiError(err, e.notFoundError('', err));
    }

    final Map<String, Object?> data = _dataOf(e, record);

    // replace modifiers fields so that the resolved value is always
    // available when accessing requestInfo.body
    requestInfo.body = data;

    final filters = ruleFilter(e.app, collection, requestInfo, collection.updateRule);
    if (filters.isNotEmpty) {
      // refetch with access checks
      try {
        record = e.app.findRecordById(collection, recordId, filters);
      } on Exception catch (err) {
        throw firstApiError(err, e.notFoundError('', err));
      }
    }

    final RecordUpsert form = RecordUpsert(e.app, record);
    if (hasSuperuserAuth) form.grantSuperuserAccess();
    form.load(data);

    if (!form.hasManageAccess() && _canHaveManageAccess(requestInfo, collection)) {
      final SelectQuery manageRuleQuery = e.app
          .concurrentDB()
          .select(<String>['(1)'])
          .from(<String>[collection.name])
          .andWhere(hashExp(<String, Object?>{'${collection.name}.id': record.id}));
      if (_hasAuthManageAccess(e.app, requestInfo, collection, manageRuleQuery)) form.grantManagerAccess();
    }

    final _Finalizer finalizer = _Finalizer(optFinalizer);
    final RecordRequestEvent event = RecordRequestEvent(e)
      ..collection = collection
      ..record = record;

    await e.app
        .onRecordUpdateRequest()
        .trigger(
          event,
          (RecordRequestEvent e) =>
              _submit(e, form, 'Failed to update record.', finalizer, responseWriteAfterTx: responseWriteAfterTx),
        );

    // e.g. in case the regular hook chain was stopped and the finalizer cannot be executed as part of the last e.next() task
    await finalizer.call(e, event.record!);
  };

  static Future<void> Function(RequestEvent e) destroy({
    bool responseWriteAfterTx = true,
    RecordFinalizer? optFinalizer,
  }) => (RequestEvent e) async {
    final Collection collection = _collectionOf(e);
    if (collection.isView()) throw e.badRequestError('Unsupported collection type.');

    checkCollectionRateLimit(e, collection, const <String>['delete']);

    final String recordId = e.pathValue('id');
    if (recordId == '') throw e.notFoundError();

    final RequestInfo requestInfo = _requestInfo(e);
    if (!requestInfo.hasSuperuserAuth() && collection.deleteRule == null) {
      throw e.forbiddenError('Only superusers can perform this action.');
    }

    final Record record;
    try {
      record = e.app.findRecordById(
        collection,
        recordId,
        ruleFilter(e.app, collection, requestInfo, collection.deleteRule),
      );
    } on Exception catch (err) {
      throw e.notFoundError('', err);
    }

    final _Finalizer finalizer = _Finalizer(optFinalizer);
    final RecordRequestEvent event = RecordRequestEvent(e)
      ..collection = collection
      ..record = record;

    await e.app.onRecordDeleteRequest().trigger(event, (RecordRequestEvent e) async {
      try {
        await e.app.delete(e.record!);
      } on Exception catch (err) {
        throw firstApiError(
          err,
          e.badRequestError(
            'Failed to delete record. Make sure that the record is not part of a required relation reference.',
            err,
          ),
        );
      }
      await execAfterSuccessTx(e.app, () => e.noContent(204), checkTx: responseWriteAfterTx);
      await finalizer.call(e, e.record!);
    });

    // e.g. in case the regular hook chain was stopped and the finalizer cannot be executed as part of the last e.next() task
    await finalizer.call(e, event.record!);
  };
}

/// Runs after a record changed, with that record.
typedef RecordFinalizer = FutureOr<void> Function(Record record);

Collection _collectionOf(RequestEvent e) {
  try {
    return e.app.findCachedCollectionByNameOrId(e.pathValue('collection'));
  } on Exception catch (err) {
    throw e.notFoundError('Missing collection context.', err);
  }
}

RequestInfo _requestInfo(RequestEvent e) {
  try {
    return e.requestInfo();
  } on Exception catch (err) {
    throw firstApiError(err, e.badRequestError('', err));
  }
}

/// Enriches [records] and goes on with [then].
FutureOr<void> _enriched(RequestEvent e, List<Record> records, String failure, FutureOr<void> Function() then) {
  ApiError failed(Object err) => firstApiError(err, e.internalServerError(failure, err));

  final FutureOr<void> enriched;
  try {
    enriched = enrichRecords(e, records);
  } on Exception catch (err) {
    throw failed(err);
  }
  if (enriched is! Future<void>) return then();
  return enriched.onError<Exception>((Exception err, _) => throw failed(err)).then((_) => then());
}

final RateLimitRule _listTimingRateLimitRule = RateLimitRule(maxRequests: 3, duration: 3);

final Random _random = Random.secure();

Future<void> _randomizedThrottle(int softMax) =>
    Future<void>.delayed(Duration(milliseconds: _random.nextInt(softMax)));

/// The end of create and update: answers with the record and then calls the finalizer.
class _Finalizer {
  _Finalizer(this.fn);

  final RecordFinalizer? fn;
  bool _called = false;

  Future<void> call(RequestEvent e, Record record) async {
    if (fn == null || _called) return;
    _called = true;
    try {
      await fn!(record);
    } on Exception catch (err) {
      throw firstApiError(err, e.internalServerError('', err));
    }
  }
}

Future<void> _submit(
  RecordRequestEvent e,
  RecordUpsert form,
  String failure,
  _Finalizer finalizer, {
  required bool responseWriteAfterTx,
}) async {
  form
    ..app = e.app
    ..record = e.record!;
  try {
    await form.submit();
  } on Exception catch (err) {
    throw firstApiError(err, e.badRequestError(failure, err));
  }
  await _enriched(
    e,
    <Record>[e.record!],
    'Failed to enrich record',
    () => execAfterSuccessTx(e.app, () => e.json(200, e.record), checkTx: responseWriteAfterTx),
  );
  await finalizer.call(e, e.record!);
}

/// Checks the create rule against the new record, which is not in the database: the query reads it from a WITH table.
void _checkCreateRules(
  RequestEvent e,
  Collection collection,
  Record record,
  RequestInfo requestInfo,
  String createRule,
  RecordUpsert form,
) {
  final bool needsManage = !form.hasManageAccess() && _canHaveManageAccess(requestInfo, collection);
  if (createRule == '' && !needsManage) return;

  final Record dummy = record.clone();
  final String randomPart = '__pb_create__${pseudorandomString(6)}';

  // set an id if it doesn't have already
  // (the value doesn't matter; it is used only to minimize the breaking changes with earlier versions)
  if (dummy.id == '') dummy.id = '__temp_id__$randomPart';

  // unset the verified field to prevent manage API rule misuse in case the rule relies on it
  dummy.setVerified(false);

  // the hash of a new password is made with the save, and a rule can only ask if there is one
  for (final Field f in collection.fields) {
    final Object? raw = f is PasswordField ? dummy.getRaw(f.name) : null;
    if (raw is PasswordFieldValue && raw.isPending) dummy.setRaw(f.name, PasswordFieldValue.placeholder());
  }

  ApiError failed(String what, [Object? err]) =>
      e.badRequestError('Failed to create record', AppError('$what${err == null ? '' : ': $err'}', err));

  // export the dummy record data into db params
  final Map<String, Object?> export;
  try {
    export = dummy.dbExport(e.app);
  } on Exception catch (err) {
    throw failed('dummy DBExport error', err);
  }

  final Params params = <String, Object?>{};
  final List<String> selects = <String>[];
  export.forEach((String k, Object? v) {
    final String column = columnify(k); // columnify is just as extra measure in case of custom fields
    params['__pb_create__$column'] = v;
    selects.add('{:__pb_create__$column} AS [[$column]]');
  });

  // shallow clone the current collection
  final Collection dummyCollection = collection.shallowCopy()
    ..id = collection.id + randomPart
    ..name = collection.name + columnify(randomPart);
  final String withFrom = 'WITH {{${dummyCollection.name}}} as (SELECT ${selects.join(',')})';

  SelectQuery query() => e.app
      .concurrentDB()
      .select(<String>['(1)'])
      .preFragment(withFrom)
      .from(<String>[dummyCollection.name])
      .andBind(params);

  // check non-empty create rule
  if (createRule != '') {
    bool allowed;
    try {
      final SelectQuery q = query();
      applyRule(e.app, q, dummyCollection, requestInfo, createRule);
      allowed = q.limit(1).rows().isNotEmpty;
    } on Exception catch (err) {
      throw failed('create rule failure', err);
    }
    if (!allowed) throw failed('create rule failure');
  }

  // check for manage rule access
  if (needsManage && _hasAuthManageAccess(e.app, requestInfo, dummyCollection, query())) form.grantManagerAccess();
}

// -------------------------------------------------------------------

Map<String, Object?> _dataOf(RequestEvent e, Record record) {
  try {
    return recordDataFromRequest(e, record);
  } on Exception catch (err) {
    throw firstApiError(err, e.badRequestError('Failed to read the submitted data.', err));
  }
}

Map<String, Object?> recordDataFromRequest(RequestEvent e, Record record) {
  final RequestInfo info = e.requestInfo();

  // resolve regular fields
  Map<String, Object?> result = record.replaceModifiers(info.body);

  // resolve uploaded files
  final Map<String, List<filesystem.File>> uploadedFiles = extractUploadedFiles(e, record.collection(), '');
  if (uploadedFiles.isNotEmpty) {
    uploadedFiles.forEach((String k, List<filesystem.File> files) {
      result[k] = <Object?>[
        // if not remove/prepend/append -> merge with the submitted
        // info.body values to prevent accidental old files deletion
        if (info.body[k] != null && !k.startsWith('+') && !k.endsWith('+') && !k.endsWith('-'))
          ...toUniqueStringSlice(info.body[k]),
        ...files,
      ];
    });
    result = record.replaceModifiers(result);
  }

  // unset hidden fields for non-superusers
  if (!info.hasSuperuserAuth()) {
    final bool isAuth = record.collection().isAuth();
    for (final Field f in record.collection().fields) {
      // exception for the auth collection "password" field
      if (f.hidden && !(isAuth && f.name == fieldNamePassword)) result.remove(f.name);
    }
  }
  return result;
}

Map<String, List<filesystem.File>> extractUploadedFiles(RequestEvent re, Collection collection, String prefix) {
  final Map<String, List<filesystem.File>> result = <String, List<filesystem.File>>{};
  if (re.state.files == null && re.request.requestBody.kind != BodyKind.multipart) {
    return result; // not multipart/form-data request
  }

  for (final Field field in collection.fields) {
    if (field is! FileField) continue;
    // with the prepend and append modifiers
    for (final String key in <String>[field.name, '+${field.name}', '${field.name}+']) {
      final String k = prefix == '' ? key : '$prefix.$key';
      final List<filesystem.File> files = re.uploadedFiles(k);
      if (files.isNotEmpty) result[k] = files;
    }
  }
  return result;
}

/// False when [_hasAuthManageAccess] does not need its query.
bool _canHaveManageAccess(RequestInfo requestInfo, Collection collection) =>
    collection.isAuth() &&
    requestInfo.auth != null &&
    // only for superusers (manageRule can't be empty)
    (collection.manageRule ?? '') != '';

/// hasAuthManageAccess checks whether the client is allowed to have
/// [RecordUpsert] auth management permissions
/// (e.g. allowing to change system auth fields without oldPassword).
bool _hasAuthManageAccess(App app, RequestInfo requestInfo, Collection collection, SelectQuery query) {
  try {
    applyRule(app, query, collection, requestInfo, collection.manageRule!);
    return query.limit(1).rows().isNotEmpty;
  } on Exception catch (err) {
    app.logger().error('Manage rule build expression error', <Object?>['error', err, 'collectionId', collection.id]);
    return false;
  }
}
