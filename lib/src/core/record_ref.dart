// Partial port of: core/auth_origin_model.go (missing: see auth_origin_model.dart)
//
// What the auth origin, external auth, MFA and OTP models share. Go repeats it in each of them.
import 'dart:async';

import '../tools/dbx/dbx.dart';
import '../tools/hook/hook.dart';
import '../tools/types/types.dart';
import '../tools/validation/validation.dart' as validation;
import 'base.dart';
import 'collection_model.dart';
import 'db.dart';
import 'errors.dart';
import 'events.dart';
import 'field.dart';
import 'record_model.dart';
import 'record_proxy.dart';

/// A proxy of a record that belongs to an auth record.
abstract class RecordRefProxy extends BaseRecordProxy implements PreValidator {
  RecordRefProxy([super.record]);

  /// The collection that the proxied record must have.
  String get collectionName;

  /// The name of the model in the error of [preValidate].
  String get modelName;

  @override
  void preValidate(App app) {
    if (proxyRecord()?.collection().name != collectionName) {
      throw AppError('missing or invalid $modelName ProxyRecord');
    }
  }

  /// CollectionRef returns the "collectionRef" field value.
  String collectionRef() => record.getString('collectionRef');

  /// SetCollectionRef updates the "collectionRef" record field value.
  void setCollectionRef(String collectionId) => record.set('collectionRef', collectionId);

  /// RecordRef returns the "recordRef" record field value.
  String recordRef() => record.getString('recordRef');

  /// SetRecordRef updates the "recordRef" record field value.
  void setRecordRef(String recordId) => record.set('recordRef', recordId);

  /// Created returns the "created" record field value.
  DateTimeValue created() => record.getDateTime('created');

  /// Updated returns the "updated" record field value.
  DateTimeValue updated() => record.getDateTime('updated');
}

/// A new record of [collectionName]. The models are used by the migrations too, when the collection may not be there yet.
Record newRefRecord(App app, String collectionName) {
  Collection c;
  try {
    c = app.findCachedCollectionByNameOrId(collectionName);
  } on NoRowsException {
    c = newBaseCollection('@__invalid__');
  }
  return newRecord(c);
}

extension AppRecordRefs on BaseApp {
  /// The records of [collectionName] that match [where], the newest first.
  List<Record> findRefs(String collectionName, Map<String, Object?> where) =>
      recordQuery(collectionName)
          .andWhere(hashExp(where))
          .orderBy(<String>['created DESC'])
          .records(getCollectionByModelOrIdentifier(this, collectionName));

  /// The records of [collectionName] that belong to [authRecord], the newest first.
  List<Record> findRefsByRecord(String collectionName, Record authRecord) => findRefs(collectionName, refsOf(authRecord));

  /// The record of [collectionName] that matches [where]. Throws a [NoRowsException] when there is none.
  Record findRef(String collectionName, Map<String, Object?> where) => recordQuery(
    collectionName,
  ).andWhere(hashExp(where)).limit(1).record(getCollectionByModelOrIdentifier(this, collectionName));

  /// Deletes every one of [records], also when some of them fail.
  Future<void> deleteRefs(List<Record> records) async {
    final List<Object> errs = <Object>[];
    for (final Record r in records) {
      try {
        await delete(r);
      } catch (e) {
        errs.add(e);
      }
    }
    final Object? err = joinErrors(errs);
    if (err != null) throw err;
  }

  /// Deletes the records of [collectionName] that are older than the [maxAge] of their auth collection.
  Future<void> deleteExpiredRefs(String collectionName, Duration Function(Collection c) maxAge) async {
    for (final Collection c in findAllCollections(<String>[collectionTypeAuth])) {
      final DateTimeValue minValidDate = DateTimeValue(DateTime.now().toUtc().subtract(maxAge(c)));
      final List<Record> items = recordQuery(collectionName)
          .andWhere(hashExp(<String, Object?>{'collectionRef': c.id}))
          .andWhere(newExp('[[created]] < {:date}', <String, Object?>{'date': minValidDate.toString()}))
          .records(getCollectionByModelOrIdentifier(this, collectionName));
      for (final Record item in items) {
        await delete(item);
      }
    }
  }
}

/// The reference fields for [authRecord].
Map<String, Object?> refsOf(Record authRecord) => <String, Object?>{
  'collectionRef': authRecord.collection().id,
  'recordRef': authRecord.id,
};

/// Checks the references of the [collectionName] records, and deletes them with their auth record or collection.
void recordRefHooks(BaseApp app, String collectionName, [List<String> optCollectionTypes = const <String>[]]) {
  Future<void> check(String field, Object? value, validation.RuleFunc rule) async {
    try {
      await validation.validate(value, <validation.Rule>[validation.required, validation.By(rule)]);
    } on Exception catch (e) {
      throw validation.ValidationErrors(<String, Object>{field: e});
    }
  }

  app.onRecordValidate(<String>[collectionName]).bind(
    Handler<RecordEvent>(
      func: (RecordEvent e) async {
        final String collectionId = e.record!.getString('collectionRef');
        await check('collectionRef', collectionId, validateCollectionId(e.app, optCollectionTypes));
        await check('recordRef', e.record!.getString('recordRef'), validateRecordId(e.app, collectionId));
        await e.next();
      },
      priority: 99,
    ),
  );

  // Runs the delete of [e] and then the one of the records with these references, all or nothing.
  Future<void> deleteWithRefs(AppEvent e, Map<String, Object?> refs) async {
    final App originalApp = e.app;
    try {
      await originalApp.runInTransaction((App txApp) async {
        e.app = txApp;
        await e.next();
        for (final Record r in txApp.findAllRecords(collectionName, <Expression>[hashExp(refs)])) {
          await txApp.delete(r);
        }
      });
    } finally {
      e.app = originalApp;
    }
  }

  bool skip(Collection c) =>
      c.name == collectionName || (optCollectionTypes.isNotEmpty && !optCollectionTypes.contains(c.type));

  // delete on collection ref delete
  app.onCollectionDeleteExecute().bind(
    Handler<CollectionEvent>(
      func: (CollectionEvent e) => skip(e.collection!)
          ? e.next()
          : deleteWithRefs(e, <String, Object?>{'collectionRef': e.collection!.id}),
      priority: 99,
    ),
  );

  // delete on record ref delete
  app.onRecordDeleteExecute().bind(
    Handler<RecordEvent>(
      func: (RecordEvent e) =>
          skip(e.record!.collection()) ? e.next() : deleteWithRefs(e, refsOf(e.record!)),
      priority: 99,
    ),
  );
}

/// Adds an hourly job that runs [cleanup].
void addCleanupJob(BaseApp app, String id, String what, Future<void> Function() cleanup) {
  app.cron().add(id, '0 * * * *', () async {
    try {
      await cleanup();
    } catch (err) {
      app.logger().warn('Failed to delete expired $what sessions', <Object?>['error', err]);
    }
  });
}

/// True when the password of the updated auth record of [e] has changed.
bool hasPasswordChange(RecordEvent e) {
  const String key = '$fieldNamePassword:hash';
  return e.record!.original().getString(key) != e.record!.getString(key);
}
