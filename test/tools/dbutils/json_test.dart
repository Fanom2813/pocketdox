// Ported from: tools/dbutils/json_test.go
import 'package:pocketdox/src/tools/dbutils/json.dart';
import 'package:test/test.dart';

void main() {
  test('JSONEach', () {
    final String result = jsonEach('a.b');

    const String expected =
        "json_each(CASE WHEN iif(json_valid([[a.b]]), json_type([[a.b]])='array', FALSE) THEN [[a.b]] ELSE json_array([[a.b]]) END)";

    expect(result, expected);
  });

  test('JSONArrayLength', () {
    final String result = jsonArrayLength('a.b');

    const String expected =
        "json_array_length(CASE WHEN iif(json_valid([[a.b]]), json_type([[a.b]])='array', FALSE) THEN [[a.b]] ELSE (CASE WHEN [[a.b]] = '' OR [[a.b]] IS NULL THEN json_array() ELSE json_array([[a.b]]) END) END)";

    expect(result, expected);
  });

  group('JSONExtract', () {
    final List<(String, String, String, String)> scenarios = <(String, String, String, String)>[
      (
        'empty path',
        'a.b',
        '',
        "(CASE WHEN json_valid([[a.b]]) THEN JSON_EXTRACT([[a.b]], '\$') ELSE JSON_EXTRACT(json_object('pb', [[a.b]]), '\$.pb') END)",
      ),
      (
        'starting with array index',
        'a.b',
        '[1].a[2]',
        "(CASE WHEN json_valid([[a.b]]) THEN JSON_EXTRACT([[a.b]], '\$[1].a[2]') ELSE JSON_EXTRACT(json_object('pb', [[a.b]]), '\$.pb[1].a[2]') END)",
      ),
      (
        'starting with key',
        'a.b',
        'a.b[2].c',
        "(CASE WHEN json_valid([[a.b]]) THEN JSON_EXTRACT([[a.b]], '\$.a.b[2].c') ELSE JSON_EXTRACT(json_object('pb', [[a.b]]), '\$.pb.a.b[2].c') END)",
      ),
    ];

    for (final (String name, String column, String path, String expected) in scenarios) {
      test(name, () {
        expect(jsonExtract(column, path), expected);
      });
    }
  });
}
