// Ported from: tools/search/provider_test.go
//
// The Go test is internal (it reads p.page, p.perPage, p.sort, p.filter, p.skipTotal, p.countCol and the
// limits). The Dart Provider keeps them private, so they are checked through exec() and the executed SQL.
// The Go tests that scan into a slice use the hydrate callback.
// Go's "TestProviderExecEmptyQuery" passes a nil query: the Dart query is simply not set.
import 'package:pocketdox/src/tools/dbx/dbx.dart';
import 'package:pocketdox/src/tools/search/filter.dart';
import 'package:pocketdox/src/tools/search/provider.dart';
import 'package:pocketdox/src/tools/search/sort.dart';
import 'package:test/test.dart';

import '../../support/deterministic_json.dart';
import '../../support/search_helpers.dart';

/// Runs the provider against a recording executor that returns no rows
/// (state check helper, see the note on top).
({Result result, List<String> queries}) _run(Provider Function(TestFieldResolver r, SelectQuery q) configure) {
  final NullExecutor ex = NullExecutor();
  final SelectQuery query = Builder(ex).select(<String>['*']).from(<String>['test']);
  final Provider p = configure(TestFieldResolver(), query)..skipTotal(true);
  final Result result = p.exec();
  return (result: result, queries: ex.calledQueries);
}

/// The query part after FROM `test`.
String _tail(String sql) => sql.substring(sql.indexOf('FROM `test`') + 'FROM `test`'.length).trim();

void main() {
  test('NewProvider', () {
    final Result result = _run((TestFieldResolver r, SelectQuery q) => Provider(r).query(q)).result;

    expect(result.page, 1);
    expect(result.perPage, defaultPerPage);
    expect(defaultFilterExprLimit, 200);
    expect(defaultSortExprLimit, 8);
  });

  group('MaxFilterExprLimit', () {
    for (final int val in <int>[0, -10, 10]) {
      test('max_$val', () {
        final bool expectError = val <= 0;
        bool hasErr = false;
        try {
          _run((TestFieldResolver r, SelectQuery q) => Provider(r).query(q).maxFilterExprLimit(val).filter(<FilterData>[const FilterData('1 = 1')]));
        } on Object {
          hasErr = true;
        }

        expect(hasErr, expectError);
      });
    }
  });

  group('MaxSortExprLimit', () {
    for (final int val in <int>[0, -10, 10]) {
      test('max_$val', () {
        final bool expectError = val <= 0;
        bool hasErr = false;
        try {
          _run((TestFieldResolver r, SelectQuery q) => Provider(r).query(q).maxSortExprLimit(val).sort(<SortField>[const SortField('test1', sortAsc)]));
        } on Object {
          hasErr = true;
        }

        expect(hasErr, expectError);
      });
    }
  });

  test('ProviderQuery', () {
    final NullExecutor ex = NullExecutor();
    final SelectQuery query = Builder(ex).select(<String>['id']).from(<String>['test']);
    final String querySql = query.toQuery().sql;

    Provider(TestFieldResolver()).query(query).skipTotal(true).exec();

    // the provider executes a clone with the pagination added
    expect(ex.calledQueries.single, startsWith(querySql));
  });

  test('ProviderSkipTotal', () {
    // the default skipTotal is false (a count query is executed)
    final NullExecutor ex = NullExecutor();
    final SelectQuery query = Builder(ex).select(<String>['*']).from(<String>['test']);
    final Provider p = Provider(TestFieldResolver()).query(query);

    p.skipTotal(true);
    p.exec();

    expect(ex.calledQueries.length, 1);
  });

  test('ProviderCountCol', () {
    final TestDb testDb = createTestDb();
    final SelectQuery query = testDb.builder.select(<String>['*']).from(<String>['test']);

    Provider(TestFieldResolver()).query(query).exec(testTableStructs);
    expect(testDb.db.calledQueries.first, contains('COUNT(DISTINCT `test`.`id`)'));

    testDb.db.calledQueries = <String>[];
    Provider(TestFieldResolver()).query(query).countCol('test1').exec(testTableStructs);
    expect(testDb.db.calledQueries.first, contains('COUNT(DISTINCT `test`.`test1`)'));
  });

  test('ProviderPage', () {
    final Result result = _run((TestFieldResolver r, SelectQuery q) => Provider(r).query(q).page(10)).result;

    expect(result.page, 10);
  });

  test('ProviderPerPage', () {
    final Result result = _run((TestFieldResolver r, SelectQuery q) => Provider(r).query(q).perPage(456)).result;

    expect(result.perPage, 456);
  });

  test('ProviderSort', () {
    final List<SortField> initialSort = <SortField>[const SortField('test1', sortAsc), const SortField('test2', sortAsc)];

    final List<String> queries = _run(
      (TestFieldResolver r, SelectQuery q) => Provider(r).query(q).sort(initialSort).addSort(const SortField('test3', sortDesc)),
    ).queries;

    expect(_tail(queries.single), contains('ORDER BY `test1` ASC, `test2` ASC, `test3` DESC'));
  });

  test('ProviderFilter', () {
    final List<FilterData> initialFilter = <FilterData>[const FilterData('test1 > 1'), const FilterData('test2 > 2')];

    final List<String> queries = _run(
      (TestFieldResolver r, SelectQuery q) => Provider(r).query(q).filter(initialFilter).addFilter(const FilterData('test3 > 3')),
    ).queries;

    expect(_tail(queries.single), contains('WHERE ((test1 > 1) AND (test2 > 2)) AND (test3 > 3)'));
  });

  group('ProviderParse', () {
    const int initialPage = 2;
    const int initialPerPage = 123;
    final List<SortField> initialSort = <SortField>[const SortField('test1', sortAsc), const SortField('test2', sortAsc)];
    final List<FilterData> initialFilter = <FilterData>[const FilterData('test1 > 1'), const FilterData('test2 > 2')];

    const String baseSort = 'ORDER BY `test1` ASC, `test2` ASC';
    const String baseFilter = 'WHERE (test1 > 1) AND (test2 > 2)';

    final List<(String, bool, int, int, String, String)> scenarios = <(String, bool, int, int, String, String)>[
      // empty
      ('', false, initialPage, initialPerPage, baseSort, baseFilter),
      // invalid query
      ('invalid;', true, initialPage, initialPerPage, baseSort, baseFilter),
      // invalid page
      ('page=a', true, initialPage, initialPerPage, baseSort, baseFilter),
      // invalid perPage
      ('perPage=a', true, initialPage, initialPerPage, baseSort, baseFilter),
      // valid query parameters
      (
        'page=3&perPage=456&filter=test3 > 3&sort=-a,b,+c&other=123',
        false,
        3,
        456,
        'ORDER BY `test1` ASC, `test2` ASC, `a` DESC, `b` ASC, `c` ASC',
        'WHERE ((test1 > 1) AND (test2 > 2)) AND (test3 > 3)',
      ),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (String query, bool expectError, int expectPage, int expectPerPage, String expectSort, String expectFilter) = scenarios[i];
      test('${i}_$query', () {
        final NullExecutor ex = NullExecutor();
        final SelectQuery q = Builder(ex).select(<String>['*']).from(<String>['test']);
        final Provider p = Provider(TestFieldResolver())
            .query(q)
            .page(initialPage)
            .perPage(initialPerPage)
            .sort(initialSort)
            .filter(initialFilter)
            .skipTotal(true);

        bool hasErr = false;
        try {
          p.parse(query);
        } on Object {
          hasErr = true;
        }

        expect(hasErr, expectError);

        final Result result = p.exec();

        expect(result.page, expectPage);
        expect(result.perPage, expectPerPage);

        final String sql = _tail(ex.calledQueries.single);
        expect(sql, contains(expectSort));
        expect(sql, contains(expectFilter));
      });
    }
  });

  test('ProviderExecEmptyQuery', () {
    final Provider p = Provider(TestFieldResolver());

    expect(() => p.exec(), throwsA(errEmptyQuery));
  });

  group('ProviderExecNonEmptyQuery', () {
    final String maxPerPageStr = '$maxPerPage';

    final List<
      ({
        String name,
        int page,
        int perPage,
        List<SortField> sort,
        List<FilterData> filter,
        bool skipTotal,
        bool expectError,
        String expectResult,
        List<String>? expectQueries,
      })
    >
    scenarios = <({String name, int page, int perPage, List<SortField> sort, List<FilterData> filter, bool skipTotal, bool expectError, String expectResult, List<String>? expectQueries})>[
      (
        name: 'page normalization',
        page: -1,
        perPage: 10,
        sort: <SortField>[],
        filter: <FilterData>[],
        skipTotal: false,
        expectError: false,
        expectResult: '{"items":[{"test1":1,"test2":"test2.1","test3":""},{"test1":2,"test2":"test2.2","test3":""}],"page":1,"perPage":10,"totalItems":2,"totalPages":1}',
        expectQueries: <String>[
          'SELECT COUNT(DISTINCT `test`.`id`) FROM `test` WHERE NOT (`test1` IS NULL)',
          'SELECT * FROM `test` WHERE NOT (`test1` IS NULL) ORDER BY `test1` ASC LIMIT 10',
        ],
      ),
      (
        name: 'perPage normalization',
        page: 10,
        perPage: 0, // fallback to default
        sort: <SortField>[],
        filter: <FilterData>[],
        skipTotal: false,
        expectError: false,
        expectResult: '{"items":[],"page":10,"perPage":30,"totalItems":2,"totalPages":1}',
        expectQueries: <String>[
          'SELECT COUNT(DISTINCT `test`.`id`) FROM `test` WHERE NOT (`test1` IS NULL)',
          'SELECT * FROM `test` WHERE NOT (`test1` IS NULL) ORDER BY `test1` ASC LIMIT 30 OFFSET 270',
        ],
      ),
      (
        name: 'invalid sort field',
        page: 1,
        perPage: 10,
        sort: <SortField>[const SortField('unknown', sortAsc)],
        filter: <FilterData>[],
        skipTotal: false,
        expectError: true,
        expectResult: '',
        expectQueries: null,
      ),
      (
        name: 'invalid filter',
        page: 1,
        perPage: 10,
        sort: <SortField>[],
        filter: <FilterData>[const FilterData("test2 = 'test2.1'"), const FilterData('invalid')],
        skipTotal: false,
        expectError: true,
        expectResult: '',
        expectQueries: null,
      ),
      (
        name: 'valid sort and filter fields',
        page: 1,
        perPage: 5555, // will be limited by MaxPerPage
        sort: <SortField>[const SortField('test2', sortDesc)],
        filter: <FilterData>[const FilterData('test2 != null'), const FilterData('test1 >= 2')],
        skipTotal: false,
        expectError: false,
        expectResult: '{"items":[{"test1":2,"test2":"test2.2","test3":""}],"page":1,"perPage":$maxPerPageStr,"totalItems":1,"totalPages":1}',
        expectQueries: <String>[
          "SELECT COUNT(DISTINCT `test`.`id`) FROM `test` WHERE ((NOT (`test1` IS NULL)) AND (((test2 IS NOT '' AND test2 IS NOT NULL)))) AND (test1 >= 2)",
          "SELECT * FROM `test` WHERE ((NOT (`test1` IS NULL)) AND (((test2 IS NOT '' AND test2 IS NOT NULL)))) AND (test1 >= 2) ORDER BY `test1` ASC, `test2` DESC LIMIT $maxPerPageStr",
        ],
      ),
      (
        name: 'valid sort and filter fields (skipTotal=1)',
        page: 1,
        perPage: 5555, // will be limited by MaxPerPage
        sort: <SortField>[const SortField('test2', sortDesc)],
        filter: <FilterData>[const FilterData('test2 != null'), const FilterData('test1 >= 2')],
        skipTotal: true,
        expectError: false,
        expectResult: '{"items":[{"test1":2,"test2":"test2.2","test3":""}],"page":1,"perPage":$maxPerPageStr,"totalItems":-1,"totalPages":-1}',
        expectQueries: <String>[
          "SELECT * FROM `test` WHERE ((NOT (`test1` IS NULL)) AND (((test2 IS NOT '' AND test2 IS NOT NULL)))) AND (test1 >= 2) ORDER BY `test1` ASC, `test2` DESC LIMIT $maxPerPageStr",
        ],
      ),
      (
        name: 'valid sort and filter fields (zero results)',
        page: 1,
        perPage: 10,
        sort: <SortField>[const SortField('test3', sortAsc)],
        filter: <FilterData>[const FilterData("test3 != ''")],
        skipTotal: false,
        expectError: false,
        expectResult: '{"items":[],"page":1,"perPage":10,"totalItems":0,"totalPages":0}',
        expectQueries: <String>[
          "SELECT COUNT(DISTINCT `test`.`id`) FROM `test` WHERE (NOT (`test1` IS NULL)) AND (((test3 IS NOT '' AND test3 IS NOT NULL)))",
          "SELECT * FROM `test` WHERE (NOT (`test1` IS NULL)) AND (((test3 IS NOT '' AND test3 IS NOT NULL))) ORDER BY `test1` ASC, `test3` ASC LIMIT 10",
        ],
      ),
      (
        name: 'valid sort and filter fields (zero results; skipTotal=1)',
        page: 1,
        perPage: 10,
        sort: <SortField>[const SortField('test3', sortAsc)],
        filter: <FilterData>[const FilterData("test3 != ''")],
        skipTotal: true,
        expectError: false,
        expectResult: '{"items":[],"page":1,"perPage":10,"totalItems":-1,"totalPages":-1}',
        expectQueries: <String>[
          "SELECT * FROM `test` WHERE (NOT (`test1` IS NULL)) AND (((test3 IS NOT '' AND test3 IS NOT NULL))) ORDER BY `test1` ASC, `test3` ASC LIMIT 10",
        ],
      ),
      (
        name: 'pagination test',
        page: 2,
        perPage: 1,
        sort: <SortField>[],
        filter: <FilterData>[],
        skipTotal: false,
        expectError: false,
        expectResult: '{"items":[{"test1":2,"test2":"test2.2","test3":""}],"page":2,"perPage":1,"totalItems":2,"totalPages":2}',
        expectQueries: <String>[
          'SELECT COUNT(DISTINCT `test`.`id`) FROM `test` WHERE NOT (`test1` IS NULL)',
          'SELECT * FROM `test` WHERE NOT (`test1` IS NULL) ORDER BY `test1` ASC LIMIT 1 OFFSET 1',
        ],
      ),
      (
        name: 'pagination test (skipTotal=1)',
        page: 2,
        perPage: 1,
        sort: <SortField>[],
        filter: <FilterData>[],
        skipTotal: true,
        expectError: false,
        expectResult: '{"items":[{"test1":2,"test2":"test2.2","test3":""}],"page":2,"perPage":1,"totalItems":-1,"totalPages":-1}',
        expectQueries: <String>[
          'SELECT * FROM `test` WHERE NOT (`test1` IS NULL) ORDER BY `test1` ASC LIMIT 1 OFFSET 1',
        ],
      ),
    ];

    final TestDb testDb = createTestDb();
    final SelectQuery query = testDb.builder
        .select(<String>['*'])
        .from(<String>['test'])
        .where(not(hashExp(<String, Object?>{'test1': null})))
        .orderBy(<String>['test1 ASC']);

    for (final ({bool expectError, List<String>? expectQueries, String expectResult, List<FilterData> filter, String name, int page, int perPage, bool skipTotal, List<SortField> sort}) s in scenarios) {
      test(s.name, () {
        testDb.db.calledQueries = <String>[]; // reset

        final TestFieldResolver testResolver = TestFieldResolver();
        final Provider p = Provider(testResolver).query(query).page(s.page).perPage(s.perPage).sort(s.sort).skipTotal(s.skipTotal).filter(s.filter);

        Result? result;
        bool hasErr = false;
        try {
          result = p.exec(testTableStructs);
        } on Object {
          hasErr = true;
        }

        expect(hasErr, s.expectError);

        if (hasErr) {
          return;
        }

        expect(testResolver.updateQueryCalls, 1);

        expect(deterministicJson(result), s.expectResult);

        final List<String> called = testDb.db.calledQueries;
        expect(called.length, s.expectQueries!.length, reason: 'Expected ${s.expectQueries!.length} queries, got ${called.length}: \n$called');

        for (final String q in called) {
          expect(s.expectQueries!.contains(q), isTrue, reason: "Didn't expect query \n$q \nin \n${s.expectQueries}");
        }
      });
    }
  });

  group('ProviderFilterAndSortLimits', () {
    final TestDb testDb = createTestDb();
    final SelectQuery query = testDb.builder
        .select(<String>['*'])
        .from(<String>['test'])
        .where(not(hashExp(<String, Object?>{'test1': null})))
        .orderBy(<String>['test1 ASC']);

    final List<(String, List<FilterData>, List<SortField>, int, int, bool)> scenarios = <(String, List<FilterData>, List<SortField>, int, int, bool)>[
      // filter
      (
        '<= max filter length',
        <FilterData>[const FilterData('1=2'), FilterData("1='${'a' * (maxFilterLength - 4)}'")],
        <SortField>[],
        1,
        0,
        false,
      ),
      (
        '> max filter length',
        <FilterData>[const FilterData('1=2'), FilterData("1='${'a' * (maxFilterLength - 3)}'")],
        <SortField>[],
        1,
        0,
        true,
      ),
      (
        '<= max filter exprs',
        <FilterData>[const FilterData('1=2'), const FilterData('(1=1 || 1=1) && (1=1 || (1=1 || 1=1)) && (1=1)')],
        <SortField>[],
        6,
        0,
        false,
      ),
      (
        '> max filter exprs',
        <FilterData>[const FilterData('1=2'), const FilterData('(1=1 || 1=1) && (1=1 || (1=1 || 1=1)) && (1=1)')],
        <SortField>[],
        5,
        0,
        true,
      ),

      // sort
      (
        '<= max sort field length',
        <FilterData>[],
        <SortField>[const SortField('id', sortAsc), const SortField('test1', sortDesc), SortField('a' * maxSortFieldLength, sortDesc)],
        0,
        10,
        false,
      ),
      (
        '> max sort field length',
        <FilterData>[],
        <SortField>[const SortField('id', sortAsc), const SortField('test1', sortDesc), SortField('b' * (maxSortFieldLength + 1), sortDesc)],
        0,
        10,
        true,
      ),
      (
        '<= max sort exprs',
        <FilterData>[],
        <SortField>[const SortField('id', sortAsc), const SortField('test1', sortDesc)],
        0,
        2,
        false,
      ),
      (
        '> max sort exprs',
        <FilterData>[],
        <SortField>[const SortField('id', sortAsc), const SortField('test1', sortDesc)],
        0,
        1,
        true,
      ),
    ];

    for (final (String name, List<FilterData> filter, List<SortField> sort, int maxFilterExprLimit, int maxSortExprLimit, bool expectError) in scenarios) {
      test(name, () {
        final Provider p = Provider(TestFieldResolver())
            .query(query)
            .sort(sort)
            .filter(filter)
            .maxFilterExprLimit(maxFilterExprLimit)
            .maxSortExprLimit(maxSortExprLimit);

        bool hasErr = false;
        try {
          p.exec(testTableStructs);
        } on Object {
          hasErr = true;
        }

        expect(hasErr, expectError);
      });
    }
  });

  group('ProviderParseAndExec', () {
    final TestDb testDb = createTestDb();
    final SelectQuery query = testDb.builder
        .select(<String>['*'])
        .from(<String>['test'])
        .where(not(hashExp(<String, Object?>{'test1': null})))
        .orderBy(<String>['test1 ASC']);

    final List<(String, String, bool, String)> scenarios = <(String, String, bool, String)>[
      ('no extra query params (aka. use the provider presets)', '', false, '{"items":[],"page":2,"perPage":123,"totalItems":2,"totalPages":1}'),
      ('invalid query', 'invalid;', true, ''),
      ('invalid page', 'page=a', true, ''),
      ('invalid perPage', 'perPage=a', true, ''),
      ('invalid skipTotal', 'skipTotal=a', true, ''),
      ('invalid sorting field', 'sort=-unknown', true, ''),
      ('invalid filter field', 'filter=unknown>1', true, ''),
      ('page > existing', 'page=3&perPage=9999', false, '{"items":[],"page":3,"perPage":1000,"totalItems":2,"totalPages":1}'),
      (
        'valid query params',
        'page=1&perPage=9999&filter=test1>1&sort=-test2,test3',
        false,
        '{"items":[{"test1":2,"test2":"test2.2","test3":""}],"page":1,"perPage":1000,"totalItems":1,"totalPages":1}',
      ),
      (
        'valid query params with skipTotal=1',
        'page=1&perPage=9999&filter=test1>1&sort=-test2,test3&skipTotal=1',
        false,
        '{"items":[{"test1":2,"test2":"test2.2","test3":""}],"page":1,"perPage":1000,"totalItems":-1,"totalPages":-1}',
      ),
    ];

    for (final (String name, String queryString, bool expectError, String expectResult) in scenarios) {
      test(name, () {
        testDb.db.calledQueries = <String>[]; // reset

        final TestFieldResolver testResolver = TestFieldResolver();
        final Provider provider = Provider(testResolver)
            .query(query)
            .page(2)
            .perPage(123)
            .sort(<SortField>[const SortField('test2', sortAsc)])
            .filter(<FilterData>[const FilterData('test1 > 0')]);

        Result? result;
        bool hasErr = false;
        try {
          result = provider.parseAndExec(queryString, testTableStructs);
        } on Object {
          hasErr = true;
        }

        expect(hasErr, expectError);

        if (hasErr) {
          return;
        }

        expect(testResolver.updateQueryCalls, 1);

        final int expectedQueries = queryString.contains('skipTotal=1') ? 1 : 2;

        expect(testDb.db.calledQueries.length, expectedQueries, reason: 'Expected $expectedQueries db queries, got ${testDb.db.calledQueries.length}: \n${testDb.db.calledQueries}');

        expect(deterministicJson(result), expectResult);
      });
    }
  });
}
