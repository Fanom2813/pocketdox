// Ported from: core/fields_list_test.go
import 'dart:convert';
import 'dart:typed_data';

import 'package:pocketdox/src/core/fields_list.dart';
import 'package:pocketdox/src/core/field_bool.dart';
import 'package:pocketdox/src/core/field_email.dart';
import 'package:pocketdox/src/core/field_number.dart';
import 'package:pocketdox/src/core/field_text.dart';
import 'package:pocketdox/src/core/field_url.dart';
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/collection_model.dart';
import 'package:pocketdox/src/core/field.dart';
import 'package:pocketdox/src/tools/types/types.dart';
import 'package:test/test.dart';

import '../support/request.dart';

typedef _FieldsListAddMarshaledJSON0 = ({
  String name,
  String raw,
  bool expectError,
  Map<String, String> expectedFields,
});
typedef _FieldsListAddAt0 = ({int position, List<String> expected});
typedef _FieldsListAddMarshaledJSONAt0 = ({
  int position,
  List<String> expected,
});
typedef _FieldsListScan0 = ({
  String name,
  Object? data,
  bool expectError,
  String expectJSON,
});
typedef _FieldsListJSON0 = ({
  String name,
  String data,
  bool expectError,
  String expectJSON,
});

void main() {
  test('NewFieldsList', () async {
    final FieldsList fields = FieldsList(<Field>[
      (TextField()
        ..id = 'id1'
        ..name = 'test1'),
      (TextField()..name = 'test2'),
      // should replace the original id1 field
      (TextField()
        ..id = 'id1'
        ..name = 'test1_new'),
    ]);

    if (fields.length != 2) {
      fail('Expected 2 fields, got ${fields.length} ($fields)');
    }

    for (final Field f in fields) {
      if (f.id == '') {
        fail('Expected field id to be set, found empty id for field $f');
      }
    }

    if (fields[0].name != 'test1_new') {
      fail('Expected field with name test1_new, got ${fields[0].name}');
    }

    if (fields[1].name != 'test2') {
      fail('Expected field with name test2, got ${fields[1].name}');
    }
  });

  test('FieldsListClone', () async {
    final TextField f1 = (TextField()..name = 'test1');
    final EmailField f2 = (EmailField()..name = 'test2');
    final FieldsList s1 = FieldsList(<Field>[f1, f2]);

    final FieldsList s2 = s1.clone();

    final String s1Str = s1.toString();
    final String s2Str = s2.toString();

    if (s1Str != s2Str) {
      fail('Expected the cloned list to be equal, got \n$s1\nVS\n$s2');
    }

    // change in one list shouldn't result to change in the other
    // (aka. check if it is a deep clone)
    s1[0].name = 'test1_update';
    if (s2[0].name != 'test1') {
      fail('Expected s2 field name to not change, got ${s2[0].name}');
    }
  });

  test('FieldsListFieldNames', () async {
    final TextField f1 = (TextField()..name = 'test1');
    final EmailField f2 = (EmailField()..name = 'test2');
    final FieldsList testFieldsList = FieldsList(<Field>[f1, f2]);

    final List<String> result = testFieldsList.fieldNames();

    final List<String> expected = <String>[f1.name, f2.name];

    if (result.length != expected.length) {
      fail(
        'Expected ${expected.length} slice elements, got ${result.length}\n$result',
      );
    }

    for (final String name in expected) {
      if (!result.contains(name)) {
        fail('Missing name $name in $result');
      }
    }
  });

  test('FieldsListAsMap', () async {
    final TextField f1 = (TextField()..name = 'test1');
    final EmailField f2 = (EmailField()..name = 'test2');
    final FieldsList testFieldsList = FieldsList(<Field>[f1, f2]);

    final Map<String, Field> result = testFieldsList.asFieldMap();

    final List<String> expectedIndexes = <String>[f1.name, f2.name];

    if (result.length != expectedIndexes.length) {
      fail(
        'Expected ${expectedIndexes.length} map elements, got ${result.length}\n$result',
      );
    }

    for (final String index in expectedIndexes) {
      if (!result.containsKey(index)) {
        fail('Missing index $index');
      }
    }
  });

  test('FieldsListGetById', () async {
    final TextField f1 = (TextField()
      ..id = 'id1'
      ..name = 'test1');
    final EmailField f2 = (EmailField()
      ..id = 'id2'
      ..name = 'test2');
    final FieldsList testFieldsList = FieldsList(<Field>[f1, f2]);

    // missing field id
    final Field? result1 = testFieldsList.getById('test1');
    if (result1 != null) {
      fail('Found unexpected field $result1');
    }

    // existing field id
    final Field? result2 = testFieldsList.getById('id2');
    if (result2 == null || result2.id != 'id2') {
      fail('Cannot find field with id ${'id2'}, got $result2 ');
    }
  });

  test('FieldsListGetByName', () async {
    final TextField f1 = (TextField()
      ..id = 'id1'
      ..name = 'test1');
    final EmailField f2 = (EmailField()
      ..id = 'id2'
      ..name = 'test2');
    final FieldsList testFieldsList = FieldsList(<Field>[f1, f2]);

    // missing field name
    final Field? result1 = testFieldsList.getByName('id1');
    if (result1 != null) {
      fail('Found unexpected field $result1');
    }

    // existing field name
    final Field? result2 = testFieldsList.getByName('test2');
    if (result2 == null || result2.name != 'test2') {
      fail('Cannot find field with name ${'test2'}, got $result2 ');
    }
  });

  test('FieldsListRemove', () async {
    final FieldsList testFieldsList = FieldsList(<Field>[
      (TextField()
        ..id = 'id1'
        ..name = 'test1'),
      (TextField()
        ..id = 'id2'
        ..name = 'test2'),
      (TextField()
        ..id = 'id3'
        ..name = 'test3'),
      (TextField()
        ..id = 'id4'
        ..name = 'test4'),
      (TextField()
        ..id = 'id5'
        ..name = 'test5'),
      (TextField()
        ..id = 'id6'
        ..name = 'test6'),
    ]);

    // remove by id
    testFieldsList.removeById('id2');
    // should do nothing
    testFieldsList.removeById('test3');

    // remove by name
    testFieldsList.removeByName('test5');
    // should do nothing
    testFieldsList.removeByName('id6');

    final List<String> expected = <String>['test1', 'test3', 'test4', 'test6'];

    if (testFieldsList.length != expected.length) {
      fail(
        'Expected ${expected.length}, got ${testFieldsList.length}\n$testFieldsList',
      );
    }

    for (final String name in expected) {
      {
        final Object? f = testFieldsList.getByName(name);
        if (f == null) {
          fail('Missing field $name');
        }
      }
    }
  });

  test('FieldsListAdd', () async {
    final TextField f0 = (TextField());
    final TextField f1 = (TextField()..name = 'test1');
    final TextField f2 = (TextField()
      ..id = 'f2Id'
      ..name = 'test2');
    final TextField f3 = (TextField()
      ..id = 'f3Id'
      ..name = 'test3');
    final FieldsList testFieldsList = FieldsList(<Field>[f0, f1, f2, f3]);

    final EmailField f2New = (EmailField()
      ..id = 'f2Id'
      ..name = 'test2_new');
    final URLField f4 = (URLField()..name = 'test4');

    testFieldsList.add(f2New);
    testFieldsList.add(f4);

    if (testFieldsList.length != 5) {
      fail('Expected 5, got ${testFieldsList.length}\n$testFieldsList');
    }

    // check if each field has id
    for (final Field f in testFieldsList) {
      if (f.id == '') {
        fail('Expected field id to be set, found empty id for field $f');
      }
    }

    // check if f2 field was replaced
    {
      final Field? f = testFieldsList.getById('f2Id');
      if (f == null || f.type() != fieldTypeEmail) {
        fail('Expected f2 field to be replaced, found $f');
      }
    }

    // check if f4 was added
    {
      final Field? f = testFieldsList.getByName('test4');
      if (f == null || f.name != 'test4') {
        fail('Expected f4 field to be added, found $f');
      }
    }
  });

  group('FieldsListAddMarshaledJSON', () {
    final List<_FieldsListAddMarshaledJSON0>
    scenarios = <_FieldsListAddMarshaledJSON0>[
      (
        name: 'nil',
        raw: '',
        expectError: false,
        expectedFields: <String, String>{'abc': fieldTypeNumber},
      ),
      (
        name: 'empty array',
        raw: '[]',
        expectError: false,
        expectedFields: <String, String>{'abc': fieldTypeNumber},
      ),
      (
        name: 'empty object',
        raw: '{}',
        expectError: true,
        expectedFields: <String, String>{'abc': fieldTypeNumber},
      ),
      (
        name: 'array with empty object',
        raw: '[{}]',
        expectError: true,
        expectedFields: <String, String>{'abc': fieldTypeNumber},
      ),
      (
        name: 'single object with invalid type',
        raw: '{"type":"missing","name":"test"}',
        expectError: true,
        expectedFields: <String, String>{'abc': fieldTypeNumber},
      ),
      (
        name: 'single object with valid type',
        raw: '{"type":"text","name":"test"}',
        expectError: false,
        expectedFields: <String, String>{
          'abc': fieldTypeNumber,
          'test': fieldTypeText,
        },
      ),
      (
        name: 'array of object with valid types',
        raw: '[{"type":"text","name":"test1"},{"type":"url","name":"test2"}]',
        expectError: false,
        expectedFields: <String, String>{
          'abc': fieldTypeNumber,
          'test1': fieldTypeText,
          'test2': fieldTypeURL,
        },
      ),
      (
        name: 'fields with duplicated ids should replace existing fields',
        raw: '[{"type":"text","name":"test1"},{"type":"url","name":"test2"},{"type":"text","name":"abc2", "id":"abc_id"}]',
        expectError: false,
        expectedFields: <String, String>{
          'abc2': fieldTypeText,
          'test1': fieldTypeText,
          'test2': fieldTypeURL,
        },
      ),
    ];

    for (final _FieldsListAddMarshaledJSON0 s in scenarios) {
      test(s.name, () async {
        Object? err;
        final FieldsList testList = FieldsList(<Field>[
          (NumberField()
            ..name = 'abc'
            ..id = 'abc_id'),
        ]);
        err = await errOf(() => testList.addMarshaledJSON(s.raw));

        final bool hasErr = err != null;
        if (hasErr != s.expectError) {
          fail('Expected hasErr ${s.expectError}, got $hasErr');
        }

        if (s.expectedFields.length != testList.length) {
          fail(
            'Expected ${s.expectedFields.length} fields, got ${testList.length}',
          );
        }

        for (final MapEntry<String, String> e in s.expectedFields.entries) {
          final String fieldName = e.key;
          final String typ = e.value;
          final Field? f = testList.getByName(fieldName);

          if (f == null) {
            fail('Missing expected field $fieldName');
          }

          if (f.type() != typ) {
            fail('Expect field $fieldName to has type $typ, got ${f.type()}');
          }
        }
      });
    }
  });

  group('FieldsListAddAt', () {
    final List<_FieldsListAddAt0> scenarios = <_FieldsListAddAt0>[
      (
        position: -2,
        expected: <String>['test1', 'test2_new', 'test3', 'test4'],
      ),
      (
        position: -1,
        expected: <String>['test1', 'test2_new', 'test3', 'test4'],
      ),
      (position: 0, expected: <String>['test2_new', 'test4', 'test1', 'test3']),
      (position: 1, expected: <String>['test1', 'test2_new', 'test4', 'test3']),
      (position: 2, expected: <String>['test1', 'test3', 'test2_new', 'test4']),
      (position: 3, expected: <String>['test1', 'test3', 'test2_new', 'test4']),
      (position: 4, expected: <String>['test1', 'test3', 'test2_new', 'test4']),
      (position: 5, expected: <String>['test1', 'test3', 'test2_new', 'test4']),
    ];

    for (final _FieldsListAddAt0 s in scenarios) {
      test(s.position.toString(), () async {
        final TextField f1 = (TextField()
          ..id = 'f1Id'
          ..name = 'test1');
        final TextField f2 = (TextField()
          ..id = 'f2Id'
          ..name = 'test2');
        final TextField f3 = (TextField()
          ..id = 'f3Id'
          ..name = 'test3');
        final FieldsList testFieldsList = FieldsList(<Field>[f1, f2, f3]);

        final EmailField f2New = (EmailField()
          ..id = 'f2Id'
          ..name = 'test2_new');
        final URLField f4 = (URLField()..name = 'test4');
        testFieldsList.addAt(s.position, <Field>[f2New, f4]);

        final String rawNames = encodeJson(testFieldsList.fieldNames());

        final String rawExpected = encodeJson(s.expected);

        if (rawNames != rawExpected) {
          fail('Expected fields\n$rawExpected\ngot\n$rawNames');
        }
      });
    }
  });

  group('FieldsListAddMarshaledJSONAt', () {
    final List<_FieldsListAddMarshaledJSONAt0>
    scenarios = <_FieldsListAddMarshaledJSONAt0>[
      (
        position: -2,
        expected: <String>['test1', 'test2_new', 'test3', 'test4'],
      ),
      (
        position: -1,
        expected: <String>['test1', 'test2_new', 'test3', 'test4'],
      ),
      (position: 0, expected: <String>['test2_new', 'test4', 'test1', 'test3']),
      (position: 1, expected: <String>['test1', 'test2_new', 'test4', 'test3']),
      (position: 2, expected: <String>['test1', 'test3', 'test2_new', 'test4']),
      (position: 3, expected: <String>['test1', 'test3', 'test2_new', 'test4']),
      (position: 4, expected: <String>['test1', 'test3', 'test2_new', 'test4']),
      (position: 5, expected: <String>['test1', 'test3', 'test2_new', 'test4']),
    ];

    for (final _FieldsListAddMarshaledJSONAt0 s in scenarios) {
      test(s.position.toString(), () async {
        final TextField f1 = (TextField()
          ..id = 'f1Id'
          ..name = 'test1');
        final TextField f2 = (TextField()
          ..id = 'f2Id'
          ..name = 'test2');
        final TextField f3 = (TextField()
          ..id = 'f3Id'
          ..name = 'test3');
        final FieldsList testFieldsList = FieldsList(<Field>[f1, f2, f3]);

        testFieldsList.addMarshaledJSONAt(
          s.position,
          '[\n\t\t\t\t{"id":"f2Id", "name":"test2_new", "type": "text"},\n\t\t\t\t{"name": "test4", "type": "text"}\n\t\t\t]',
        );

        final String rawNames = encodeJson(testFieldsList.fieldNames());

        final String rawExpected = encodeJson(s.expected);

        if (rawNames != rawExpected) {
          fail('Expected fields\n$rawExpected\ngot\n$rawNames');
        }
      });
    }
  });

  group('FieldsListStringAndValue', () {
    test('empty list', () async {
      FieldsList testFieldsList = FieldsList(<Field>[]);

      String str = testFieldsList.toString();
      if (str != '[]') {
        fail('Expected empty slice, got\n$str');
      }

      final String v = testFieldsList.toString(); // Go: driver.Valuer Value()
      if (v != str) {
        fail('Expected String and Value to match');
      }
    });

    test('list with fields', () async {
      final FieldsList testFieldsList = FieldsList(<Field>[
        (TextField()
          ..id = 'f1id'
          ..name = 'test1'),
        (BoolField()
          ..id = 'f2id'
          ..name = 'test2'),
        (URLField()
          ..id = 'f3id'
          ..name = 'test3'),
      ]);

      final String str = testFieldsList.toString();

      // Go: driver.Valuer Value(); in Dart the value is the String itself
      final String v = testFieldsList.toString();
      if (v != str) {
        fail('Expected String and Value to match');
      }

      final List<String> expectedParts = <String>[
        '"type":"bool"',
        '"type":"url"',
        '"type":"text"',
        '"id":"f1id"',
        '"id":"f2id"',
        '"id":"f3id"',
        '"name":"test1"',
        '"name":"test2"',
        '"name":"test3"',
      ];

      for (final String part in expectedParts) {
        if (!str.contains(part)) {
          fail('Missing $part in\nn$str');
        }
      }
    });
  });

  group('FieldsListScan', () {
    final List<_FieldsListScan0> scenarios = <_FieldsListScan0>[
      (name: 'nil', data: null, expectError: false, expectJSON: '[]'),
      (name: 'empty string', data: '', expectError: false, expectJSON: '[]'),
      (
        name: 'empty byte',
        data: Uint8List(0),
        expectError: false,
        expectJSON: '[]',
      ),
      (
        name: 'empty string array',
        data: '[]',
        expectError: false,
        expectJSON: '[]',
      ),
      (
        name: 'invalid string',
        data: 'invalid',
        expectError: true,
        expectJSON: '[]',
      ),
      (name: 'non-string', data: 123, expectError: true, expectJSON: '[]'),
      (
        name: 'item with no field type',
        data: '[{}]',
        expectError: true,
        expectJSON: '[]',
      ),
      (
        name: 'unknown field type',
        data: '[{"id":"123","name":"test1","type":"unknown"},{"id":"456","name":"test2","type":"bool"}]',
        expectError: true,
        expectJSON: '[]',
      ),
      (
        name: 'only the minimum field options',
        data: '[{"id":"123","name":"test1","type":"text","required":true},{"id":"456","name":"test2","type":"bool"}]',
        expectError: false,
        expectJSON: '[{"autogeneratePattern":"","help":"","hidden":false,"id":"123","max":0,"min":0,"name":"test1","pattern":"","presentable":false,"primaryKey":false,"required":true,"system":false,"type":"text"},{"help":"","hidden":false,"id":"456","name":"test2","presentable":false,"required":false,"system":false,"type":"bool"}]',
      ),
      (
        name: 'all field options',
        data: '[{"autogeneratePattern":"","help":"abc","hidden":true,"id":"123","max":12,"min":0,"name":"test1","pattern":"","presentable":true,"primaryKey":false,"required":true,"system":false,"type":"text"},{"help":"def","hidden":false,"id":"456","name":"test2","presentable":false,"required":false,"system":true,"type":"bool"}]',
        expectError: false,
        expectJSON: '[{"autogeneratePattern":"","help":"abc","hidden":true,"id":"123","max":12,"min":0,"name":"test1","pattern":"","presentable":true,"primaryKey":false,"required":true,"system":false,"type":"text"},{"help":"def","hidden":false,"id":"456","name":"test2","presentable":false,"required":false,"system":true,"type":"bool"}]',
      ),
    ];

    for (final _FieldsListScan0 s in scenarios) {
      test(s.name, () async {
        Object? err;
        final FieldsList testFieldsList = FieldsList();

        // Go Scan(value) fills the receiver; the Dart equivalent is FieldsList.fromJson (the []byte case is its text)
        err = await errOf(
          () => testFieldsList.addAll(
            FieldsList.fromJson(
              s.data is Uint8List ? utf8.decode(s.data as Uint8List) : s.data,
            ),
          ),
        );

        final bool hasErr = err != null;
        if (hasErr != s.expectError) {
          fail('Expected hasErr ${s.expectError}, got $hasErr ($err)');
        }

        final String str = testFieldsList.toString();
        if (str != s.expectJSON) {
          fail('Expected\n${s.expectJSON}\ngot\n$str');
        }
      });
    }
  });

  group('FieldsListJSON', () {
    final List<_FieldsListJSON0> scenarios = <_FieldsListJSON0>[
      (name: 'empty string', data: '', expectError: true, expectJSON: '[]'),
      (
        name: 'invalid string',
        data: 'invalid',
        expectError: true,
        expectJSON: '[]',
      ),
      (
        name: 'empty string array',
        data: '[]',
        expectError: false,
        expectJSON: '[]',
      ),
      (
        name: 'item with no field type',
        data: '[{}]',
        expectError: true,
        expectJSON: '[]',
      ),
      (
        name: 'unknown field type',
        data: '[{"id":"123","name":"test1","type":"unknown"},{"id":"456","name":"test2","type":"bool"}]',
        expectError: true,
        expectJSON: '[]',
      ),
      (
        name: 'only the minimum field options',
        data: '[{"id":"123","name":"test1","type":"text","required":true},{"id":"456","name":"test2","type":"bool"}]',
        expectError: false,
        expectJSON: '[{"autogeneratePattern":"","help":"","hidden":false,"id":"123","max":0,"min":0,"name":"test1","pattern":"","presentable":false,"primaryKey":false,"required":true,"system":false,"type":"text"},{"help":"","hidden":false,"id":"456","name":"test2","presentable":false,"required":false,"system":false,"type":"bool"}]',
      ),
      (
        name: 'all field options',
        data: '[{"autogeneratePattern":"","help":"abc","hidden":true,"id":"123","max":12,"min":0,"name":"test1","pattern":"","presentable":true,"primaryKey":false,"required":true,"system":false,"type":"text"},{"help":"def","hidden":false,"id":"456","name":"test2","presentable":false,"required":false,"system":true,"type":"bool"}]',
        expectError: false,
        expectJSON: '[{"autogeneratePattern":"","help":"abc","hidden":true,"id":"123","max":12,"min":0,"name":"test1","pattern":"","presentable":true,"primaryKey":false,"required":true,"system":false,"type":"text"},{"help":"def","hidden":false,"id":"456","name":"test2","presentable":false,"required":false,"system":true,"type":"bool"}]',
      ),
    ];

    for (final _FieldsListJSON0 s in scenarios) {
      test(s.name, () async {
        Object? err;
        final FieldsList testFieldsList = FieldsList();

        err = await errOf(
          () => testFieldsList.addAll(FieldsList.fromJson(jsonDecode(s.data))),
        );

        final bool hasErr = err != null;
        if (hasErr != s.expectError) {
          fail('Expected hasErr ${s.expectError}, got $hasErr ($err)');
        }

        final String raw = testFieldsList.toString();

        final String str = raw;
        if (str != s.expectJSON) {
          fail('Expected\n${s.expectJSON}\ngot\n$str');
        }
      });
    }
  });
}
