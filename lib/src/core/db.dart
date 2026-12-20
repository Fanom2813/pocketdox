// Ported from: core/db.go
import 'dart:async';
import 'dart:convert';

import '../tools/cast.dart';
import '../tools/dbx/dbx.dart';
import '../tools/security/security.dart';
import '../tools/validation/validation.dart';
import 'base.dart';
import 'collection_model.dart';
import 'collection_query.dart';
import 'db_model.dart';
import 'errors.dart';
import 'events.dart';

const String idColumn = 'id';

/// The length of the default model id.
const int defaultIdLength = 15;

/// The characters set used for generating the default model id.
const String defaultIdAlphabet = 'abcdefghijklmnopqrstuvwxyz0123456789';

/// Validates the characters of a custom model id.
final RegExp defaultIdRegex = RegExp(r'^\w+$');

/// DBExporter defines an interface for custom DB data export.
/// Usually used as part of app.save.
abstract interface class DBExporter {
  /// Returns a key-value map with the data to be used when saving the model in the database.
  Map<String, Object?> dbExport(App app);
}

/// PreValidator defines an optional model interface for registering a
/// function that will run BEFORE firing the validation hooks (see app.validate).
abstract interface class PreValidator {
  FutureOr<void> preValidate(App app);
}

/// PostValidator defines an optional model interface for registering a
/// function that will run AFTER executing the validation hooks (see app.validate).
abstract interface class PostValidator {
  FutureOr<void> postValidate(App app);
}

/// Generates a default random id string (note: the generated random string is not intended for security purposes).
String generateDefaultRandomId() => pseudorandomStringWithAlphabet(defaultIdLength, defaultIdAlphabet);

final List<int> _crcTable = List<int>.generate(256, (int n) {
  for (int k = 0; k < 8; k++) {
    n = n.isOdd ? 0xEDB88320 ^ (n >>> 1) : n >>> 1;
  }
  return n;
});

/// The string's crc32 checksum as a decimal string.
String crc32Checksum(String str) {
  int c = 0xFFFFFFFF;
  for (final int b in utf8.encode(str)) {
    c = _crcTable[(c ^ b) & 0xFF] ^ (c >>> 8);
  }
  return '${c ^ 0xFFFFFFFF}';
}

extension AppDb on BaseApp {
  /// Creates a new preconfigured select data.db query with preset SELECT, FROM and other common fields
  /// based on the provided model.
  SelectQuery modelQuery(Model m) => _modelQuery(concurrentDB(), m);

  /// Same as [modelQuery], for the auxiliary.db.
  SelectQuery auxModelQuery(Model m) => _modelQuery(auxConcurrentDB(), m);

  SelectQuery _modelQuery(Builder db, Model m) {
    final String tableName = m.tableName();
    return db.select(<String>['{{$tableName}}.*']).from(<String>[tableName]);
  }

  /// Delete deletes the specified model from the regular app database.
  Future<void> delete(Model model) => _delete(model, false);

  /// AuxDelete deletes the specified model from the auxiliary database.
  Future<void> auxDelete(Model model) => _delete(model, true);

  Future<void> _delete(Model model, bool isForAuxDB) async {
    final ModelEvent event = ModelEvent()
      ..app = this
      ..type = modelEventTypeDelete
      ..model = model;

    try {
      await hooks.onModelDelete.trigger(event, (ModelEvent e) {
        final String pk = toStringValue(e.model!.lastSavedPK());
        if (pk == '') {
          throw AppError('the model can be deleted only if it is existing and has a non-empty primary key');
        }
        return e.app.hooks.onModelDeleteExecute.trigger(event, (ModelEvent e) {
          final Builder db = isForAuxDB ? e.app.auxNonconcurrentDB() : e.app.nonconcurrentDB();
          return db.delete(e.model!.tableName(), hashExp(<String, Object?>{idColumn: pk})).execute();
        });
      });
    } catch (err, st) {
      await _triggerError(hooks.onModelAfterDeleteError.trigger, event, err, st);
    }

    final TxAppInfo? tx = txInfo();
    if (tx == null) {
      await event.app.hooks.onModelAfterDeleteSuccess.trigger(event);
      return;
    }
    // postponed until the transaction completes
    tx.onComplete((Object? txErr) {
      event.app = tx.parent;
      return txErr == null
          ? hooks.onModelAfterDeleteSuccess.trigger(event)
          : hooks.onModelAfterDeleteError.trigger(ModelErrorEvent.from(event, txErr));
    });
  }

  /// Save validates and saves the specified model into the regular app database.
  ///
  /// If the app is in a transaction (aka. txInfo() != null), the after create/update success and error hooks
  /// run after the transaction completes.
  Future<void> save(Model model) => _save(model, true, false);

  /// SaveNoValidate saves the specified model into the regular app database without performing validations.
  Future<void> saveNoValidate(Model model) => _save(model, false, false);

  /// AuxSave validates and saves the specified model into the auxiliary app database.
  Future<void> auxSave(Model model) => _save(model, true, true);

  /// AuxSaveNoValidate saves the specified model into the auxiliary app database without performing validations.
  Future<void> auxSaveNoValidate(Model model) => _save(model, false, true);

  /// Validate triggers the onModelValidate hook for the specified model.
  Future<void> validate(Model model) async {
    if (model is PreValidator) {
      await (model as PreValidator).preValidate(this);
    }
    final ModelEvent event = ModelEvent()
      ..app = this
      ..type = modelEventTypeValidate
      ..model = model;
    final FutureOr<void> r = hooks.onModelValidate.trigger(event, (ModelEvent e) {
      final Model? m = e.model;
      if (m is! PostValidator) return e.next();
      final FutureOr<void> r = (m as PostValidator).postValidate(e.app);
      return r is Future<void> ? r.then((_) => e.next()) : e.next();
    });
    if (r is Future<void>) await r;
  }

  Future<void> _save(Model model, bool withValidations, bool isForAuxDB) async {
    final bool create = model.isNew();
    final ModelEvent event = ModelEvent()
      ..app = this
      ..type = create ? modelEventTypeCreate : modelEventTypeUpdate
      ..model = model;

    try {
      await (create ? hooks.onModelCreate : hooks.onModelUpdate).trigger(event, (ModelEvent e) async {
        // run validations (if any)
        if (withValidations) await e.app.validate(e.model!);

        // db write
        final HookSet h = e.app.hooks;
        await (create ? h.onModelCreateExecute : h.onModelUpdateExecute).trigger(event, (ModelEvent e) async {
          final Builder db = isForAuxDB ? e.app.auxNonconcurrentDB() : e.app.nonconcurrentDB();
          if (create) {
            await _insert(e.app, db, e.model!);
            e.model!.markAsNotNew();
          } else {
            await _update(e.app, db, e.model!);
          }
        });
      });
    } catch (err, st) {
      if (create) event.model!.markAsNew(); // reset "new" state
      await _triggerError(
        (create ? hooks.onModelAfterCreateError : hooks.onModelAfterUpdateError).trigger,
        event,
        err,
        st,
      );
    }

    final TxAppInfo? tx = txInfo();
    if (tx == null) {
      final HookSet h = event.app.hooks;
      final FutureOr<void> r = (create ? h.onModelAfterCreateSuccess : h.onModelAfterUpdateSuccess).trigger(event);
      if (r is Future<void>) await r;
      return;
    }
    // postponed until the transaction completes
    tx.onComplete((Object? txErr) {
      event.app = tx.parent;
      if (txErr == null) {
        return (create ? hooks.onModelAfterCreateSuccess : hooks.onModelAfterUpdateSuccess).trigger(event);
      }
      if (create) event.model!.markAsNew(); // reset "new" state
      return (create ? hooks.onModelAfterCreateError : hooks.onModelAfterUpdateError).trigger(
        ModelErrorEvent.from(event, txErr),
      );
    });
  }

  FutureOr<int> _insert(App app, Builder db, Model model) {
    final Map<String, Object?> data = _export(app, model);
    if (!data.containsKey(idColumn)) data[idColumn] = model.pk();
    if (toStringValue(data[idColumn]) == '') {
      throw AppError('empty primary key is not allowed when using the DBExporter interface');
    }
    return db.insert(model.tableName(), data).execute();
  }

  FutureOr<int> _update(App app, Builder db, Model model) {
    final Map<String, Object?> data = _export(app, model);
    // note: for now disallow primary key change for consistency with dbx.ModelQuery.Update()
    if (data[idColumn] != model.lastSavedPK()) {
      throw AppError('primary key change is not allowed');
    }
    return db
        .update(model.tableName(), data, hashExp(<String, Object?>{idColumn: model.lastSavedPK()}))
        .execute();
  }

  /// Runs the error hook and throws the original error, joined with the hook's own error when that fails too.
  Future<Never> _triggerError(
    FutureOr<void> Function(ModelErrorEvent e) trigger,
    ModelEvent event,
    Object err,
    StackTrace st,
  ) async {
    try {
      // replace with the initial app in case it was changed by the hook
      await trigger(ModelErrorEvent.from(event, err)..app = this);
    } catch (hookErr) {
      if (!identical(hookErr, err)) Error.throwWithStackTrace(joinErrors(<Object>[err, hookErr])!, st);
    }
    Error.throwWithStackTrace(err, st);
  }
}

Map<String, Object?> _export(App app, Model model) => switch (model) {
  final DBExporter m => m.dbExport(app),
  final RowModel m => m.toRow(),
  _ => throw AppError('${model.runtimeType} cannot be saved'),
};

/// Checks that the provided id is from an existing collection, optionally one of [optTypes].
void Function(Object? value) validateCollectionId(App app, [List<String> optTypes = const <String>[]]) =>
    (Object? value) {
      if (value is! String || value == '') return;
      final Collection c;
      try {
        c = app.findCollectionById(value);
      } on NoRowsException {
        throw ValidationError('validation_invalid_collection_id', 'Missing or invalid collection.');
      }
      if (optTypes.isNotEmpty && !optTypes.contains(c.type)) {
        throw ValidationError(
          'validation_invalid_collection_type',
          'Invalid collection type - must be ${optTypes.join(', ')}.',
        );
      }
    };

/// Checks that the provided id is of an existing record of [collectionNameOrId].
void Function(Object? value) validateRecordId(App app, String collectionNameOrId) => (Object? value) {
  if (value is! String || value == '') return;
  final Collection collection;
  try {
    collection = app.findCachedCollectionByNameOrId(collectionNameOrId);
  } on NoRowsException {
    throw ValidationError('validation_invalid_collection', 'Missing or invalid collection.');
  }
  if (!app.concurrentDB().exists(collection.name, hashExp(<String, Object?>{'id': value}))) {
    throw ValidationError('validation_invalid_record', 'Missing or invalid record.');
  }
};

extension BuilderExists on Builder {
  /// True when [table] has a row that matches [where].
  bool exists(String table, Expression where) {
    final QueryRows r = select(<String>['(1)']).from(<String>[table]).where(where).limit(1).rows();
    return r.rows.isNotEmpty;
  }
}
