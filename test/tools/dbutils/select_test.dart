// Ported from: tools/dbutils/select_test.go
import 'package:pocketdox/src/tools/dbutils/select.dart';
import 'package:test/test.dart';

void main() {
  group('AliasOrIdentifier', () {
    final List<(String, String)> scenarios = <(String, String)>[
      ('', ''),
      ('abc', 'abc'),
      ('abc  ', 'abc  '), // return unmodified
      ('abc.def', 'abc.def'),
      ('abc.123 def', 'def'),
      ('abc.123 as def.456', 'def.456'),
      ('(abc) def', 'def'),
      ('(abc) as def', 'def'),
      ('abc   def', 'def'),
      ('abc as   def', 'def'),
      // technically invalid identifier but consistent with the dbx regex matching
      ('a b c d', 'd'),
      ('a b c as d', 'd'),
    ];

    for (final (String value, String expected) in scenarios) {
      test(value, () {
        expect(aliasOrIdentifier(value), expected);
      });
    }
  });
}
