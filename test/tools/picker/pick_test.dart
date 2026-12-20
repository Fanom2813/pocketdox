// Ported from: tools/picker/pick_test.go
import 'package:pocketdox/src/tools/picker/modifiers.dart';
import 'package:pocketdox/src/tools/picker/pick.dart';
import 'package:pocketdox/src/tools/search/search.dart' as search;
import 'package:pocketdox/src/tools/types/json_raw.dart';
import 'package:test/test.dart';

import '../../support/deterministic_json.dart';

class _BrokenModifier implements Modifier {
  @override
  Object? modify(Object? val) {
    throw Exception('test_error');
  }
}

typedef _Scenario = ({String name, Object? data, String fields, bool expectError, String result});

search.Result _result() => search.Result(
  page: 1,
  perPage: 10,
  totalItems: 20,
  totalPages: 30,
  items: <Object?>[
    <String, Object?>{'a': 11, 'b': 11, 'c': 'test1'},
    <String, Object?>{'a': 22, 'b': 22, 'c': 'test2'},
  ],
);

void main() {
  modifiers['broken'] = (List<String> args) => _BrokenModifier();

  group('PickFields', () {
    final List<_Scenario> scenarios = <_Scenario>[
      (
        name: 'empty fields',
        data: <String, Object?>{'a': 1, 'b': 2, 'c': 'test'},
        fields: '',
        expectError: false,
        result: '{"a":1,"b":2,"c":"test"}',
      ),
      (
        name: 'missing fields',
        data: <String, Object?>{'a': 1, 'b': 2, 'c': 'test'},
        fields: 'missing',
        expectError: false,
        result: '{}',
      ),
      (name: 'non map data', data: 'test', fields: 'a,b,test', expectError: false, result: '"test"'),
      (
        name: 'non slice of map data',
        data: <Object?>['a', 'b', 'test'],
        fields: 'a,test',
        expectError: false,
        result: '["a","b","test"]',
      ),
      (
        name: 'map with no matching field',
        data: <String, Object?>{'a': 1, 'b': 2, 'c': 'test'},
        fields: 'missing', // test individual fields trim
        expectError: false,
        result: '{}',
      ),
      (
        name: 'map with existing and missing fields',
        data: <String, Object?>{'a': 1, 'b': 2, 'c': 'test'},
        fields: 'a,  c  ,missing', // test individual fields trim
        expectError: false,
        result: '{"a":1,"c":"test"}',
      ),
      (
        name: 'slice of maps with existing and missing fields',
        data: <Object?>[
          <String, Object?>{'a': 11, 'b': 11, 'c': 'test1'},
          // Go: "\xc3" (invalid utf8 mangling); a Dart String cannot hold invalid utf8
          <String, Object?>{'a': 22, 'b': 22, 'c': '\uFFFD'},
        ],
        fields: 'a,  c  ,missing', // test individual fields trim
        expectError: false,
        result: '[{"a":11,"c":"test1"},{"a":22,"c":"\uFFFD"}]',
      ),
      (
        name: 'nested fields with mixed map and any slices',
        data: <String, Object?>{
          'a': 1,
          'b': 2,
          'c': 'test',
          'anySlice': <Object?>[
            <String, Object?>{
              'A': <int>[1, 2, 3],
              'B': <Object?>['1', '2', 3],
              'C': 'test',
              'D': <String, Object?>{'DA': 1, 'DB': 2},
            },
            <String, Object?>{'A': 'test'},
          ],
          'mapSlice': <Map<String, Object?>>[
            <String, Object?>{
              'A': <int>[1, 2, 3],
              'B': <Object?>['1', '2', 3],
              'C': 'test',
              'D': <Object?>[
                <String, Object?>{'DA': 1},
              ],
            },
            <String, Object?>{
              'B': <Object?>['1', '2', 3],
              'D': <Object?>[
                <String, Object?>{'DA': 2},
                <String, Object?>{'DA': 3},
                <String, Object?>{'DB': 4}, // will result to empty since there is no DA
              ],
            },
          ],
          'fullMap': <Map<String, Object?>>[
            <String, Object?>{
              'A': <int>[1, 2, 3],
              'B': <Object?>['1', '2', 3],
              'C': 'test',
            },
            <String, Object?>{
              'B': <Object?>['1', '2', 3],
              'D': <Object?>[
                <String, Object?>{'DA': 2},
                <String, Object?>{'DA': 3}, // will result to empty since there is no DA
              ],
            },
          ],
        },
        fields: 'a, c, anySlice.A, mapSlice.C, mapSlice.D.DA, anySlice.D,fullMap',
        expectError: false,
        result:
            '{"a":1,"anySlice":[{"A":[1,2,3],"D":{"DA":1,"DB":2}},{"A":"test"}],"c":"test","fullMap":[{"A":[1,2,3],"B":["1","2",3],"C":"test"},{"B":["1","2",3],"D":[{"DA":2},{"DA":3}]}],"mapSlice":[{"C":"test","D":[{"DA":1}]},{"D":[{"DA":2},{"DA":3},{}]}]}',
      ),
      (
        name: 'SearchResult',
        data: _result(),
        fields: 'a,c,missing',
        expectError: false,
        result: '{"items":[{"a":11,"c":"test1"},{"a":22,"c":"test2"}],"page":1,"perPage":10,"totalItems":20,"totalPages":30}',
      ),
      (
        name: '*SearchResult',
        data: _result(), // the Go pointer variant: the same object in Dart
        fields: 'a,c',
        expectError: false,
        result: '{"items":[{"a":11,"c":"test1"},{"a":22,"c":"test2"}],"page":1,"perPage":10,"totalItems":20,"totalPages":30}',
      ),
      (
        name: 'root wildcard',
        data: _result(),
        fields: '*',
        expectError: false,
        result:
            '{"items":[{"a":11,"b":11,"c":"test1"},{"a":22,"b":22,"c":"test2"}],"page":1,"perPage":10,"totalItems":20,"totalPages":30}',
      ),
      (
        name: 'root wildcard with nested exception',
        data: <String, Object?>{
          'id': '123',
          'title': 'lorem',
          'rel': <String, Object?>{'id': '456', 'title': 'rel_title'},
        },
        fields: '*,rel.id',
        expectError: false,
        result: '{"id":"123","rel":{"id":"456"},"title":"lorem"}',
      ),
      (
        name: 'sub wildcard',
        data: <String, Object?>{
          'id': '123',
          'title': 'lorem',
          'rel': <String, Object?>{
            'id': '456',
            'title': 'rel_title',
            'sub': <String, Object?>{'id': '789', 'title': 'sub_title'},
          },
        },
        fields: 'id,rel.*',
        expectError: false,
        result: '{"id":"123","rel":{"id":"456","sub":{"id":"789","title":"sub_title"},"title":"rel_title"}}',
      ),
      (
        name: 'sub wildcard with nested exception',
        data: <String, Object?>{
          'id': '123',
          'title': 'lorem',
          'rel': <String, Object?>{
            'id': '456',
            'title': 'rel_title',
            'sub': <String, Object?>{'id': '789', 'title': 'sub_title'},
          },
        },
        fields: 'id,rel.*,rel.sub.id',
        expectError: false,
        result: '{"id":"123","rel":{"id":"456","sub":{"id":"789"},"title":"rel_title"}}',
      ),
      (
        name: 'with modifer.Modify error',
        data: <String, Object?>{'a': 1},
        fields: '*:broken',
        expectError: true,
        result: '{"a":1}',
      ),
      (
        name: 'invalid excerpt modifier',
        data: <String, Object?>{'a': 1, 'b': 2, 'c': 'test'},
        fields: '*:excerpt',
        expectError: true,
        result: '{"a":1,"b":2,"c":"test"}',
      ),
      (
        name: 'valid excerpt modifier',
        data: <String, Object?>{
          'id': '123',
          'title': 'lorem',
          'rel': <String, Object?>{
            'id': '456',
            'title': '<p>rel_title</p>',
            'sub': <String, Object?>{'id': '789', 'title': 'sub_title'},
          },
        },
        fields: '*:excerpt(2),rel.title:excerpt(3, true)',
        expectError: false,
        result: '{"id":"12","rel":{"title":"rel..."},"title":"lo"}',
      ),
      (
        // Go: jsontext.Value with a duplicate name (the last one wins) and an invalid utf8 string
        name: 'jsonv1 values',
        data: <String, Object?>{'a': 'test\uFFFD', 'b': JsonRaw('{"a":1,"a":2}')},
        fields: 'a, b',
        expectError: false,
        result: '{"a":"test\uFFFD","b":{"a":2}}',
      ),
    ];

    for (final _Scenario s in scenarios) {
      test(s.name, () {
        Object? result;
        bool hasErr = false;
        try {
          result = pick(s.data, s.fields).toJson();
        } on Object {
          hasErr = true;
        }

        expect(hasErr, s.expectError);

        if (hasErr) {
          return;
        }

        expect(deterministicJson(result), s.result);
      });
    }
  });
}
