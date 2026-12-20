// Ported from: migrations/1778828400_normalize_indexes.go
import '../core/base.dart';
import '../core/errors.dart';
import '../core/field.dart';
import '../tools/dbutils/dbutils.dart';

/// see https://github.com/pocketbase/pocketbase/discussions/7689
Future<void> normalizeIndexes(App txApp) async {
  for (final Collection collection in txApp.findAllCollections()) {
    // existing system collection indexes can't be modified and view don't have indexes
    if (collection.system || collection.isView()) continue;

    final Map<String, String> masterIndexes = txApp.tableIndexes(collection.name);

    // no indexes
    if (masterIndexes.isEmpty && collection.indexes.isEmpty) continue;

    // find missing master indexes
    final List<Index> missingIndexes = <Index>[];
    for (final String sql in masterIndexes.values) {
      final Index parsed = parseIndex(sql)
        ..schemaName = ''
        ..tableName = collection.name;
      // index already exists (if needed it will be normalized on resave)
      final bool exists = collection.indexes.any((String raw) {
        final String name = parseIndex(raw).indexName;
        return name != '' && name.toLowerCase() == parsed.indexName.toLowerCase();
      });
      if (!exists) missingIndexes.add(parsed);
    }

    for (final Index missing in missingIndexes) {
      final String missingSQL = missing.build();

      // it shouldn't be possible but for just in case if there is an edge case the regex doesn't cover
      if (missingSQL == '') throw AppError('failed to build sqlite_master index: ${missing.indexName}');

      // drop the missing index to recreate later
      try {
        await txApp.db().newQuery('DROP INDEX [[${missing.indexName}]]').execute();
      } catch (err) {
        throw AppError('failed to drop index ${missing.indexName}: $err', err);
      }

      // no recreate: duplicated single unique tokenKey or email
      // (auth collections are guaranteed to have them)
      if (collection.isAuth() && missing.unique && missing.columns.length == 1) {
        final String column = missing.columns.first.name.toLowerCase();
        if (column == fieldNameTokenKey.toLowerCase() || column == fieldNameEmail) continue;
      }

      // no recreate: the same index definition alreay exists
      // in the collection but with different name
      final bool same = collection.indexes.any((String raw) {
        final Index parsed = parseIndex(raw)
          ..indexName = missing.indexName
          ..schemaName = missing.schemaName
          ..tableName = missing.tableName;
        return missingSQL == parsed.build();
      });
      if (same) continue;

      // recreate: add the missing index to the collection list and
      // leave the user to decide whether they want to keep it or not
      // (the index could have been previously created externally, e.g. via the sqlite3 cli)
      collection.indexes = <String>[...collection.indexes, missingSQL];
    }

    // resave to trigger indexes normalization
    await txApp.save(collection);
  }
}
