// Ported from: core/collection_query.go
import '../tools/dbx/dbx.dart';
import '../tools/types/types.dart';
import 'base.dart';
import 'collection_model.dart';
import 'db.dart';
import 'db_table.dart';
import 'db_tx.dart';
import 'errors.dart';
import 'field.dart';
import 'field_relation.dart';
import 'record_model.dart';
import 'record_query.dart';
import 'view.dart';

/// The collections of one isolate, with fast lookups.
class CollectionsCache {
  CollectionsCache(this.list);

  final List<Collection> list;

  late final Map<String, Collection> _byId = <String, Collection>{for (final Collection c in list) c.id: c};
  late final Map<String, Collection> _byName = <String, Collection>{
    for (final Collection c in list) c.name.toLowerCase(): c,
  };

  Collection? find(String nameOrId) => _byId[nameOrId] ?? _byName[nameOrId] ?? _byName[nameOrId.toLowerCase()];
}

extension AppCollections on BaseApp {
  /// CollectionQuery returns a new Collection select query.
  SelectQuery collectionQuery() => modelQuery(Collection());

  /// FindCollections finds all collections by the given type(s).
  ///
  /// If collectionTypes is not set, it returns all collections.
  ///
  /// Example:
  ///
  ///	app.findAllCollections() // all collections
  ///	app.findAllCollections(["auth", "view"]) // only auth and view collections
  List<Collection> findAllCollections([List<String> collectionTypes = const <String>[]]) {
    final SelectQuery q = collectionQuery();
    final List<String> types = collectionTypes.where((String t) => t != '').toSet().toList();
    if (types.isNotEmpty) q.andWhere(inExp('type', types));
    return q.orderBy(<String>['rowid ASC']).all().map(Collection.fromRow).toList();
  }

  /// ReloadCachedCollections fetches all collections and caches them into the app store.
  ///
  /// The other isolates reload them too, as Go has one cache for the whole process.
  void reloadCachedCollections() {
    loadCachedCollections();
    announceReload(collectionsVersion);
  }

  /// Like [reloadCachedCollections], for this isolate only.
  void loadCachedCollections() => cachedCollections = CollectionsCache(findAllCollections());

  /// FindCollectionByNameOrId finds a single collection by its name (case insensitive) or id.
  ///
  /// Throws a [NoRowsException] if there is none.
  Collection findCollectionByNameOrId(String nameOrId) => Collection.fromRow(
    collectionQuery()
        .andWhere(
          newExp('[[id]]={:id} OR LOWER([[name]])={:name}', <String, Object?>{
            'id': nameOrId,
            'name': nameOrId.toLowerCase(),
          }),
        )
        .limit(1)
        .one(),
  );

  /// Finds a single collection by its id only.
  Collection findCollectionById(String id) =>
      Collection.fromRow(collectionQuery().andWhere(hashExp(<String, Object?>{'id': id})).limit(1).one());

  /// FindCachedCollectionByNameOrId is similar to [findCollectionByNameOrId]
  /// but retrieves the Collection from the app cache instead of making a db call.
  ///
  /// NB! This method is suitable for read-only Collection operations.
  ///
  /// Throws a [NoRowsException] if no Collection is found for consistency
  /// with the [findCollectionByNameOrId] method.
  ///
  /// If you plan making changes to the returned Collection model,
  /// use [findCollectionByNameOrId] instead.
  ///
  /// Caveats:
  ///
  ///   - The returned Collection should be used only for read-only operations.
  ///     Avoid directly modifying the returned cached Collection as it will affect
  ///     the global cached value even if you don't persist the changes in the database!
  ///   - If you are updating a Collection in a transaction and then call this method before commit,
  ///     it'll return the cached Collection state and not the one from the uncommitted transaction.
  ///   - The cache is automatically updated on collections db change (create/update/delete).
  ///     To manually reload the cache you can call [reloadCachedCollections].
  Collection findCachedCollectionByNameOrId(String nameOrId) {
    final CollectionsCache? cache = cachedCollections;
    // cache is not initialized yet (eg. run in a system migration)
    if (cache == null) return findCollectionByNameOrId(nameOrId);
    return cache.find(nameOrId) ?? (throw const NoRowsException());
  }

  /// FindCollectionReferences returns information for all relation fields
  /// referencing the provided collection.
  ///
  /// If the provided collection has reference to itself then it will be
  /// also included in the result. To exclude it, pass the collection id
  /// as the excludeIds argument.
  Map<Collection, List<RelationField>> findCollectionReferences(
    Collection collection, [
    List<String> excludeIds = const <String>[],
  ]) => _references(findAllCollections(), collection, excludeIds);

  /// FindCachedCollectionReferences is similar to [findCollectionReferences]
  /// but retrieves the Collection from the app cache instead of making a db call.
  ///
  /// NB! This method is suitable for read-only Collection operations.
  /// See the caveats of [findCachedCollectionByNameOrId].
  Map<Collection, List<RelationField>> findCachedCollectionReferences(
    Collection collection, [
    List<String> excludeIds = const <String>[],
  ]) => _references(cachedCollections?.list ?? findAllCollections(), collection, excludeIds);

  Map<Collection, List<RelationField>> _references(
    List<Collection> collections,
    Collection collection,
    List<String> excludeIds,
  ) {
    final Map<Collection, List<RelationField>> result = Map<Collection, List<RelationField>>.identity();
    for (final Collection c in collections) {
      if (excludeIds.contains(c.id)) continue;
      for (final Field f in c.fields) {
        if (f is RelationField && f.collectionId == collection.id) (result[c] ??= <RelationField>[]).add(f);
      }
    }
    return result;
  }

  /// IsCollectionNameUnique checks that there is no existing collection
  /// with the provided name (case insensitive!).
  ///
  /// Note: case insensitive check because the name is used also as
  /// table name for the records.
  bool isCollectionNameUnique(String name, [List<String> excludeIds = const <String>[]]) {
    if (name == '') return false;
    final List<String> ids = excludeIds.where((String id) => id != '').toSet().toList();
    return !concurrentDB().exists(
      '_collections',
      and(<Expression?>[
        newExp('LOWER([[name]])={:name}', <String, Object?>{'name': name.toLowerCase()}),
        if (ids.isNotEmpty) notIn('id', ids),
      ]),
    );
  }

  /// TruncateCollection deletes all records associated with the provided collection.
  ///
  /// The truncate operation is executed in a single transaction,
  /// aka. either everything is deleted or none.
  ///
  /// Note that this method will also trigger the records related
  /// cascade and file delete actions.
  Future<void> truncateCollection(Collection collection) async {
    if (collection.isView()) {
      throw const AppError("view collections cannot be truncated since they don't store their own records");
    }
    await runInTransaction((App txApp) async {
      while (true) {
        final List<Record> records = txApp.recordQuery(collection).limit(500).records(collection);
        if (records.isEmpty) return;
        for (final Record record in records) {
          try {
            await txApp.delete(record);
          } on NoRowsException {
            // already deleted by a cascade
          }
        }
      }
    });
  }
}

// -------------------------------------------------------------------

/// normalizeViewQueryId wraps (if necessary) the provided view query
/// with a subselect to ensure that the id column is a text since
/// currently we don't support non-string model ids
/// (see https://ganigeorgiev.com/pocketbase/discussions/3110).
Future<String> normalizeViewQueryId(App app, String viewQuery) async {
  final String query = trimQuery(viewQuery);

  for (final TableInfoRow row in await getQueryTableInfo(app, query)) {
    if (row.name.toLowerCase() == fieldNameId && row.type.toUpperCase() == 'TEXT') return query; // no wrapping needed
  }

  // raw parse to preserve the columns order
  final String columns = <String>[
    for (final Identifier col in IdentifiersParser(query).columns)
      col.alias == fieldNameId ? 'CAST([[${col.alias}]] as TEXT) [[${col.alias}]]' : '[[${col.alias}]]',
  ].join(',');
  return 'SELECT $columns FROM ($query)';
}

/// resaveViewsWithChangedFields updates all view collections with changed fields.
Future<void> resaveViewsWithChangedFields(App app, [List<String> excludeIds = const <String>[]]) async {
  final List<Collection> collections = app
      .findAllCollections(<String>[collectionTypeView])
      .where((Collection c) => !excludeIds.contains(c.id))
      .toList();
  if (collections.isEmpty) return;

  await app.runInTransaction((App txApp) async {
    final List<Object> errors = <Object>[];
    for (final Collection collection in collections) {
      try {
        // generate new fields from the query
        final FieldsList newFields = await txApp.createViewFields(collection.viewQuery);
        // exclude the fields' ids from the comparison
        if (_withoutIds(newFields) == _withoutIds(collection.fields)) continue; // no changes
        await txApp.save(collection);
      } on Exception catch (e) {
        errors.add(AppError('[${collection.name}] $e', e));
      }
    }
    final Object? all = joinErrors(errors);
    if (all != null) throw all;
  });
}

String _withoutIds(FieldsList fields) =>
    encodeJson(<Object?>[for (final Field f in fields) f.toJson()..remove('id')]).toLowerCase();
