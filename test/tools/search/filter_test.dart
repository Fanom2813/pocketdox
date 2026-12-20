// Ported from: tools/search/filter_test.go
import 'package:pocketdox/src/tools/dbx/dbx.dart';
import 'package:pocketdox/src/tools/errors.dart';
import 'package:pocketdox/src/tools/search/filter.dart';
import 'package:pocketdox/src/tools/search/simple_field_resolver.dart';
import 'package:test/test.dart';

import '../../support/search_helpers.dart';

// brokenJSON is a value that can't be json serialized (Go: MarshalJSON error).
class _BrokenJson {
  Object? toJson() => throw const MessageException('test_error');
}

void main() {
  group('FilterDataBuildExpr', () {
    final SimpleFieldResolver resolver = SimpleFieldResolver(<String>['test1', 'test2', 'test3', r'^test4_\w+$', r'^test5\.[\w\.\:]*\w+$']);

    final List<(String, String, bool, String)> scenarios = <(String, String, bool, String)>[
      ('empty', '', true, ''),
      ('invalid format', '(test1 > 1', true, ''),
      ('invalid operator', 'test1 + 123', true, ''),
      ('unknown field', 'test1 = \'example\' && unknown > 1', true, ''),
      ('simple expression', 'test1 > 1', false, '[[test1]] > {:TEST}'),
      ('empty string vs null', '\'\' = null && null != \'\'', false, '(\'\' = \'\' AND \'\' IS NOT \'\')'),
      ('like with 2 columns', 'test1 ~ test2', false, '[[test1]] LIKE (\'%\' || [[test2]] || \'%\') ESCAPE \'\\\''),
      ('like with right column operand', '\'lorem\' ~ test1', false, '{:TEST} LIKE (\'%\' || [[test1]] || \'%\') ESCAPE \'\\\''),
      ('like with left column operand and text as right operand', 'test1 ~ \'lorem\'', false, '[[test1]] LIKE {:TEST} ESCAPE \'\\\''),
      ('not like with 2 columns', 'test1 !~ test2', false, '[[test1]] NOT LIKE (\'%\' || [[test2]] || \'%\') ESCAPE \'\\\''),
      ('not like with right column operand', '\'lorem\' !~ test1', false, '{:TEST} NOT LIKE (\'%\' || [[test1]] || \'%\') ESCAPE \'\\\''),
      ('like with left column operand and text as right operand', 'test1 !~ \'lorem\'', false, '[[test1]] NOT LIKE {:TEST} ESCAPE \'\\\''),
      ('nested json no coalesce', 'test5.a = test5.b || test5.c != test5.d', false, '(JSON_EXTRACT([[test5]], \'\$.a\') IS JSON_EXTRACT([[test5]], \'\$.b\') OR JSON_EXTRACT([[test5]], \'\$.c\') IS NOT JSON_EXTRACT([[test5]], \'\$.d\'))'),
      ('macros', '\n\t\t\t\ttest4_1 > @now &&\n\t\t\t\ttest4_2 > @second &&\n\t\t\t\ttest4_3 > @minute &&\n\t\t\t\ttest4_4 > @hour &&\n\t\t\t\ttest4_5 > @day &&\n\t\t\t\ttest4_6 > @year &&\n\t\t\t\ttest4_7 > @month &&\n\t\t\t\ttest4_9 > @weekday &&\n\t\t\t\ttest4_9 > @todayStart &&\n\t\t\t\ttest4_10 > @todayEnd &&\n\t\t\t\ttest4_11 > @monthStart &&\n\t\t\t\ttest4_12 > @monthEnd &&\n\t\t\t\ttest4_13 > @yearStart &&\n\t\t\t\ttest4_14 > @yearEnd\n\t\t\t', false, '([[test4_1]] > {:TEST} AND [[test4_2]] > {:TEST} AND [[test4_3]] > {:TEST} AND [[test4_4]] > {:TEST} AND [[test4_5]] > {:TEST} AND [[test4_6]] > {:TEST} AND [[test4_7]] > {:TEST} AND [[test4_9]] > {:TEST} AND [[test4_9]] > {:TEST} AND [[test4_10]] > {:TEST} AND [[test4_11]] > {:TEST} AND [[test4_12]] > {:TEST} AND [[test4_13]] > {:TEST} AND [[test4_14]] > {:TEST})'),
      ('complex expression', '((test1 > 1) || (test2 != 2)) && test3 ~ \'%%example\' && test4_sub = null', false, '(([[test1]] > {:TEST} OR [[test2]] IS NOT {:TEST}) AND [[test3]] LIKE {:TEST} ESCAPE \'\\\' AND ([[test4_sub]] = \'\' OR [[test4_sub]] IS NULL))'),
      ('combination of special literals (null, true, false)', 'test1=true && test2 != false && null = test3 || null != test4_sub', false, '([[test1]] = 1 AND [[test2]] IS NOT 0 AND (\'\' = [[test3]] OR [[test3]] IS NULL) OR (\'\' IS NOT [[test4_sub]] AND [[test4_sub]] IS NOT NULL))'),
      ('all operators', '(test1 = test2 || test2 != test3) && (test2 ~ \'example\' || test2 !~ \'%%abc\') && \'switch1%%\' ~ test1 && \'switch2\' !~ test2 && test3 > 1 && test3 >= 0 && test3 <= 4 && 2 < 5', false, '((COALESCE([[test1]], \'\') = COALESCE([[test2]], \'\') OR COALESCE([[test2]], \'\') IS NOT COALESCE([[test3]], \'\')) AND ([[test2]] LIKE {:TEST} ESCAPE \'\\\' OR [[test2]] NOT LIKE {:TEST} ESCAPE \'\\\') AND {:TEST} LIKE (\'%\' || [[test1]] || \'%\') ESCAPE \'\\\' AND {:TEST} NOT LIKE (\'%\' || [[test2]] || \'%\') ESCAPE \'\\\' AND [[test3]] > {:TEST} AND [[test3]] >= {:TEST} AND [[test3]] <= {:TEST} AND {:TEST} < {:TEST})'),
      ('geoDistance function', 'geoDistance(1,2,3,4) < 567', false, '(6371 * acos(min(1, max(-1, cos(radians({:TEST})) * cos(radians({:TEST})) * cos(radians({:TEST}) - radians({:TEST})) + sin(radians({:TEST})) * sin(radians({:TEST})))))) < {:TEST}'),
    ];

    for (final (String name, String filterData, bool expectError, String expectPattern) in scenarios) {
      test(name, () {
        Expression? expr;
        bool hasErr = false;
        try {
          expr = FilterData(filterData).buildExpr(resolver);
        } on Object {
          hasErr = true;
        }

        expect(hasErr, expectError, reason: '[$name]');

        if (hasErr) {
          return;
        }

        final String rawSql = expr!.build(<String, Object?>{});

        // replace TEST placeholder with .+ regex pattern
        final String expectRegex = ('^${RegExp.escape(expectPattern)}\$').replaceAll('TEST', r'\w+');

        expect(RegExp(expectRegex).hasMatch(rawSql), isTrue, reason: '[$name] Pattern $expectRegex don\'t match with expression: \n$rawSql');
      });
    }
  });

  test('FilterDataBuildExprWithParams', () {
    final TestDb testDb = createTestDb();
    addTearDown(testDb.close);

    final DateTime date = DateTime.utc(2023, 1, 1);

    final SimpleFieldResolver resolver = SimpleFieldResolver(<String>[r'^test\w+$']);

    const FilterData filter = FilterData('''
		test1 = {:test1} ||
		test2 = {:test2} ||
		test3a = {:test3} ||
		test3b = {:test3} ||
		test4 = {:test4} ||
		test5 = {:test5} ||
		test6 = {:test6} ||
		test7 = {:test7} ||
		test8 = {:test8} ||
		test9 = {:test9} ||
		test10 = {:test10} ||
		test11 = {:test11} ||
		test12 = {:test12} ||
		test13 = {:test13}
	''');

    final List<Params> replacements = <Params>[
      <String, Object?>{'test1': true},
      <String, Object?>{'test2': false},
      <String, Object?>{'test3': 123.456},
      <String, Object?>{'test4': null},
      <String, Object?>{'test5': '', 'test6': 'simple', 'test7': "'single_quotes'", 'test8': '"double_quotes"', 'test9': "'\"quote_with_backslash\\"},
      <String, Object?>{'test10': date},
      <String, Object?>{'test11': <String>['a', "'quote", '"quote']},
      <String, Object?>{'test12': <String, Object?>{'a': 123, 'b': 'quote"'}},
      <String, Object?>{'test13': 'a\nb'},
    ];

    final Expression expr = filter.buildExpr(resolver, replacements);

    final String logged = testDb.builder.select().where(expr).toQuery().logSql();

    const String expectedQuery =
        "SELECT * WHERE ([[test1]] = 1 OR [[test2]] = 0 OR [[test3a]] = 123.456 OR [[test3b]] = 123.456 OR ([[test4]] = '' OR [[test4]] IS NULL) OR ([[test5]] = '' OR [[test5]] IS NULL) OR [[test6]] = 'simple' OR [[test7]] = '''single_quotes''' OR [[test8]] = '\"double_quotes\"' OR [[test9]] = '''\"quote_with_backslash\\' OR [[test10]] = '2023-01-01 00:00:00 +0000 UTC' OR [[test11]] = '[\"a\",\"''quote\",\"\\\"quote\"]' OR [[test12]] = '{\"a\":123,\"b\":\"quote\\\"\"}' OR [[test13]] = 'a\nb')";

    expect(logged, expectedQuery);
  });

  group('FilterDataBuildExprWithParamsFallbackError', () {
    final SimpleFieldResolver resolver = SimpleFieldResolver(<String>['test']);

    const FilterData filter = FilterData('test = {:test}');

    test('non-string type but valid json', () {
      filter.buildExpr(resolver, <Params>[
        <String, Object?>{
          'test': <String, Object?>{'a': '123'},
        },
      ]);
    });

    test('non-string type but invalid json', () {
      expect(
        () => filter.buildExpr(resolver, <Params>[
          // Go: a struct whose MarshalJSON fails; in Dart a plain object is cast with toString(),
          // so the failing value is wrapped in a map (not castable to string, so it is json encoded)
          <String, Object?>{
            'test': <String, Object?>{'a': _BrokenJson()},
          },
        ]),
        throwsA(anything),
      );
    });
  });

  group('FilterDataBuildExprWithLimit', () {
    final SimpleFieldResolver resolver = SimpleFieldResolver(<String>[r'^\w+$']);

    final List<(int, String, bool)> scenarios = <(int, String, bool)>[
      (1, '1 = 1', false),
      (0, '1 = 1', true), // new cache entry should be created
      (2, '1 = 1 || 1 = 1', false),
      (1, '1 = 1 || 1 = 1', true),
      (3, '1 = 1 || 1 = 1', false),
      (6, '(1=1 || 1=1) && (1=1 || (1=1 || 1=1)) && (1=1)', false),
      (5, '(1=1 || 1=1) && (1=1 || (1=1 || 1=1)) && (1=1)', true),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (int limit, String filter, bool expectError) = scenarios[i];
      test('limit_$i:$limit', () {
        bool hasErr = false;
        try {
          FilterData(filter).buildExprWithLimit(resolver, limit);
        } on Object {
          hasErr = true;
        }

        expect(hasErr, expectError);
      });
    }
  });

  test('LikeParamsWrapping', () {
    final TestDb testDb = createTestDb();
    addTearDown(testDb.close);

    final SimpleFieldResolver resolver = SimpleFieldResolver(<String>[r'^test\w+$']);

    const FilterData filter = FilterData('''
		test1 ~ {:p1} ||
		test2 ~ {:p2} ||
		test3 ~ {:p3} ||
		test4 ~ {:p4} ||
		test5 ~ {:p5} ||
		test6 ~ {:p6} ||
		test7 ~ {:p7} ||
		test8 ~ {:p8} ||
		test9 ~ {:p9} ||
		test10 ~ {:p10} ||
		test11 ~ {:p11} ||
		test12 ~ {:p12} ||
		test13 ~ {:p13}
	''');

    final List<Params> replacements = <Params>[
      <String, Object?>{'p1': 'abc'},
      <String, Object?>{'p2': 'ab%c'},
      <String, Object?>{'p3': r'ab\%c'},
      <String, Object?>{'p4': r'%ab\%c'},
      <String, Object?>{'p5': r'ab\\%c'},
      <String, Object?>{'p6': r'ab\\\%c'},
      <String, Object?>{'p7': 'ab_c'},
      <String, Object?>{'p8': r'ab\_c'},
      <String, Object?>{'p9': '%ab_c'},
      <String, Object?>{'p10': r'ab\c'},
      <String, Object?>{'p11': r'_ab\c_'},
      <String, Object?>{'p12': r'ab\c%'},
      <String, Object?>{'p13': 'a\nb\\'},
    ];

    final Expression expr = filter.buildExpr(resolver, replacements);

    final String logged = testDb.builder.select().where(expr).toQuery().logSql();

    final String expectedQuery =
        r"SELECT * WHERE ([[test1]] LIKE '%abc%' ESCAPE '\' OR [[test2]] LIKE 'ab%c' ESCAPE '\' OR [[test3]] LIKE '%ab\%c%' ESCAPE '\' OR [[test4]] LIKE '%ab\%c' ESCAPE '\' OR [[test5]] LIKE 'ab\\%c' ESCAPE '\' OR [[test6]] LIKE '%ab\\\%c%' ESCAPE '\' OR [[test7]] LIKE '%ab\_c%' ESCAPE '\' OR [[test8]] LIKE '%ab\_c%' ESCAPE '\' OR [[test9]] LIKE '%ab_c' ESCAPE '\' OR [[test10]] LIKE '%ab\\c%' ESCAPE '\' OR [[test11]] LIKE '%\_ab\\c\_%' ESCAPE '\' OR [[test12]] LIKE 'ab\c%' ESCAPE '\' OR [[test13]] LIKE '%a"
        '\n'
        r"b\\%' ESCAPE '\')";

    expect(logged, expectedQuery);
  });
}
