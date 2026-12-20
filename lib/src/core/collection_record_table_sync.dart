// Ported from: core/collection_record_table_sync.go
import '../tools/dbutils/dbutils.dart';
import '../tools/security/security.dart';
import '../tools/validation/validation.dart' show ValidationError, ValidationErrors;
import 'base.dart';
import 'collection_model.dart';
import 'db_table.dart';
import 'db_tx.dart';
import 'errors.dart';
import 'field.dart';
import 'view.dart';

extension AppTableSync on BaseApp {
  /// SyncRecordTableSchema compares the two provided collections
  /// and applies the necessary related record table changes.
  ///
  /// If oldCollection is null, then only newCollection is used to create the record table.
  ///
  /// This method is automatically invoked as part of a collection create/update/delete operation.
  Future<void> syncRecordTableSchema(Collection newCollection, Collection? oldCollection) async {
    if (newCollection.isView()) return; // nothing to sync since views don't have records table

    await runInTransaction((App txApp) async {
      // create
      // -----------------------------------------------------------
      if (oldCollection == null || !hasTable(oldCollection.name)) {
        await txApp.db().createTable(newCollection.name, <String, String>{
          // add fields definition
          for (final Field field in newCollection.fields) field.name: field.columnType(this),
        }).execute();
        await _createCollectionIndexes(txApp, newCollection);
        return;
      }

      // update
      // -----------------------------------------------------------
      final String oldTableName = oldCollection.name;
      final String newTableName = newCollection.name;
      final FieldsList oldFields = oldCollection.fields;
      final FieldsList newFields = newCollection.fields;

      final bool needTableRename = oldTableName.toLowerCase() != newTableName.toLowerCase();
      final bool needIndexesUpdate =
          needTableRename ||
          oldFields.toString() != newFields.toString() ||
          oldCollection.indexes.join('\n') != newCollection.indexes.join('\n');

      // drop old indexes (if any)
      if (needIndexesUpdate) await _dropCollectionIndexes(txApp, oldCollection);

      // check for renamed table
      if (needTableRename) {
        await txApp.db().renameTable('{{$oldTableName}}', '{{$newTableName}}').execute();
      }

      // check for deleted columns
      for (final Field oldField in oldFields) {
        if (newFields.getById(oldField.id) != null) continue; // exist
        await _wrap('drop', oldField, txApp.db().dropColumn(newTableName, oldField.name).execute);
      }

      // check for new or renamed columns
      final Map<String, String> toRename = <String, String>{};
      for (final Field field in newFields) {
        final Field? oldField = oldFields.getById(field.id);
        // Note:
        // We are using a temporary column name when adding or renaming columns
        // to ensure that there are no name collisions in case there is
        // names switch/reuse of existing columns (eg. name, title -> title, name).
        // This way we are always doing 1 more rename operation but it provides better less ambiguous experience.
        if (oldField == null) {
          final String tempName = field.name + pseudorandomString(5);
          toRename[tempName] = field.name;
          // add
          await _wrap('add', field, txApp.db().addColumn(newTableName, tempName, field.columnType(txApp)).execute);
        } else if (oldField.name != field.name) {
          final String tempName = field.name + pseudorandomString(5);
          toRename[tempName] = field.name;
          // rename
          await _wrap('rename', oldField, txApp.db().renameColumn(newTableName, oldField.name, tempName).execute);
        }
      }

      // set the actual columns name
      for (final MapEntry<String, String> e in toRename.entries) {
        await txApp.db().renameColumn(newTableName, e.key, e.value).execute();
      }

      await _normalizeSingleVsMultipleFieldChanges(txApp, newCollection, oldCollection);

      if (needIndexesUpdate) await _createCollectionIndexes(txApp, newCollection);
    });

    // run optimize per the SQLite recommendations
    // (https://www.sqlite.org/pragma.html#pragma_optimize)
    try {
      await nonconcurrentDB().newQuery('PRAGMA optimize').execute();
    } on Exception catch (e) {
      logger().warn('Failed to run PRAGMA optimize after record table sync', <Object?>['error', e]);
    }
  }
}

Future<void> _wrap(String action, Field field, dynamic Function() run) async {
  try {
    await run();
  } on Exception catch (e) {
    throw AppError('failed to $action column ${field.name} - $e', e);
  }
}

bool _isMultiple(Field? f) => f is MultiValuer && (f! as MultiValuer).isMultiple();

Future<void> _normalizeSingleVsMultipleFieldChanges(App txApp, Collection newCollection, Collection old) async {
  for (final Field newField in newCollection.fields) {
    // allow to continue even if there is no old field for the cases
    // when a new field is added and there are already inserted data
    final bool isNewMultiple = _isMultiple(newField);
    if (_isMultiple(old.fields.getById(newField.id)) == isNewMultiple) continue; // no change

    // -------------------------------------------------------
    // update the field column definition
    // -------------------------------------------------------

    // temporary drop all views to prevent reference errors during the columns renaming
    // (this is used as an "alternative" to the writable_schema PRAGMA)
    final List<List<Object?>> views = txApp
        .db()
        .newQuery("SELECT name, sql FROM sqlite_master WHERE sql IS NOT NULL AND type='view'")
        .rows()
        .rows;
    for (final List<Object?> view in views) {
      await txApp.deleteView(view[0]! as String);
    }

    final String table = newCollection.name;
    final String name = newField.name;
    final String temp = '_$name${pseudorandomString(5)}';

    // rename temporary the original column to something else to allow inserting a new one in its place
    await txApp.db().renameColumn(table, name, temp).execute();
    // reinsert the field column with the new type
    await txApp.db().addColumn(table, name, newField.columnType(txApp)).execute();

    // copy the normalized values
    await txApp
        .db()
        .newQuery(
          isNewMultiple
              // single -> multiple (convert to array)
              ? '''UPDATE {{$table}} set [[$name]] = (
                  CASE
                    WHEN COALESCE([[$temp]], '') = ''
                    THEN '[]'
                    ELSE (
                      CASE
                        WHEN json_valid([[$temp]]) AND json_type([[$temp]]) == 'array'
                        THEN [[$temp]]
                        ELSE json_array([[$temp]])
                      END
                    )
                  END
                )'''
              // multiple -> single (keep only the last element)
              //
              // note: for file fields the actual file objects are not
              // deleted allowing additional custom handling via migration
              : '''UPDATE {{$table}} set [[$name]] = (
                  CASE
                    WHEN COALESCE([[$temp]], '[]') = '[]'
                    THEN ''
                    ELSE (
                      CASE
                        WHEN json_valid([[$temp]]) AND json_type([[$temp]]) == 'array'
                        THEN COALESCE(json_extract([[$temp]], '\$[#-1]'), '')
                        ELSE [[$temp]]
                      END
                    )
                  END
                )''',
        )
        .execute();

    // drop the original column
    await txApp.db().dropColumn(table, temp).execute();

    // restore views
    for (final List<Object?> view in views) {
      await txApp.db().newQuery(view[1]! as String).execute();
    }
  }
}

Future<void> _dropCollectionIndexes(App txApp, Collection collection) async {
  if (collection.isView()) return; // views don't have indexes
  for (final String raw in collection.indexes) {
    final Index parsed = parseIndex(raw);
    // note: don't check IsValid because the index table name may not be populated
    // (https://ganigeorgiev.com/pocketbase/discussions/7689)
    if (parsed.indexName == '') throw AppError('failed to dop index - missing index name: $raw');
    await txApp.db().newQuery('DROP INDEX IF EXISTS [[${parsed.indexName}]]').execute();
  }
}

Future<void> _createCollectionIndexes(App txApp, Collection collection) async {
  if (collection.isView()) return; // views don't have indexes

  // upsert new indexes
  //
  // note: we are returning validation errors because the indexes cannot be
  //       easily validated in a form, aka. before persisting the related
  //       collection record table changes
  final ValidationErrors errs = ValidationErrors();
  for (final (int i, String idx) in collection.indexes.indexed) {
    final Index parsed = parseIndex(idx)
      // ensure that the index is always for the current collection
      ..tableName = collection.name;
    if (!parsed.isValid()) {
      errs['$i'] = const ValidationError('validation_invalid_index_expression', 'Invalid CREATE INDEX expression.');
      continue;
    }
    try {
      await txApp.db().newQuery(parsed.build()).execute();
    } on Exception catch (e) {
      errs['$i'] = ValidationError(
        'validation_invalid_index_expression',
        'Failed to create index ${parsed.indexName} - $e.',
      );
    }
  }
  if (errs.isNotEmpty) throw ValidationErrors(<String, Object?>{'indexes': errs});
}
