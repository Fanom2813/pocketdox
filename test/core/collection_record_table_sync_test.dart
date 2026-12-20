// Ported from: core/collection_record_table_sync_test.go
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/field_email.dart';
import 'package:pocketdox/src/core/field_file.dart';
import 'package:pocketdox/src/core/field_relation.dart';
import 'package:pocketdox/src/core/field_select.dart';
import 'package:pocketdox/src/core/field_text.dart';
import 'package:pocketdox/src/tools/dbx/dbx.dart';
import 'package:test/test.dart';

import '../support/test_app.dart';

typedef _SyncRecordTableSchema = ({
  String name,
  Collection newCollection,
  Collection? oldCollection,
  List<String> expectedColumns,
  int expectedIndexesCount,
});

int _getTotalViews(App app) {
  final QueryRows rows = app
      .db()
      .select(<String>['count(*)'])
      .from(<String>['sqlite_master'])
      .andWhere(newExp('sql is not null'))
      .andWhere(hashExp(<String, Object?>{'type': 'view'}))
      .rows();
  return (rows.rows.first.first as num).toInt();
}

void main() {
  group('SyncRecordTableSchema', () {
    // The scenarios share one app and run in order, like the sub-tests of Go (each one syncs the schema).
    late final TestApp app;
    late final Collection oldCollection;
    late final Collection updatedCollection;
    late final Collection baseCol;
    late final Collection authCol;
    late final List<_SyncRecordTableSchema> scenarios;

    setUpAll(() async {
      app = await newTestApp();

      oldCollection = app.findCollectionByNameOrId('demo2');
      updatedCollection = app.findCollectionByNameOrId('demo2');
      updatedCollection.name = 'demo_renamed';
      updatedCollection.fields.removeByName('active');
      updatedCollection.fields.add(EmailField()..name = 'new_field');
      updatedCollection.fields.add(
        EmailField()
          ..id = updatedCollection.fields.getByName('title')!.id
          ..name = 'title_renamed',
      );
      updatedCollection.indexes = <String>[
        'create index idx_title_renamed on anything (title_renamed)',
      ];

      baseCol = newBaseCollection('new_base');
      baseCol.fields.add(TextField()..name = 'test');

      authCol = newAuthCollection('new_auth');
      authCol.fields.add(TextField()..name = 'test');
      authCol.addIndex('idx_auth_test', false, 'email, id');

      scenarios = <_SyncRecordTableSchema>[
        (
          name: 'new base collection',
          newCollection: baseCol,
          oldCollection: null,
          expectedColumns: <String>['id', 'test'],
          expectedIndexesCount: 0,
        ),
        (
          name: 'new auth collection',
          newCollection: authCol,
          oldCollection: null,
          expectedColumns: <String>[
            'id',
            'test',
            'email',
            'verified',
            'emailVisibility',
            'tokenKey',
            'password',
          ],
          expectedIndexesCount: 3,
        ),
        (
          name: 'no changes',
          newCollection: oldCollection,
          oldCollection: oldCollection,
          expectedColumns: <String>[
            'id',
            'created',
            'updated',
            'title',
            'active',
          ],
          expectedIndexesCount: 3,
        ),
        (
          name: 'renamed table, deleted column, renamed columnd and new column',
          newCollection: updatedCollection,
          oldCollection: oldCollection,
          expectedColumns: <String>[
            'id',
            'created',
            'updated',
            'title_renamed',
            'new_field',
          ],
          expectedIndexesCount: 1,
        ),
      ];
    });
    tearDownAll(() => app.cleanup());

    for (int i = 0; i < 4; i++) {
      final List<String> names = <String>[
        'new base collection',
        'new auth collection',
        'no changes',
        'renamed table, deleted column, renamed columnd and new column',
      ];
      test(names[i], () async {
        final _SyncRecordTableSchema s = scenarios[i];

        await app.syncRecordTableSchema(s.newCollection, s.oldCollection);

        if (!app.hasTable(s.newCollection.name)) {
          fail('Expected table ${s.newCollection.name} to exist');
        }

        final List<String> cols = app.tableColumns(s.newCollection.name);
        if (cols.length != s.expectedColumns.length) {
          fail('Expected columns ${s.expectedColumns}, got $cols');
        }

        for (final String col in cols) {
          if (!s.expectedColumns.contains(col)) {
            fail('Couldn\'t find column $col in ${s.expectedColumns}');
          }
        }

        final Map<String, String> indexes = app.tableIndexes(
          s.newCollection.name,
        );

        final int totalIndexes = indexes.length;
        if (totalIndexes != s.expectedIndexesCount) {
          fail(
            'Expected ${s.expectedIndexesCount} indexes, got $totalIndexes:\n$indexes',
          );
        }
      });
    }
  });

  group('SingleVsMultipleValuesNormalization', () {
    late final TestApp app;
    late final Collection collection;
    late final List<TableInfoRow> tableInfo;

    setUpAll(() async {
      app = await newTestApp();

      collection = app.findCollectionByNameOrId('demo1');

      final int beforeTotalViews = _getTotalViews(app);

      // mock field changes
      (collection.fields.getByName('select_one')! as SelectField).maxSelect = 2;
      (collection.fields.getByName('select_many')! as SelectField).maxSelect =
          1;
      (collection.fields.getByName('file_one')! as FileField).maxSelect = 2;
      (collection.fields.getByName('file_many')! as FileField).maxSelect = 1;
      (collection.fields.getByName('rel_one')! as RelationField).maxSelect = 2;
      (collection.fields.getByName('rel_many')! as RelationField).maxSelect = 1;

      // new multivaluer field to check whether the array normalization
      // will be applied for already inserted data
      collection.fields.add(
        SelectField()
          ..name = 'new_multiple'
          ..values = <String>['a', 'b', 'c']
          ..maxSelect = 3,
      );

      await app.save(collection);

      // ensure that the views were reinserted
      final int afterTotalViews = _getTotalViews(app);
      if (afterTotalViews != beforeTotalViews) {
        fail('Expected total views $beforeTotalViews, got $afterTotalViews');
      }

      tableInfo = app.tableInfo(collection.name);
    });
    tearDownAll(() => app.cleanup());

    // check whether the columns DEFAULT definition was updated
    // ---------------------------------------------------------------
    final Map<String, String> tableInfoExpectations = <String, String>{
      'select_one': "'[]'",
      'select_many': "''",
      'file_one': "'[]'",
      'file_many': "''",
      'rel_one': "'[]'",
      'rel_many': "''",
      'new_multiple': "'[]'",
    };
    tableInfoExpectations.forEach((String col, String dflt) {
      test('check default for $col', () {
        TableInfoRow? row;
        for (final TableInfoRow r in tableInfo) {
          if (r.name == col) {
            row = r;
            break;
          }
        }
        if (row == null) {
          fail('Missing info for column "$col"');
        }

        final String? v = row.defaultValue;
        if (v != dflt) {
          fail('Expected default value $dflt, got $v');
        }
      });
    });

    // check whether the values were normalized
    // ---------------------------------------------------------------
    const List<String> columns = <String>[
      'select_one',
      'select_many',
      'file_one',
      'file_many',
      'rel_one',
      'rel_many',
      'new_multiple',
    ];

    final Map<String, List<String>> fieldsScenarios = <String, List<String>>{
      'imy661ixudk5izi': <String>['[]', '', '[]', '', '[]', '', '[]'],
      'al1h9ijdeojtsjy': <String>[
        '["optionB"]',
        'optionB',
        '["300_Jsjq7RdBgA.png"]',
        '',
        '["84nmscqy84lsi1t"]',
        'oap640cot4yru2s',
        '[]',
      ],
      '84nmscqy84lsi1t': <String>[
        '["optionB"]',
        'optionC',
        '["test_d61b33QdDU.txt"]',
        'test_tC1Yc87DfC.txt',
        '[]',
        'oap640cot4yru2s',
        '[]',
      ],
    };
    fieldsScenarios.forEach((String recordId, List<String> expected) {
      test('check fields for record $recordId', () {
        final QueryRows rows = app
            .db()
            .select(columns)
            .from(<String>[collection.name])
            .where(hashExp(<String, Object?>{'id': recordId}))
            .limit(1)
            .rows();
        if (rows.isEmpty) {
          fail('Failed to load record');
        }

        final List<String> result = <String>[
          for (final Object? v in rows.rows.first) '${v ?? ''}',
        ];

        final String encodedResult = result.join('|').toLowerCase();
        final String encodedExpectation = expected.join('|').toLowerCase();

        if (encodedExpectation != encodedResult) {
          fail('Expected \n$encodedExpectation, \ngot \n$encodedResult');
        }
      });
    });
  });

  test('DropIndexWithoutTableName', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    const String properIndex =
        'CREATE INDEX `new_test_idx2` ON `new_test` (`test`)';
    const String indexWithoutTableName =
        'CREATE INDEX `new_test_idx2` ON `` (`test`)';

    Collection dummyCollection = newBaseCollection('new_test');
    dummyCollection.fields.add(TextField()..name = 'test');
    dummyCollection.indexes = <String>[properIndex];

    await app.save(dummyCollection);

    // resave without table name but without hooks to avoid the normalizations
    dummyCollection.indexes[0] = indexWithoutTableName;
    await app.unsafeWithoutHooks().save(dummyCollection);

    dummyCollection = app.findCollectionByNameOrId(dummyCollection.name);

    // resave should normalize the index
    await app.save(dummyCollection);

    dummyCollection = app.findCollectionByNameOrId(dummyCollection.name);

    if (dummyCollection.indexes.length != 1 ||
        dummyCollection.indexes[0] != properIndex) {
      fail(
        'Expected exactly 1 index\n$properIndex\ngot\n${dummyCollection.indexes}',
      );
    }
  });
}
