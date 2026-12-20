// Ported from: tools/list/list_test.go
import 'dart:convert';

import 'package:pocketdox/src/tools/list/list.dart';
import 'package:test/test.dart';

void main() {
  group('SubtractSliceString', () {
    final List<(List<String>, List<String>, String)> scenarios = <(List<String>, List<String>, String)>[
      (<String>[], <String>[], '[]'),
      (<String>[], <String>['1', '2', '3', '4'], '[]'),
      (<String>['1', '2', '3', '4'], <String>[], '["1","2","3","4"]'),
      (<String>['1', '2', '3', '4'], <String>['1', '2', '3', '4'], '[]'),
      (<String>['1', '2', '3', '4', '7'], <String>['2', '4', '5', '6'], '["1","3","7"]'),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (List<String> base, List<String> subtract, String expected) = scenarios[i];
      test('${i}_$expected', () {
        final List<String> result = subtractSlice<String>(base, subtract);
        expect(jsonEncode(result), expected);
      });
    }
  });

  group('SubtractSliceInt', () {
    final List<(List<int>, List<int>, String)> scenarios = <(List<int>, List<int>, String)>[
      (<int>[], <int>[], '[]'),
      (<int>[], <int>[1, 2, 3, 4], '[]'),
      (<int>[1, 2, 3, 4], <int>[], '[1,2,3,4]'),
      (<int>[1, 2, 3, 4], <int>[1, 2, 3, 4], '[]'),
      (<int>[1, 2, 3, 4, 7], <int>[2, 4, 5, 6], '[1,3,7]'),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (List<int> base, List<int> subtract, String expected) = scenarios[i];
      test('${i}_$expected', () {
        final List<int> result = subtractSlice<int>(base, subtract);
        expect(jsonEncode(result), expected);
      });
    }
  });

  group('ExistInSliceString', () {
    final List<(String, List<String>, bool)> scenarios = <(String, List<String>, bool)>[
      ('', <String>[''], true),
      ('', <String>['1', '2', 'test 123'], false),
      ('test', <String>[], false),
      ('test', <String>['TEST'], false),
      ('test', <String>['1', '2', 'test 123'], false),
      ('test', <String>['1', '2', 'test'], true),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (String item, List<String> list, bool expected) = scenarios[i];
      test('${i}_$item', () {
        expect(existInSlice<String>(item, list), expected);
      });
    }
  });

  group('ExistInSliceInt', () {
    final List<(int, List<int>, bool)> scenarios = <(int, List<int>, bool)>[
      (0, <int>[], false),
      (0, <int>[0], true),
      (4, <int>[1, 2, 3], false),
      (1, <int>[1, 2, 3], true),
      (-1, <int>[0, 1, 2, 3], false),
      (-1, <int>[0, -1, -2, -3, -4], true),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (int item, List<int> list, bool expected) = scenarios[i];
      test('${i}_$item', () {
        expect(existInSlice<int>(item, list), expected);
      });
    }
  });

  group('ExistInSliceWithRegex', () {
    final List<(String, List<String>, bool)> scenarios = <(String, List<String>, bool)>[
      ('', <String>[r''], true),
      ('', <String>[r'^\W+$'], false),
      (' ', <String>[r'^\W+$'], true),
      ('test', <String>[r'^\invalid[+$'], false), // invalid regex
      ('test', <String>[r'^\W+$', 'test'], true),
      (r'^\W+$', <String>[r'^\W+$', 'test'], false), // direct match shouldn't work for this case
      (r'\W+$', <String>[r'\W+$', 'test'], true), // direct match should work for this case because it is not an actual supported pattern format
      ('!?@', <String>[r'\W+$', 'test'], false), // the method requires the pattern elems to start with '^'
      ('!?@', <String>[r'^\W+', 'test'], false), // the method requires the pattern elems to end with '$'
      ('!?@', <String>[r'^\W+$', 'test'], true),
      ('!?@test', <String>[r'^\W+$', 'test'], false),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (String item, List<String> list, bool expected) = scenarios[i];
      test('${i}_$item', () {
        expect(existInSliceWithRegex(item, list), expected);
      });
    }
  });

  group('ToInterfaceSlice', () {
    final List<List<String>> scenarios = <List<String>>[
      <String>[],
      <String>[''],
      <String>['1', 'test'],
      <String>['test1', 'test1', 'test2', 'test3'],
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final List<String> items = scenarios[i];
      test('${i}_${jsonEncode(items)}', () {
        final List<Object?> result = <Object?>[...items]  /* ToInterfaceSlice is not needed in Dart (a plain copy) */;

        expect(result.length, items.length);

        for (int j = 0; j < result.length; j++) {
          expect(result[j], items[j], reason: "Result list item doesn't match with the original list item");
        }
      });
    }
  });

  group('NonzeroUniquesString', () {
    final List<(List<String>, List<String>)> scenarios = <(List<String>, List<String>)>[
      (<String>[], <String>[]),
      (<String>[''], <String>[]),
      (<String>['1', 'test'], <String>['1', 'test']),
      (<String>['test1', '', 'test2', 'Test2', 'test1', 'test3'], <String>['test1', 'test2', 'Test2', 'test3']),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (List<String> items, List<String> expected) = scenarios[i];
      test('${i}_${jsonEncode(items)}', () {
        expect(nonzeroUniques<String>(items), expected);
      });
    }
  });

  group('ToUniqueStringSlice', () {
    final List<(Object?, List<String>)> scenarios = <(Object?, List<String>)>[
      (null, <String>[]),
      ('', <String>[]),
      (<Object?>[], <String>[]),
      (<int>[], <String>[]),
      ('test', <String>['test']),
      (<int>[1, 2, 3], <String>['1', '2', '3']),
      (<Object?>[0, 1, 'test', ''], <String>['0', '1', 'test']),
      (<String>['test1', 'test2', 'test1'], <String>['test1', 'test2']),
      ('["test1", "test2", "test2"]', <String>['test1', 'test2']),
      (<String>['test1', 'test2', 'test1'], <String>['test1', 'test2']),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (Object? value, List<String> expected) = scenarios[i];
      test('${i}_$value', () {
        expect(toUniqueStringSlice(value), expected);
      });
    }
  });

  group('ToChunks', () {
    final List<(List<Object?>?, int, String)> scenarios = <(List<Object?>?, int, String)>[
      (null, 2, '[]'),
      (<Object?>[], 2, '[]'),
      (<Object?>[1, 2, 3, 4], -1, '[[1],[2],[3],[4]]'),
      (<Object?>[1, 2, 3, 4], 0, '[[1],[2],[3],[4]]'),
      (<Object?>[1, 2, 3, 4], 2, '[[1,2],[3,4]]'),
      (<Object?>[1, 2, 3, 4, 5], 2, '[[1,2],[3,4],[5]]'),
      (<Object?>[1, 2, 3, 4, 5], 10, '[[1,2,3,4,5]]'),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (List<Object?>? items, int chunkSize, String expected) = scenarios[i];
      test('${i}_${jsonEncode(items)}', () {
        final List<List<Object?>> result = toChunks<Object?>(items ?? <Object?>[], chunkSize);
        expect(jsonEncode(result), expected);
      });
    }
  });
}
