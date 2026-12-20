// Ported from: tools/dbutils/index_test.go
import 'dart:convert';

import 'package:pocketdox/src/tools/dbutils/index.dart';
import 'package:test/test.dart';

void main() {
  group('ParseIndex', () {
    final List<(String, String, Index)> scenarios = <(String, String, Index)>[
      ('invalid', 'invalid', Index()),
      ('no names', 'create index on ()', Index()),
      ('invalid index name', 'create index a.b.c on ()', Index()),
      (
        'simple (multiple spaces as prefix, suffix, between the table and columns list)',
        '  create index indexname on tablename   (col1)  ',
        Index(
          indexName: 'indexname',
          tableName: 'tablename',
          columns: <IndexColumn>[IndexColumn(name: 'col1')],
        ),
      ),
      (
        'simple (no space between the table and the columns list)',
        'create index indexname on tablename(col1)',
        Index(
          indexName: 'indexname',
          tableName: 'tablename',
          columns: <IndexColumn>[IndexColumn(name: 'col1')],
        ),
      ),
      (
        'all fields',
        'CREATE UNIQUE INDEX IF NOT EXISTS "schemaname".[indexname] on \'tablename\' (\n\t\t\t\tcol0,\n\t\t\t\t`col1`,\n\t\t\t\tjson_extract("col2_multiline",\n "\$.a") asc,\n\t\t\t\t"col3" collate NOCASE,\n\t\t\t\t"col4" collate RTRIM desc\n\t\t\t) where cast(test1 as \nint) = 1 and test2 != \'\'',
        Index(
          unique: true,
          optional: true,
          schemaName: 'schemaname',
          indexName: 'indexname',
          tableName: 'tablename',
          columns: <IndexColumn>[
            IndexColumn(name: 'col0'),
            IndexColumn(name: 'col1'),
            IndexColumn(name: 'json_extract("col2_multiline",\n "\$.a")', sort: 'ASC'),
            IndexColumn(name: 'col3', collate: 'NOCASE'),
            IndexColumn(name: 'col4', collate: 'RTRIM', sort: 'DESC'),
          ],
          where: "cast(test1 as \nint) = 1 and test2 != ''",
        ),
      ),
    ];

    for (final (String name, String index, Index expected) in scenarios) {
      test(name, () {
        final Index result = parseIndex(index);

        expect(jsonEncode(result), jsonEncode(expected));
      });
    }
  });

  group('IndexIsValid', () {
    final List<(String, Index, bool)> scenarios = <(String, Index, bool)>[
      ('empty', Index(), false),
      ('no index name', Index(tableName: 'table', columns: <IndexColumn>[IndexColumn(name: 'col')]), false),
      ('no table name', Index(indexName: 'index', columns: <IndexColumn>[IndexColumn(name: 'col')]), false),
      ('no columns', Index(indexName: 'index', tableName: 'table'), false),
      (
        'min valid',
        Index(indexName: 'index', tableName: 'table', columns: <IndexColumn>[IndexColumn(name: 'col')]),
        true,
      ),
      (
        'all fields',
        Index(
          optional: true,
          unique: true,
          schemaName: 'schema',
          indexName: 'index',
          tableName: 'table',
          columns: <IndexColumn>[IndexColumn(name: 'col')],
          where: 'test = 1 OR test = 2',
        ),
        true,
      ),
    ];

    for (final (String name, Index index, bool expected) in scenarios) {
      test(name, () {
        expect(index.isValid(), expected);
      });
    }
  });

  group('IndexBuild', () {
    final List<(String, Index, String)> scenarios = <(String, Index, String)>[
      ('empty', Index(), ''),
      ('no index name', Index(tableName: 'table', columns: <IndexColumn>[IndexColumn(name: 'col')]), ''),
      ('no table name', Index(indexName: 'index', columns: <IndexColumn>[IndexColumn(name: 'col')]), ''),
      ('no columns', Index(indexName: 'index', tableName: 'table'), ''),
      (
        'min valid',
        Index(indexName: 'index', tableName: 'table', columns: <IndexColumn>[IndexColumn(name: 'col')]),
        'CREATE INDEX `index` ON `table` (`col`)',
      ),
      (
        'all fields',
        Index(
          optional: true,
          unique: true,
          schemaName: 'schema',
          indexName: 'index',
          tableName: 'table',
          columns: <IndexColumn>[
            IndexColumn(name: 'col1', collate: 'NOCASE', sort: 'asc'),
            IndexColumn(name: 'col2', sort: 'desc'),
            IndexColumn(name: 'json_extract("col3", "\$.a")', collate: 'NOCASE'),
          ],
          where: 'test = 1 OR test = 2',
        ),
        'CREATE UNIQUE INDEX IF NOT EXISTS `schema`.`index` ON `table` (\n  `col1` COLLATE NOCASE ASC,\n  `col2` DESC,\n  json_extract("col3", "\$.a") COLLATE NOCASE\n) WHERE test = 1 OR test = 2',
      ),
    ];

    for (final (String name, Index index, String expected) in scenarios) {
      test(name, () {
        expect(index.build(), expected);
      });
    }
  });

  group('HasSingleColumnUniqueIndex', () {
    final List<(String, String, List<String>, bool)> scenarios = <(String, String, List<String>, bool)>[
      ('empty indexes', 'test', <String>[], false),
      ('empty column', '', <String>["CREATE UNIQUE INDEX `index1` ON `example` (`test`)"], false),
      ('mismatched column', 'test', <String>["CREATE UNIQUE INDEX `index1` ON `example` (`test2`)"], false),
      ('non unique index', 'test', <String>["CREATE INDEX `index1` ON `example` (`test`)"], false),
      ('matching columnd and unique index', 'test', <String>["CREATE UNIQUE INDEX `index1` ON `example` (`test`)"], true),
      ('multiple columns', 'test', <String>["CREATE UNIQUE INDEX `index1` ON `example` (`test`, `test2`)"], false),
      ('multiple indexes', 'test', <String>["CREATE UNIQUE INDEX `index1` ON `example` (`test`, `test2`)", "CREATE UNIQUE INDEX `index2` ON `example` (`test`)"], true),
      ('partial unique index', 'test', <String>["CREATE UNIQUE INDEX `index` ON `example` (`test`) where test != ''"], true),
    ];

    for (final (String name, String column, List<String> indexes, bool expected) in scenarios) {
      test(name, () {
        expect(hasSingleColumnUniqueIndex(column, indexes), expected);
      });
    }
  });

  group('FindSingleColumnUniqueIndex', () {
    final List<(String, String, List<String>, bool)> scenarios = <(String, String, List<String>, bool)>[
      ('empty indexes', 'test', <String>[], false),
      ('empty column', '', <String>["CREATE UNIQUE INDEX `index1` ON `example` (`test`)"], false),
      ('mismatched column', 'test', <String>["CREATE UNIQUE INDEX `index1` ON `example` (`test2`)"], false),
      ('non unique index', 'test', <String>["CREATE INDEX `index1` ON `example` (`test`)"], false),
      ('matching columnd and unique index', 'test', <String>["CREATE UNIQUE INDEX `index1` ON `example` (`test`)"], true),
      ('multiple columns', 'test', <String>["CREATE UNIQUE INDEX `index1` ON `example` (`test`, `test2`)"], false),
      ('multiple indexes', 'test', <String>["CREATE UNIQUE INDEX `index1` ON `example` (`test`, `test2`)", "CREATE UNIQUE INDEX `index2` ON `example` (`test`)"], true),
      ('partial unique index', 'test', <String>["CREATE UNIQUE INDEX `index` ON `example` (`test`) where test != ''"], true),
    ];

    for (final (String name, String column, List<String> indexes, bool expected) in scenarios) {
      test(name, () {
        final Index? index = findSingleColumnUniqueIndex(indexes, column);
        final bool exists = index != null;
        expect(exists, expected);

        if (index != null) {
          expect(index.columns[0].name.toLowerCase(), column.toLowerCase(), reason: 'Expected to find column "$column" in $index');
        }
      });
    }
  });
}
