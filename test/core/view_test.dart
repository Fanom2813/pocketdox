// Ported from: core/view_test.go
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/field_number.dart';
import 'package:pocketdox/src/core/field_text.dart';
import 'package:pocketdox/src/core/field_url.dart';
import 'package:pocketdox/src/core/field_autodate.dart';
import 'package:pocketdox/src/core/field_bool.dart';
import 'package:pocketdox/src/core/field_date.dart';
import 'package:pocketdox/src/core/field_email.dart';
import 'package:pocketdox/src/core/field_file.dart';
import 'package:pocketdox/src/core/field_json.dart';
import 'package:pocketdox/src/core/field_relation.dart';
import 'package:pocketdox/src/core/field_select.dart';
import 'package:pocketdox/src/core/field.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/core/record_model_superusers.dart';
import 'package:pocketdox/src/tools/dbx/dbx.dart';
import 'package:test/test.dart';

import '../support/request.dart';
import '../support/test_app.dart';

void ensureNoTempViews(App app) {
  final DbRow row = app
      .db()
      .select(<String>['count(*)'])
      .from(<String>['sqlite_schema'])
      .andWhere(hashExp(<String, Object?>{'type': 'view'}))
      .andWhere(newExp(r"[[name]] LIKE '%\_temp\_%' ESCAPE '\'"))
      .limit(1)
      .one();
  final int total = row.values.first! as int;

  expect(total, 0, reason: 'Expected all temp views to be deleted, got $total');
}

void main() {
  test('DeleteView', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final List<({String viewName, bool expectError})>
    scenarios = <({String viewName, bool expectError})>[
      (viewName: '', expectError: true),
      (viewName: 'demo1', expectError: true), // not a view table
      (viewName: 'missing', expectError: false), // missing or already deleted
      (viewName: 'view1', expectError: false), // existing
      (
        viewName: 'VieW1',
        expectError: false,
      ), // view names are case insensitives
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final ({String viewName, bool expectError}) s = scenarios[i];
      final Object? err = await errOf(() => app.deleteView(s.viewName));

      final bool hasErr = err != null;
      expect(
        hasErr,
        s.expectError,
        reason:
            '[$i - "${s.viewName}"] Expected hasErr ${s.expectError}, got $hasErr ($err)',
      );
    }

    ensureNoTempViews(app);
  });

  group('SaveView', () {
    late TestApp app;
    setUpAll(() async => app = await newTestApp());
    tearDownAll(() async {
      ensureNoTempViews(app);
      await app.cleanup();
    });

    final List<
      ({
        String scenarioName,
        String viewName,
        String query,
        bool expectError,
        List<String> expectColumns,
      })
    >
    scenarios =
        <
          ({
            String scenarioName,
            String viewName,
            String query,
            bool expectError,
            List<String> expectColumns,
          })
        >[
          (
            scenarioName: 'empty name and query',
            viewName: '',
            query: '',
            expectError: true,
            expectColumns: <String>[],
          ),
          (
            scenarioName: 'empty name',
            viewName: '',
            query: 'select * from $collectionNameSuperusers',
            expectError: true,
            expectColumns: <String>[],
          ),
          (
            scenarioName: 'empty query',
            viewName: '123Test',
            query: '',
            expectError: true,
            expectColumns: <String>[],
          ),
          (
            scenarioName: 'invalid query',
            viewName: '123Test',
            query: '123 456',
            expectError: true,
            expectColumns: <String>[],
          ),
          (
            scenarioName: 'missing table',
            viewName: '123Test',
            query: 'select id from missing',
            expectError: true,
            expectColumns: <String>[],
          ),
          (
            scenarioName: 'non select query',
            viewName: '123Test',
            query: 'drop table $collectionNameSuperusers',
            expectError: true,
            expectColumns: <String>[],
          ),
          (
            scenarioName: 'multiple select queries',
            viewName: '123Test',
            query:
                'select *, count(id) as c  from $collectionNameSuperusers; select * from demo1;',
            expectError: true,
            expectColumns: <String>[],
          ),
          (
            scenarioName: 'try to break the parent parenthesis',
            viewName: '123Test',
            query:
                'select *, count(id) as c  from `$collectionNameSuperusers`)',
            expectError: true,
            expectColumns: <String>[],
          ),
          (
            scenarioName: 'simple select query (+ trimmed semicolon)',
            viewName: '123Test',
            query: ';select *, count(id) as c  from $collectionNameSuperusers;',
            expectError: false,
            expectColumns: <String>[
              'id',
              'created',
              'updated',
              'password',
              'tokenKey',
              'email',
              'emailVisibility',
              'verified',
              'c',
            ],
          ),
          (
            scenarioName: 'update old view with new query',
            viewName: '123Test',
            query: 'select 1 as test from $collectionNameSuperusers',
            expectError: false,
            expectColumns: <String>['test'],
          ),
        ];

    for (final ({
          String scenarioName,
          String viewName,
          String query,
          bool expectError,
          List<String> expectColumns,
        })
        s
        in scenarios) {
      test(s.scenarioName, () async {
        final Object? err = await errOf(
          () => app.saveView(s.viewName, s.query),
        );

        final bool hasErr = err != null;
        expect(
          hasErr,
          s.expectError,
          reason: 'Expected hasErr ${s.expectError}, got $hasErr ($err)',
        );

        if (hasErr) return;

        final List<TableInfoRow> infoRows = app.tableInfo(s.viewName);

        expect(
          infoRows.length,
          s.expectColumns.length,
          reason:
              'Expected ${s.expectColumns.length} columns, got ${infoRows.length}',
        );

        for (final TableInfoRow row in infoRows) {
          expect(
            s.expectColumns,
            contains(row.name),
            reason: 'Missing "${row.name}" column in ${s.expectColumns}',
          );
        }
      });
    }
  });

  test('CreateViewFieldsWithDiscardedNestedTransaction', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    await app.runInTransaction((App txApp) async {
      final Object? err = await errOf(
        () => txApp.createViewFields('select id from missing'),
      );
      expect(err, isNotNull, reason: 'Expected error, got nil');
    });

    ensureNoTempViews(app);
  });

  group('CreateViewFields', () {
    late TestApp app;
    setUpAll(() async => app = await newTestApp());
    tearDownAll(() async {
      ensureNoTempViews(app);
      await app.cleanup();
    });

    final List<
      ({
        String name,
        String query,
        bool expectError,
        Map<String, String>? expectFields,
      })
    >
    scenarios =
        <
          ({
            String name,
            String query,
            bool expectError,
            Map<String, String>? expectFields,
          })
        >[
          (
            name: 'empty query',
            query: '',
            expectError: true,
            expectFields: null,
          ),
          (
            name: 'invalid query',
            query: 'test 123456',
            expectError: true,
            expectFields: null,
          ),
          (
            name: 'missing table',
            query: 'select id from missing',
            expectError: true,
            expectFields: null,
          ),
          (
            name: 'query with wildcard column',
            query: 'select a.id, a.* from demo1 a',
            expectError: true,
            expectFields: null,
          ),
          (
            name: 'wrapped query with wildcard column',
            query: 'select * from (select 1 as id)',
            expectError: true,
            expectFields: null,
          ),
          (
            name: 'query without id',
            query: 'select text, url, created, updated from demo1',
            expectError: true,
            expectFields: null,
          ),
          (
            name: 'query with comments',
            query: '''
				select
				-- test single line
				demo1.id,
				demo1.text,
				/* multi
				 * line comment block */
				demo1.url, demo1.created, demo1.updated from/* inline comment block with no spaces between the identifiers */demo1
				-- comment before join
				join demo2 ON (
					-- comment inside join
					demo2.id = demo1.id
				)
				-- comment before where
				where (
					-- comment inside where
					demo2.id = demo1.id
				)
			''',
            expectError: false,
            expectFields: <String, String>{
              'id': fieldTypeText,
              'text': fieldTypeText,
              'url': fieldTypeURL,
              'created': fieldTypeAutodate,
              'updated': fieldTypeAutodate,
            },
          ),
          (
            name: 'query with all fields and quoted identifiers',
            query: '''
				select
					"id",
					"created",
					"updated",
					[text],
					`bool`,
					"url",
					"select_one",
					"select_many",
					"file_one",
					"demo1"."file_many",
					`demo1`.`number` number_alias,
					"email",
					"datetime",
					"json",
					"rel_one",
					"rel_many",
					'single_quoted_custom_literal' as 'single_quoted_column'
				from demo1
			''',
            expectError: false,
            expectFields: <String, String>{
              'id': fieldTypeText,
              'created': fieldTypeAutodate,
              'updated': fieldTypeAutodate,
              'text': fieldTypeText,
              'bool': fieldTypeBool,
              'url': fieldTypeURL,
              'select_one': fieldTypeSelect,
              'select_many': fieldTypeSelect,
              'file_one': fieldTypeFile,
              'file_many': fieldTypeFile,
              'number_alias': fieldTypeNumber,
              'email': fieldTypeEmail,
              'datetime': fieldTypeDate,
              'json': fieldTypeJSON,
              'rel_one': fieldTypeRelation,
              'rel_many': fieldTypeRelation,
              'single_quoted_column': fieldTypeJSON,
            },
          ),
          (
            name: 'query with indirect relations fields',
            query: 'select a.id, b.id as bid, b.created from demo1 as a left join demo2 b',
            expectError: false,
            expectFields: <String, String>{
              'id': fieldTypeText,
              'bid': fieldTypeRelation,
              'created': fieldTypeAutodate,
            },
          ),
          (
            name: 'query with multiple froms, joins and style of aliases',
            query:
                '''
				select
					a.id as id,
					b.id as bid,
					lj.id cid,
					ij.id as did,
					a.bool,
					$collectionNameSuperusers.id as eid,
					$collectionNameSuperusers.email
				from demo1 a, demo2 as b
				left join demo3 lj on lj.id = 123
				inner join demo4 as ij on ij.id = 123
				join $collectionNameSuperusers
				where 1=1
				group by a.id
				limit 10
			''',
            expectError: false,
            expectFields: <String, String>{
              'id': fieldTypeText,
              'bid': fieldTypeRelation,
              'cid': fieldTypeRelation,
              'did': fieldTypeRelation,
              'bool': fieldTypeBool,
              'eid': fieldTypeRelation,
              'email': fieldTypeEmail,
            },
          ),
          (
            name: 'query with casts',
            query: '''select
				a.id,
				count(a.id) count,
				cast(a.id as int) cast_int,
				cast(a.id as integer) cast_integer,
				cast(a.id as real) cast_real,
				cast(a.id as decimal) cast_decimal,
				cast(a.id as numeric) cast_numeric,
				cast(a.id as text) cast_text,
				cast(a.id as bool) cast_bool,
				cast(a.id as boolean) cast_boolean,
				avg(a.id) avg,
				sum(a.id) sum,
				total(a.id) total,
				min(a.id) min,
				max(a.id) max
			from demo1 a''',
            expectError: false,
            expectFields: <String, String>{
              'id': fieldTypeText,
              'count': fieldTypeNumber,
              'total': fieldTypeNumber,
              'cast_int': fieldTypeNumber,
              'cast_integer': fieldTypeNumber,
              'cast_real': fieldTypeNumber,
              'cast_decimal': fieldTypeNumber,
              'cast_numeric': fieldTypeNumber,
              'cast_text': fieldTypeText,
              'cast_bool': fieldTypeBool,
              'cast_boolean': fieldTypeBool,
              'sum': fieldTypeJSON,
              'avg': fieldTypeJSON,
              'min': fieldTypeJSON,
              'max': fieldTypeJSON,
            },
          ),
          (
            name: 'query with multiline cast',
            query: '''select
				id,
				cast(
					(
						case
							when count(a.id) = 1 then 21
							when count(a.id) = 2 then 18
							else 0
						end
					) as int
				) as cast_int
			from demo1 a''',
            expectError: false,
            expectFields: <String, String>{
              'id': fieldTypeText,
              'cast_int': fieldTypeNumber,
            },
          ),
          (
            name: 'query with case-insensitive and extra-spaced cast',
            query: '''select
				id,
				CaSt( a.id  aS iNt ) as cast_int
			from demo1 a''',
            expectError: false,
            expectFields: <String, String>{
              'id': fieldTypeText,
              'cast_int': fieldTypeNumber,
            },
          ),
          (
            name: 'query with reserved auth collection fields',
            query: '''
				select
					a.id,
					a.username,
					a.email,
					a.emailVisibility,
					a.verified,
					demo1.id relid
				from users a
				left join demo1
			''',
            expectError: false,
            expectFields: <String, String>{
              'id': fieldTypeText,
              'username': fieldTypeText,
              'email': fieldTypeEmail,
              'emailVisibility': fieldTypeBool,
              'verified': fieldTypeBool,
              'relid': fieldTypeRelation,
            },
          ),
          (
            name: 'query with unknown fields and aliases',
            query: '''select
				id,
				id as id2,
				text as text_alias,
				url as url_alias,
				"demo1"."bool" as bool_alias,
				number as number_alias,
				created created_alias,
				updated updated_alias,
				123 as custom
			from demo1''',
            expectError: false,
            expectFields: <String, String>{
              'id': fieldTypeText,
              'id2': fieldTypeRelation,
              'text_alias': fieldTypeText,
              'url_alias': fieldTypeURL,
              'bool_alias': fieldTypeBool,
              'number_alias': fieldTypeNumber,
              'created_alias': fieldTypeAutodate,
              'updated_alias': fieldTypeAutodate,
              'custom': fieldTypeJSON,
            },
          ),
          (
            name: 'query with distinct and reordered id column',
            query: '''select distinct
				id as id2,
				id,
				123 as custom
			from demo1''',
            expectError: false,
            expectFields: <String, String>{
              'id2': fieldTypeRelation,
              'id': fieldTypeText,
              'custom': fieldTypeJSON,
            },
          ),
          (
            name: 'query with aliasing the same field multiple times',
            query: '''select
				a.id as id,
				a.text as alias1,
				a.text as alias2,
				b.text as alias3,
				b.text as alias4
			from demo1 a
			left join demo1 as b''',
            expectError: false,
            expectFields: <String, String>{
              'id': fieldTypeText,
              'alias1': fieldTypeText,
              'alias2': fieldTypeText,
              'alias3': fieldTypeText,
              'alias4': fieldTypeText,
            },
          ),
        ];

    for (final ({
          String name,
          String query,
          bool expectError,
          Map<String, String>? expectFields,
        })
        s
        in scenarios) {
      test(s.name, () async {
        FieldsList? result;
        final Object? err = await errOf(
          () async => result = await app.createViewFields(s.query),
        );

        final bool hasErr = err != null;
        expect(
          hasErr,
          s.expectError,
          reason: 'Expected hasErr ${s.expectError}, got $hasErr ($err)',
        );

        if (hasErr) return;

        final Map<String, String> expectFields =
            s.expectFields ?? <String, String>{};
        expect(
          result!.length,
          expectFields.length,
          reason:
              'Expected ${expectFields.length} fields, got ${result!.length}: \n${result!.toJson()}',
        );

        for (final MapEntry<String, String> e in expectFields.entries) {
          final Field? field = result!.getByName(e.key);

          expect(
            field,
            isNotNull,
            reason: 'Expected to find field ${e.key}, got nil',
          );
          expect(
            field!.type(),
            e.value,
            reason:
                'Expected field ${e.key} to be "${e.value}", got "${field.type()}"',
          );
        }
      });
    }
  });

  group('CreateViewFieldsWithNumberOnlyInt', () {
    late TestApp app;
    late FieldsList result;
    setUpAll(() async {
      app = await newTestApp();

      const String sql = '''select
		a.id,
		count(a.id) count,
		total(a.id) total,
		cast(a.id as int) cast_int,
		cast(a.id as integer) cast_integer,
		cast(a.id as real) cast_real,
		cast(a.id as decimal) cast_decimal,
		cast(a.id as numeric) cast_numeric
	from demo1 a''';

      result = await app.createViewFields(sql);
    });
    tearDownAll(() => app.cleanup());

    final Map<String, bool> onlyInts = <String, bool>{
      'count': true,
      'total': false,
      'cast_int': true,
      'cast_integer': true,
      'cast_real': false,
      'cast_decimal': false,
      'cast_numeric': false,
    };

    test('total', () {
      final int totalExpected = onlyInts.length + 1;
      expect(
        result.length,
        totalExpected,
        reason: 'Expected $totalExpected, got ${result.length}',
      );
    });

    for (final String name in onlyInts.keys) {
      test(name, () {
        final Field f = result.getByName(name)!;

        expect(
          f,
          isA<NumberField>(),
          reason: 'Expected *core.NumberField, got $f',
        );

        final NumberField nf = f as NumberField;
        expect(
          nf.onlyInt,
          onlyInts[nf.name],
          reason: 'Expected OnlyInt ${onlyInts[nf.name]}, got ${nf.onlyInt}',
        );
      });
    }
  });

  group('FindRecordByViewFile', () {
    late TestApp app;
    const int totalLevels = 6;
    final List<Collection> mockCollections = <Collection>[];

    setUpAll(() async {
      app = await newTestApp();

      Collection prevCollection = app.findCollectionByNameOrId('demo1');

      // create collection view mocks
      String fileOneAlias = 'file_one one0';
      String fileManyAlias = 'file_many many0';
      for (int i = 0; i <= totalLevels; i++) {
        final Collection view = Collection()
          ..type = collectionTypeView
          ..name = '_test_view$i'
          ..viewQuery =
              'select id, $fileOneAlias, $fileManyAlias from ${prevCollection.name}';

        // save view
        await app.save(view);

        mockCollections.add(view);
        prevCollection = view;
        fileOneAlias = 'one$i one${i + 1}';
        fileManyAlias = 'many$i many${i + 1}';
      }
    });
    tearDownAll(() => app.cleanup());

    const String fileOneName = 'test_d61b33QdDU.txt';
    const String fileManyName = 'test_QZFjKjXchk.txt';
    const String expectedRecordId = '84nmscqy84lsi1t';

    // the collection names of the scenarios depend on the mock collections, so they are resolved lazily
    final List<
      ({
        String name,
        String Function() collectionNameOrId,
        String fileFieldName,
        String filename,
        bool expectError,
        String expectRecordId,
      })
    >
    scenarios =
        <
          ({
            String name,
            String Function() collectionNameOrId,
            String fileFieldName,
            String filename,
            bool expectError,
            String expectRecordId,
          })
        >[
          (
            name: 'missing collection',
            collectionNameOrId: () => 'missing',
            fileFieldName: 'a',
            filename: fileOneName,
            expectError: true,
            expectRecordId: '',
          ),
          (
            name: 'non-view collection',
            collectionNameOrId: () => 'demo1',
            fileFieldName: 'file_one',
            filename: fileOneName,
            expectError: true,
            expectRecordId: '',
          ),
          (
            name: 'view collection after the max recursion limit',
            collectionNameOrId: () => mockCollections[totalLevels - 1].name,
            fileFieldName: 'one${totalLevels - 1}',
            filename: fileOneName,
            expectError: true,
            expectRecordId: '',
          ),
          (
            name: 'first view collection (single file)',
            collectionNameOrId: () => mockCollections[0].name,
            fileFieldName: 'one0',
            filename: fileOneName,
            expectError: false,
            expectRecordId: expectedRecordId,
          ),
          (
            name: 'first view collection (many files)',
            collectionNameOrId: () => mockCollections[0].name,
            fileFieldName: 'many0',
            filename: fileManyName,
            expectError: false,
            expectRecordId: expectedRecordId,
          ),
          (
            name:
                'last view collection before the recursion limit (single file)',
            collectionNameOrId: () => mockCollections[totalLevels - 2].name,
            fileFieldName: 'one${totalLevels - 2}',
            filename: fileOneName,
            expectError: false,
            expectRecordId: expectedRecordId,
          ),
          (
            name:
                'last view collection before the recursion limit (many files)',
            collectionNameOrId: () => mockCollections[totalLevels - 2].name,
            fileFieldName: 'many${totalLevels - 2}',
            filename: fileManyName,
            expectError: false,
            expectRecordId: expectedRecordId,
          ),
        ];

    for (final ({
          String name,
          String Function() collectionNameOrId,
          String fileFieldName,
          String filename,
          bool expectError,
          String expectRecordId,
        })
        s
        in scenarios) {
      test(s.name, () async {
        Record? record;
        final Object? err = await errOf(
          () => record = app.findRecordByViewFile(
            s.collectionNameOrId(),
            s.fileFieldName,
            s.filename,
          ),
        );

        final bool hasErr = err != null;
        expect(
          hasErr,
          s.expectError,
          reason: 'Expected hasErr ${s.expectError}, got $hasErr ($err)',
        );

        if (hasErr) return;

        expect(
          record!.id,
          s.expectRecordId,
          reason:
              'Expected recordId "${s.expectRecordId}", got "${record!.id}"',
        );
      });
    }
  });

  group('DryRunView', () {
    late TestApp app;
    setUpAll(() async => app = await newTestApp());
    tearDownAll(() async {
      ensureNoTempViews(app);
      await app.cleanup();
    });

    final List<
      ({
        String name,
        String query,
        int sampleSize,
        bool expectError,
        Map<String, String>? expectFields,
        List<String>? expectSampleIds,
      })
    >
    scenarios =
        <
          ({
            String name,
            String query,
            int sampleSize,
            bool expectError,
            Map<String, String>? expectFields,
            List<String>? expectSampleIds,
          })
        >[
          (
            name: 'empty query',
            query: '',
            sampleSize: 10,
            expectError: true,
            expectFields: null,
            expectSampleIds: null,
          ),
          (
            name: 'non-select query',
            query: 'CREATE TABLE t1(x INT)',
            sampleSize: 10,
            expectError: true,
            expectFields: null,
            expectSampleIds: null,
          ),
          (
            name: 'multiple inline select statements',
            query: "select 'a' as id; select 'b' as id",
            sampleSize: 10,
            expectError: true,
            expectFields: null,
            expectSampleIds: null,
          ),
          (
            name: 'select with invalid formatted field name',
            query: "select 'a' as id, count(*)", // missing field alias
            sampleSize: 10,
            expectError: true,
            expectFields: null,
            expectSampleIds: null,
          ),
          (
            name: 'select resolving to records with missing id',
            query: "select id from (select 'a' as id UNION ALL select null as id UNION ALL select 'c' as id)",
            sampleSize: 10,
            expectError: true,
            expectFields: null,
            expectSampleIds: null,
          ),
          (
            name: 'select resolving to records with duplicated ids',
            query: "select id from (select 'a' as id UNION ALL select 'a' as id UNION ALL select 'c' as id)",
            sampleSize: 10,
            expectError: true,
            expectFields: null,
            expectSampleIds: null,
          ),
          (
            name: 'no sample size and valid select query but with invalid records result',
            query: "select id from (select 'a' as id UNION ALL select 'a' as id UNION ALL select 'c' as id)",
            sampleSize: 0,
            expectError:
                false, // still "valid" because there is no sample to check
            expectFields: <String, String>{'id': 'text'},
            expectSampleIds: null,
          ),
          (
            name: 'sample size < total select records',
            query: "select id from (select 'a' as id UNION ALL select 'b' as id UNION ALL select 'c' as id UNION ALL select 'd' as id)",
            sampleSize: 3,
            expectError: false,
            expectFields: <String, String>{'id': 'text'},
            expectSampleIds: <String>['a', 'b', 'c'],
          ),
        ];

    for (final ({
          String name,
          String query,
          int sampleSize,
          bool expectError,
          Map<String, String>? expectFields,
          List<String>? expectSampleIds,
        })
        s
        in scenarios) {
      test(s.name, () async {
        DryRunViewResult? result;
        final Object? err = await errOf(
          () async => result = await app.dryRunView(s.query, s.sampleSize),
        );

        final bool hasErr = err != null;
        expect(
          hasErr,
          s.expectError,
          reason: 'Expected hasErr ${s.expectError}, got $hasErr ($err)',
        );

        if (hasErr) return;

        // check fields
        // ---
        final Map<String, String> expectFields =
            s.expectFields ?? <String, String>{};
        expect(
          result!.fields.length,
          expectFields.length,
          reason:
              'Expected ${expectFields.length} fields, got ${result!.fields.length}: \n${result!.fields.toJson()}',
        );
        for (final MapEntry<String, String> e in expectFields.entries) {
          final Field? field = result!.fields.getByName(e.key);
          expect(
            field,
            isNotNull,
            reason: 'Expected to find field ${e.key}, got nil',
          );
          expect(
            field!.type(),
            e.value,
            reason:
                'Expected field ${e.key} to be "${e.value}", got "${field.type()}"',
          );
        }

        // check sample ids
        // ---
        final List<String> expectSampleIds = s.expectSampleIds ?? <String>[];
        expect(
          result!.sample.length,
          expectSampleIds.length,
          reason:
              'Expected ${expectSampleIds.length} sample records, got ${result!.sample.length}',
        );
        for (int i = 0; i < result!.sample.length; i++) {
          expect(
            result!.sample[i].id,
            expectSampleIds[i],
            reason: 'sample record id at $i',
          );
        }
      });
    }
  });
}
