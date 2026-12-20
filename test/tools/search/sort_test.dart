// Ported from: tools/search/sort_test.go
import 'package:pocketdox/src/tools/search/simple_field_resolver.dart';
import 'package:pocketdox/src/tools/search/sort.dart';
import 'package:test/test.dart';


void main() {
  group('SortFieldBuildExpr', () {
    final SimpleFieldResolver resolver = SimpleFieldResolver(<String>['test1', 'test2', 'test3', 'test4.sub']);

    final List<(SortField, bool, String)> scenarios = <(SortField, bool, String)>[
      // empty
      (const SortField('', sortDesc), true, ''),
      // unknown field
      (const SortField('unknown', sortAsc), true, ''),
      // placeholder field
      (const SortField("'test'", sortAsc), true, ''),
      // null field
      (const SortField('null', sortAsc), true, ''),
      // allowed field - asc
      (const SortField('test1', sortAsc), false, '[[test1]] ASC'),
      // allowed field - desc
      (const SortField('test1', sortDesc), false, '[[test1]] DESC'),
      // special @random field (ignore direction)
      (const SortField('@random', sortDesc), false, 'RANDOM()'),
      // special _rowid_ field
      (const SortField('@rowid', sortDesc), false, '[[_rowid_]] DESC'),
    ];

    for (final (SortField sortField, bool expectError, String expectExpression) in scenarios) {
      test('${sortField.name}_${sortField.name}', () {
        String result = '';
        bool hasErr = false;
        try {
          result = sortField.buildExpr(resolver);
        } on Object {
          hasErr = true;
        }

        expect(hasErr, expectError);
        expect(result, expectExpression);
      });
    }
  });

  group('ParseSortFromString', () {
    final List<(String, String)> scenarios = <(String, String)>[
      ('', '[{"name":"","direction":"ASC"}]'),
      ('test', '[{"name":"test","direction":"ASC"}]'),
      ('+test', '[{"name":"test","direction":"ASC"}]'),
      ('-test', '[{"name":"test","direction":"DESC"}]'),
      ('test1,-test2,+test3', '[{"name":"test1","direction":"ASC"},{"name":"test2","direction":"DESC"},{"name":"test3","direction":"ASC"}]'),
      ('@random,-test', '[{"name":"@random","direction":"ASC"},{"name":"test","direction":"DESC"}]'),
      ('-@rowid,-test', '[{"name":"@rowid","direction":"DESC"},{"name":"test","direction":"DESC"}]'),
    ];

    for (final (String value, String expected) in scenarios) {
      test(value, () {
        final List<SortField> result = parseSortFromString(value);

        // Go struct fields keep their declaration order (name, direction)
        expect(result.map((SortField f) => '{"name":"${f.name}","direction":"${f.direction}"}').toList().join(','), expected.substring(1, expected.length - 1));
      });
    }
  });
}
