// Ported from: core/db_table.go
import '../tools/cast.dart';
import '../tools/dbx/dbx.dart';
import 'base.dart';
import 'errors.dart';

class TableInfoRow {
  TableInfoRow({
    required this.pk,
    required this.index,
    required this.name,
    required this.type,
    required this.notNull,
    required this.defaultValue,
  });

  /// the `db:"pk"` tag has special semantic so we cannot rename
  /// the original field without specifying a custom mapper
  final int pk;
  final int index;
  final String name;
  final String type;
  final bool notNull;
  final String? defaultValue;
}

extension AppTables on BaseApp {
  /// TableColumns returns all column names of a single table by its name.
  List<String> tableColumns(String tableName) => <String>[
    for (final List<Object?> r
        in concurrentDB()
            .newQuery('SELECT name FROM PRAGMA_TABLE_INFO({:tableName})')
            .bind(<String, Object?>{'tableName': tableName})
            .rows()
            .rows)
      r[0]! as String,
  ];

  /// TableInfo returns the "table_info" pragma result for the specified table.
  List<TableInfoRow> tableInfo(String tableName) {
    final QueryRows q = concurrentDB()
        .newQuery('SELECT cid, name, type, "notnull", dflt_value, pk FROM PRAGMA_TABLE_INFO({:tableName})')
        .bind(<String, Object?>{'tableName': tableName})
        .rows();

    // mattn/go-sqlite3 doesn't throw an error on invalid or missing table
    // so we additionally have to check whether the loaded info result is nonempty
    if (q.rows.isEmpty) {
      throw AppError('empty table info probably due to invalid or missing table $tableName');
    }
    return <TableInfoRow>[
      for (final List<Object?> r in q.rows)
        TableInfoRow(
          index: toInt(r[0]),
          name: toStringValue(r[1]),
          type: toStringValue(r[2]),
          notNull: toBool(r[3]),
          defaultValue: r[4] as String?,
          pk: toInt(r[5]),
        ),
    ];
  }

  /// TableIndexes returns a name grouped map with all non empty index of the specified table.
  ///
  /// Note: This method doesn't return an error on nonexisting table.
  Map<String, String> tableIndexes(String tableName) => <String, String>{
    for (final List<Object?> r
        in concurrentDB()
            .newQuery(
              "SELECT name, sql FROM sqlite_master WHERE sql IS NOT NULL AND type='index' AND tbl_name={:tableName}",
            )
            .bind(<String, Object?>{'tableName': tableName})
            .rows()
            .rows)
      r[0]! as String: r[1]! as String,
  };

  /// DeleteTable drops the specified table.
  ///
  /// This method is a no-op if a table with the provided name doesn't exist.
  ///
  /// NB! Be aware that this method is vulnerable to SQL injection and the
  /// "dangerousTableName" argument must come only from trusted input!
  Future<void> deleteTable(String dangerousTableName) async {
    await nonconcurrentDB().newQuery('DROP TABLE IF EXISTS {{$dangerousTableName}}').execute();
  }

  /// HasTable checks if a table (or view) with the provided name exists (case insensitive).
  /// in the data.db.
  bool hasTable(String tableName) => _hasTable(concurrentDB(), tableName);

  /// AuxHasTable checks if a table (or view) with the provided name exists (case insensitive)
  /// in the auxiliary.db.
  bool auxHasTable(String tableName) => _hasTable(auxConcurrentDB(), tableName);

  bool _hasTable(Builder db, String tableName) => db
      .newQuery("SELECT 1 FROM sqlite_schema WHERE type IN ('table','view') AND LOWER(name)=LOWER({:tableName}) LIMIT 1")
      .bind(<String, Object?>{'tableName': tableName})
      .rows()
      .rows
      .isNotEmpty;

  /// Vacuum executes VACUUM on the data.db in order to reclaim unused data db disk space.
  Future<void> vacuum() async {
    await nonconcurrentDB().newQuery('VACUUM').execute();
  }

  /// AuxVacuum executes VACUUM on the auxiliary.db in order to reclaim unused auxiliary db disk space.
  Future<void> auxVacuum() async {
    await auxNonconcurrentDB().newQuery('VACUUM').execute();
  }
}
