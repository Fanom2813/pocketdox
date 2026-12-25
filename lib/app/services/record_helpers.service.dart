// Ported from: apis/record_helpers.go
//
// RecordAuthResponse, MFA and login alerts are in record_auth_response.dart.
import 'dart:async';

import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/errors.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/core/field_relation.dart';
import 'package:pocketdox/src/core/record_field_resolver.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/tools/dbx/dbx.dart';
import 'package:pocketdox/src/tools/hook/hook.dart';
import 'package:pocketdox/src/tools/hook/tagged.dart';
import 'package:pocketdox/src/tools/router/error.dart';
import 'package:pocketdox/src/tools/search/search.dart' show FilterData, filterQueryParam, sortQueryParam;

const String expandQueryParam = 'expand';
const String fieldsQueryParam = 'fields';

/// EnrichRecord parses the request context and enrich the provided record:
///   - expands relations (if defaultExpands and/or ?expand query param is set)
///   - ensures that the emails of the auth record and its expanded auth relations
///     are visible only for the current logged superuser, record owner or record with manage access
FutureOr<void> enrichRecord(RequestEvent e, Record record, [List<String> defaultExpands = const <String>[]]) =>
    enrichRecords(e, <Record>[record], defaultExpands);

/// EnrichRecords parses the request context and enriches the provided records:
///   - expands relations (if defaultExpands and/or ?expand query param is set)
///   - ensures that the emails of the auth records and their expanded auth relations
///     are visible only for the current logged superuser, record owner or record with manage access
///
/// Note: Expects all records to be from the same collection!
FutureOr<void> enrichRecords(
  RequestEvent e,
  List<Record> records, [
  List<String> defaultExpands = const <String>[],
]) {
  if (records.isEmpty) return null;

  final RequestInfo info = e.requestInfo();
  void warn(Object err) =>
      e.app.logger().warn('failed to apply default enriching', <Object?>['error', err]); // only log because it is not critical

  return triggerRecordEnrichHooks(e.app, info, records, () {
    final String param = info.query[expandQueryParam] ?? '';
    final List<String> expands = param == '' ? defaultExpands : <String>[...defaultExpands, ...param.split(',')];
    try {
      final FutureOr<void> r = _defaultEnrichRecords(e.app, info, records, expands);
      if (r is Future<void>) return r.onError<Exception>((Exception err, _) => warn(err));
    } on Exception catch (err) {
      warn(err);
    }
  });
}

/// Runs the enrich hooks of all [records] and then the [finalizer]. Every hook wraps the ones after it.
FutureOr<void> triggerRecordEnrichHooks(
  App app,
  RequestInfo requestInfo,
  List<Record> records,
  FutureOr<void> Function() finalizer,
) {
  if (records.isEmpty) return null;

  final TaggedHook<RecordEnrichEvent> enrichHook = app.onRecordEnrich();
  // without hooks there is nothing to run in between
  if (enrichHook.length() == 0) return finalizer();

  final List<Handler<RecordEnrichEvent>>? batchable = enrichHook.batchable;
  if (batchable != null) {
    final FutureOr<void> Function()? run = _batch(app, requestInfo, records, batchable, finalizer);
    if (run != null) return run();
  }

  // Go reuses one event. A hook in JavaScript can look at it after a later record started, so each record has its own.
  FutureOr<void> iterate(App current, int i) => enrichHook.trigger(
    RecordEnrichEvent()
      ..app = current
      ..requestInfo = requestInfo
      ..record = records[i],
    (RecordEnrichEvent ee) => i + 1 < records.length ? iterate(ee.app, i + 1) : finalizer(),
  );
  return iterate(app, 0);
}

/// All handlers for all [records] in one call of a script engine, or null when that is not possible.
FutureOr<void> Function()? _batch(
  App app,
  RequestInfo info,
  List<Record> records,
  List<Handler<RecordEnrichEvent>> all,
  FutureOr<void> Function() finalizer,
) {
  final Collection collection = records.first.collection();
  for (int i = 1; i < records.length; i++) {
    final Collection c = records[i].collection();
    if (!identical(c, collection) && c.id != collection.id) return null;
  }
  final List<String> tags = records.first.hookTags();
  final List<Object> handlers = <Object>[
    for (final Handler<RecordEnrichEvent> h in all)
      if (h.batchTags.isEmpty || h.batchTags.any(tags.contains)) h.batch!,
  ];
  if (handlers.isEmpty) return finalizer;
  if (handlers.length > EnrichBatcher.maxHandlers) return null;
  final EnrichBatcher batcher = (handlers.first as EnrichBatchHandler).batcher;
  if (handlers.any((Object h) => !identical((h as EnrichBatchHandler).batcher, batcher))) return null;
  return () => batcher.enrich(app, info, records, handlers, finalizer);
}

FutureOr<void> _defaultEnrichRecords(
  App app,
  RequestInfo requestInfo,
  List<Record> records,
  List<String> expands,
) {
  try {
    autoResolveRecordsFlags(app, records, requestInfo);
  } on Exception catch (err) {
    throw AppError('failed to resolve records flags: $err', err);
  }
  if (expands.isEmpty) return null;

  void check(Map<String, Object> failed) {
    if (failed.isEmpty) return;
    throw AppError(
      'failed to expand records: ${failed.entries.map((MapEntry<String, Object> f) => 'failed to expand "${f.key}": ${f.value}').join('\n')}',
    );
  }

  final FutureOr<Map<String, Object>> failed = app.expandRecords(records, expands, expandFetch(app, requestInfo));
  if (failed is Future<Map<String, Object>>) return failed.then(check);
  check(failed);
}

/// Adds the filter of an access [rule] to [q].
void applyRule(App app, SelectQuery q, Collection collection, RequestInfo requestInfo, String rule) {
  final RecordFieldResolver resolver = RecordFieldResolver(app, collection, requestInfo, true);
  q.andWhere(FilterData(rule).buildExpr(resolver));
  resolver.updateQuery(q);
}

/// The query filter of an access [rule]: nothing for superusers and for an empty rule.
List<QueryFilter> ruleFilter(App app, Collection collection, RequestInfo requestInfo, String? rule) =>
    requestInfo.hasSuperuserAuth() || rule == null || rule == ''
    ? const <QueryFilter>[]
    : <QueryFilter>[(SelectQuery q) => applyRule(app, q, collection, requestInfo, rule)];

/// expandFetch is the records fetch function that is used to expand related records.
ExpandFetchFunc expandFetch(App app, RequestInfo originalRequestInfo) {
  // shallow clone the provided request info to set an "expand" context
  final RequestInfo info = originalRequestInfo.withContext(requestInfoContextExpand);

  return (RelationField relField, List<String> relIds) {
    final Collection relCollection = app.findCachedCollectionByNameOrId(relField.collectionId);

    // superusers can access everything
    if (!info.hasSuperuserAuth()) {
      if (relField.hidden) throw AppError('only superusers can expand hidden field "${relField.name}"');
      if (relCollection.viewRule == null) {
        throw AppError('only superusers can view collection "${relCollection.name}" records');
      }
    }

    final List<Record> records = app.findRecordsByIds(
      relCollection,
      relIds,
      ruleFilter(app, relCollection, info, relCollection.viewRule),
    );

    final FutureOr<void> enriched = triggerRecordEnrichHooks(app, info, records, () {
      try {
        autoResolveRecordsFlags(app, records, info);
      } on Exception catch (err) {
        // non-critical error
        app.logger().warn('Failed to apply autoResolveRecordsFlags for the expanded records', <Object?>['error', err]);
      }
    });
    return enriched is Future<void> ? enriched.then((_) => records) : records;
  };
}

/// autoResolveRecordsFlags resolves various visibility flags of the provided records.
///
/// Currently it enables:
/// - export of hidden fields if the current auth model is a superuser
/// - email export ignoring the emailVisibity checks if the current auth model is superuser, owner or a "manager".
///
/// Note: Expects all records to be from the same collection!
void autoResolveRecordsFlags(App app, List<Record> records, RequestInfo requestInfo) {
  if (records.isEmpty) return; // nothing to resolve
  final Collection collection = records.first.collection();

  if (requestInfo.hasSuperuserAuth()) {
    final List<String> hiddenFields = collection.fields.fieldNames();
    for (final Record rec in records) {
      rec
        ..unhide(hiddenFields)
        ..ignoreEmailVisibility(true);
    }
  }

  // additional emailVisibility checks
  // ---------------------------------------------------------------
  if (!collection.isAuth()) return; // not auth collection records

  final Map<String, Record> mapped = <String, Record>{for (final Record r in records) r.id: r};
  mapped[requestInfo.auth?.id]?.ignoreEmailVisibility(true);

  final String? manageRule = collection.manageRule;
  if (manageRule == null || manageRule == '') return; // no manage rule to check

  // fetch the ids of the managed records
  final String idColumn = '${quoteSimpleColumnName(collection.name)}.id';
  final SelectQuery query = app
      .recordQuery(collection)
      .select(<String>[idColumn])
      .andWhere(inExp(idColumn, mapped.keys.toList()));
  applyRule(app, query, collection, requestInfo, manageRule);

  // ignore the email visibility check for the managed records
  for (final String id in query.column<String>()) {
    mapped[id]?.ignoreEmailVisibility(true);
  }
}

const List<String> _ruleQueryParams = <String>[filterQueryParam, sortQueryParam];
const List<String> _superuserOnlyRuleFields = <String>['@collection.', '@request.'];

/// checkForSuperuserOnlyRuleFields loosely checks and throws an error if
/// the provided RequestInfo contains rule fields that only the superuser can use.
void checkForSuperuserOnlyRuleFields(RequestInfo requestInfo) {
  if (requestInfo.query.isEmpty || requestInfo.hasSuperuserAuth()) return; // superuser or nothing to check

  for (final String param in _ruleQueryParams) {
    final String v = requestInfo.query[param] ?? '';
    if (v == '') continue;
    for (final String field in _superuserOnlyRuleFields) {
      if (v.contains(field)) throw newForbiddenError('Only superusers can filter by $field');
    }
  }
}

/// firstApiError returns the ApiError inside of [err], else [fallback]
/// (this is used usually to prevent unnecessary wraping and to allow bubling ApiError from nested hooks)
ApiError firstApiError(Object? err, [ApiError? fallback]) =>
    (err == null ? null : errorAs<ApiError>(err)) ?? fallback ?? newInternalServerError('', err);

/// execAfterSuccessTx ensures that fn is executed only after a successful transaction.
///
/// If the current app instance is not a transactional or checkTx is false,
/// then fn is directly executed.
///
/// It could be usually used to allow propagating an error or writing
/// custom response from within the wrapped transaction block.
FutureOr<void> execAfterSuccessTx(App app, FutureOr<void> Function() fn, {bool checkTx = true}) {
  final TxAppInfo? txInfo = app.txInfo();
  if (txInfo == null || !checkTx) return fn();
  txInfo.onComplete((Object? txErr) => txErr == null ? fn() : null);
}
