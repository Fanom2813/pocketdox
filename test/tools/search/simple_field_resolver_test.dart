// Ported from: tools/search/simple_field_resolver_test.go
import 'package:pocketdox/src/tools/dbx/dbx.dart';
import 'package:pocketdox/src/tools/search/simple_field_resolver.dart';
import 'package:test/test.dart';

import '../../support/search_helpers.dart';

void main() {
  group('SimpleFieldResolverUpdateQuery', () {
    final SimpleFieldResolver r = SimpleFieldResolver(<String>['test']);

    // the Dart dbx only builds SQLite SQL, so the identifiers are quoted with backticks
    final List<(String, String)> scenarios = <(String, String)>[
      // missing field (the query shouldn't change)
      ('', 'SELECT `id` FROM `test`'),
      // unknown field (the query shouldn't change)
      ('unknown', 'SELECT `id` FROM `test`'),
      // allowed field (the query shouldn't change)
      ('test', 'SELECT `id` FROM `test`'),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (String fieldName, String expectQuery) = scenarios[i];
      test('${i}_$fieldName', () {
        final SelectQuery query = Builder(NullExecutor()).select(<String>['id']).from(<String>['test']);

        try {
          r.resolve(fieldName);
        } on Object {
          // ignored (the Go test ignores the result)
        }

        r.updateQuery(query);

        expect(query.toQuery().sql, expectQuery);
      });
    }
  });

  group('SimpleFieldResolverResolve', () {
    final SimpleFieldResolver r = SimpleFieldResolver(<String>['test', r'^test_regex\d+$', 'Test columnify!', 'data.test']);

    final List<(String, bool, String)> scenarios = <(String, bool, String)>[
      ('', true, ''),
      (' ', true, ''),
      ('unknown', true, ''),
      ('test', false, '[[test]]'),
      ('test.sub', true, ''),
      ('test_regex', true, ''),
      ('test_regex1', false, '[[test_regex1]]'),
      ('Test columnify!', false, '[[Testcolumnify]]'),
      ('data.test', false, "JSON_EXTRACT([[data]], '\$.test')"),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (String fieldName, bool expectError, String expectName) = scenarios[i];
      test('${i}_$fieldName', () {
        ResolverResult? res;
        bool hasErr = false;
        try {
          res = r.resolve(fieldName);
        } on Object {
          hasErr = true;
        }

        expect(hasErr, expectError);

        if (hasErr) {
          return;
        }

        expect(res!.identifier, expectName);
        expect(res.params, isEmpty);
      });
    }
  });
}
