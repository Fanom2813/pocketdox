// Partial port of: core/record_model_test.go (missing: TestRecordUnmarshalJSONField, because Dart has no
// Record.unmarshalJSONField; TestRecordUnmarshalJSON goes through Record.load of the decoded JSON, which is what
// the Go UnmarshalJSON does)
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/tools/cast.dart';
import 'package:dox_core/dox_core.dart' show JSON;
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/core/field.dart';
import 'package:pocketdox/src/core/field_bool.dart';
import 'package:pocketdox/src/core/field_file.dart';
import 'package:pocketdox/src/core/field_json.dart';
import 'package:pocketdox/src/core/field_number.dart';
import 'package:pocketdox/src/core/field_relation.dart';
import 'package:pocketdox/src/core/field_select.dart';
import 'package:pocketdox/src/core/field_text.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/tools/filesystem/file.dart' as fs;
import 'package:pocketdox/src/tools/hook/hook.dart';
import 'package:pocketdox/src/tools/types/types.dart';
import 'package:test/test.dart';

import '../support/deterministic_json.dart';
import '../support/request.dart';
import '../support/test_app.dart';
import '../support/validation_errors.dart';

/// The Go mockField: a text field with extra getter/setter modifiers.
class _MockField extends TextField implements GetterFinder {
  @override
  GetterFunc? findGetter(String key) {
    if (key == '$name:test') {
      return (Record record) => 'modifier_get';
    }
    return null;
  }

  @override
  SetterFunc? findSetter(String key) {
    if (key == name) {
      return (Record record, Object? raw) =>
          record.setRaw(name, toStringValue(raw));
    }
    if (key == '$name:test') {
      return (Record record, Object? raw) =>
          record.setRaw(name, 'modifier_set');
    }
    return null;
  }
}

typedef _PublicExport = ({
  String name,
  Collection collection,
  bool ignoreEmailVisibility,
  bool withCustomData,
  List<String> hideFields,
  List<String> unhideFields,
  String expectedJSON,
});

String _marshal(Record r) => jsonEncode(r);

void main() {
  test('NewRecord', () {
    final Collection collection = newBaseCollection('test');
    collection.fields.add(BoolField()..name = 'status');

    final Record m = newRecord(collection);

    final String rawData = deterministicJson(
      m.fieldsData(),
    ); // should be initialized with the defaults

    const String expected = '{"id":"","status":false}';

    expect(
      rawData,
      expected,
      reason: 'Expected schema data\n$expected\ngot\n$rawData',
    );
  });

  test('RecordCollection', () {
    final Collection collection = newBaseCollection('test');

    final Record m = newRecord(collection);

    expect(
      m.collection().name,
      collection.name,
      reason:
          'Expected collection with name ${collection.name}, got ${m.collection().name}',
    );
  });

  test('RecordTableName', () {
    final Collection collection = newBaseCollection('test');

    final Record m = newRecord(collection);

    expect(
      m.tableName(),
      collection.name,
      reason: 'Expected table ${collection.name}, got ${m.tableName()}',
    );
  });

  test('RecordPostScan', () {
    final Collection collection = newBaseCollection('test_collection');
    collection.fields.add(TextField()..name = 'test');

    final Record m = newRecord(collection);

    // calling PostScan without id
    expect(
      () => m.postScan(),
      throwsA(anything),
      reason: 'Expected PostScan id error, got nil',
    );

    m.id = 'test_id';
    m.set('test', 'abc');

    expect(m.isNew(), isTrue, reason: '[before PostScan] Expected IsNew true');
    expect(
      m.original().pk(),
      '',
      reason:
          '[before PostScan] Expected the original PK to be empty string, got ${m.original().pk()}',
    );
    expect(
      m.original().get('test'),
      '',
      reason: "[before PostScan] Expected the original 'test' field to be empty string",
    );

    m.postScan();

    expect(m.isNew(), isFalse, reason: '[after PostScan] Expected IsNew false');
    expect(
      m.original().pk(),
      'test_id',
      reason:
          '[after PostScan] Expected the original PK to be "test_id", got ${m.original().pk()}',
    );
    expect(
      m.original().get('test'),
      'abc',
      reason:
          '[after PostScan] Expected the original \'test\' field to be "abc"',
    );
  });

  test('RecordHookTags', () {
    final Collection collection = newBaseCollection('test');

    final Record m = newRecord(collection);

    final List<String> tags = m.hookTags();

    final List<String> expectedTags = <String>[collection.id, collection.name];

    expect(
      tags.length,
      expectedTags.length,
      reason: 'Expected tags\n$expectedTags\ngot\n$tags',
    );

    for (final String tag in tags) {
      expect(
        expectedTags,
        contains(tag),
        reason: 'Missing expected tag "$tag"',
      );
    }
  });

  test('RecordBaseFilesPath', () {
    final Collection collection = newBaseCollection('test');

    final Record m = newRecord(collection);
    m.id = 'abc';

    final String result = m.baseFilesPath();
    final String expected = '${collection.baseFilesPath()}/${m.id}';
    expect(result, expected, reason: 'Expected "$expected", got "$result"');
  });

  test('RecordOriginal', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final Record record = app.findAuthRecordByEmail(
      'users',
      'test@example.com',
    );
    final String originalId = record.id;
    final String originalName = record.getString('name');

    final List<String> extraFieldsCheck = <String>['"email":', '"custom":'];

    // change the fields
    record.id = 'changed';
    record.set('name', 'name_new');
    record.set('custom', 'test_custom');
    record.setExpand(<String, Object?>{'test': 123});
    record.ignoreEmailVisibility(true);
    record.ignoreUnchangedFields(true);
    record.withCustomData(true);
    record.unhide(record.collection().fields.fieldNames());

    // ensure that the email visibility and the custom data toggles are active
    final String rawStr = _marshal(record);
    for (final String f in extraFieldsCheck) {
      expect(rawStr, contains(f), reason: 'Expected $f in\n$rawStr');
    }

    // check changes
    expect(
      record.getString('name'),
      'name_new',
      reason:
          'Expected name to be "name_new", got "${record.getString('name')}"',
    );
    expect(
      record.getString('custom'),
      'test_custom',
      reason:
          'Expected custom to be "test_custom", got "${record.getString('custom')}"',
    );

    // check original
    expect(
      record.original().pk(),
      originalId,
      reason:
          'Expected the original PK to be "$originalId", got ${record.original().pk()}',
    );
    expect(
      record.original().id,
      originalId,
      reason:
          'Expected the original id to be "$originalId", got "${record.original().id}"',
    );
    expect(
      record.original().getString('name'),
      originalName,
      reason:
          'Expected the original name to be "$originalName", got "${record.original().getString('name')}"',
    );
    expect(
      record.original().getString('custom'),
      '',
      reason: 'Expected the original custom to be empty',
    );
    expect(
      record.original().expand().length,
      0,
      reason:
          'Expected empty original expand, got\n${record.original().expand()}',
    );

    // ensure that the email visibility and the custom flag toggles weren't copied
    final String originalRawStr = _marshal(record.original());
    for (final String f in extraFieldsCheck) {
      expect(
        originalRawStr,
        isNot(contains(f)),
        reason: "Didn't expected $f in original\n$originalRawStr",
      );
    }

    // loading new data shouldn't affect the original state
    record.load(<String, Object?>{'name': 'name_new2'});

    expect(
      record.getString('name'),
      'name_new2',
      reason:
          'Expected name to be "name_new2", got "${record.getString('name')}"',
    );
    expect(
      record.original().getString('name'),
      originalName,
      reason:
          'Expected the original name still to be "$originalName", got "${record.original().getString('name')}"',
    );
  });

  test('RecordFresh', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final Record record = app.findAuthRecordByEmail(
      'users',
      'test@example.com',
    );
    final String originalId = record.id;

    final List<String> extraFieldsCheck = <String>['"email":', '"custom":'];

    final DateTimeValue autodateTest = nowDateTime();

    // change the fields
    record.id = 'changed';
    record.set('name', 'name_new');
    record.set('custom', 'test_custom');
    record.setRaw('created', autodateTest);
    record.setExpand(<String, Object?>{'test': 123});
    record.ignoreEmailVisibility(true);
    record.ignoreUnchangedFields(true);
    record.withCustomData(true);
    record.unhide(record.collection().fields.fieldNames());

    // ensure that the email visibility and the custom data toggles are active
    final String rawStr = _marshal(record);
    for (final String f in extraFieldsCheck) {
      expect(rawStr, contains(f), reason: 'Expected $f in\n$rawStr');
    }

    // check changes
    expect(
      record.getString('name'),
      'name_new',
      reason:
          'Expected name to be "name_new", got "${record.getString('name')}"',
    );
    expect(
      record.getDateTime('created').toString(),
      autodateTest.toString(),
      reason:
          'Expected created to be "$autodateTest", got "${record.getDateTime('created')}"',
    );
    expect(
      record.getString('custom'),
      'test_custom',
      reason:
          'Expected custom to be "test_custom", got "${record.getString('custom')}"',
    );

    // check fresh
    expect(
      record.fresh().lastSavedPK(),
      originalId,
      reason:
          'Expected the fresh LastSavedPK to be "$originalId", got ${record.fresh().lastSavedPK()}',
    );
    expect(
      record.fresh().pk(),
      record.id,
      reason:
          'Expected the fresh PK to be "${record.id}", got ${record.fresh().pk()}',
    );
    expect(
      record.fresh().id,
      record.id,
      reason:
          'Expected the fresh id to be "${record.id}", got "${record.fresh().id}"',
    );
    expect(
      record.fresh().getString('name'),
      record.getString('name'),
      reason:
          'Expected the fresh name to be "${record.getString('name')}", got "${record.fresh().getString('name')}"',
    );
    expect(
      record.fresh().getDateTime('created').toString(),
      autodateTest.toString(),
      reason:
          'Expected the fresh created to be "$autodateTest", got "${record.fresh().getDateTime('created')}"',
    );
    expect(
      record.fresh().getDateTime('updated').toString(),
      record.getDateTime('updated').toString(),
      reason:
          'Expected the fresh updated to be "${record.getDateTime('updated')}", got "${record.fresh().getDateTime('updated')}"',
    );
    expect(
      record.fresh().getString('custom'),
      '',
      reason:
          'Expected the fresh custom to be empty, got "${record.fresh().getString('custom')}"',
    );
    expect(
      record.fresh().expand().length,
      0,
      reason: 'Expected empty fresh expand, got\n${record.fresh().expand()}',
    );

    // ensure that the email visibility and the custom flag toggles weren't copied
    final String freshRawStr = _marshal(record.fresh());
    for (final String f in extraFieldsCheck) {
      expect(
        freshRawStr,
        isNot(contains(f)),
        reason: "Didn't expected $f in fresh\n$freshRawStr",
      );
    }
  });

  test('RecordClone', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final Record record = app.findAuthRecordByEmail(
      'users',
      'test@example.com',
    );
    final String originalId = record.id;

    final List<String> extraFieldsCheck = <String>['"email":', '"custom":'];

    final DateTimeValue autodateTest = nowDateTime();

    // change the fields
    record.id = 'changed';
    record.set('name', 'name_new');
    record.set('custom', 'test_custom');
    record.setRaw('created', autodateTest);
    record.setExpand(<String, Object?>{'test': 123});
    record.ignoreEmailVisibility(true);
    record.withCustomData(true);
    record.unhide(record.collection().fields.fieldNames());

    // ensure that the email visibility and the custom data toggles are active
    final String rawStr = _marshal(record);
    for (final String f in extraFieldsCheck) {
      expect(rawStr, contains(f), reason: 'Expected $f in\n$rawStr');
    }

    // check changes
    expect(
      record.getString('name'),
      'name_new',
      reason:
          'Expected name to be "name_new", got "${record.getString('name')}"',
    );
    expect(
      record.getDateTime('created').toString(),
      autodateTest.toString(),
      reason:
          'Expected created to be "$autodateTest", got "${record.getDateTime('created')}"',
    );
    expect(
      record.getString('custom'),
      'test_custom',
      reason:
          'Expected custom to be "test_custom", got "${record.getString('custom')}"',
    );

    // check clone
    expect(
      record.clone().lastSavedPK(),
      originalId,
      reason:
          'Expected the clone LastSavedPK to be "$originalId", got ${record.clone().lastSavedPK()}',
    );
    expect(
      record.clone().pk(),
      record.id,
      reason:
          'Expected the clone PK to be "${record.id}", got ${record.clone().pk()}',
    );
    expect(
      record.clone().id,
      record.id,
      reason:
          'Expected the clone id to be "${record.id}", got "${record.clone().id}"',
    );
    expect(
      record.clone().getString('name'),
      record.getString('name'),
      reason:
          'Expected the clone name to be "${record.getString('name')}", got "${record.clone().getString('name')}"',
    );
    expect(
      record.clone().getDateTime('created').toString(),
      autodateTest.toString(),
      reason:
          'Expected the clone created to be "$autodateTest", got "${record.clone().getDateTime('created')}"',
    );
    expect(
      record.clone().getDateTime('updated').toString(),
      record.getDateTime('updated').toString(),
      reason:
          'Expected the clone updated to be "${record.getDateTime('updated')}", got "${record.clone().getDateTime('updated')}"',
    );
    expect(
      record.clone().getString('custom'),
      'test_custom',
      reason:
          'Expected the clone custom to be "test_custom", got "${record.clone().getString('custom')}"',
    );
    expect(
      record.clone().expand().containsKey('test'),
      isTrue,
      reason: 'Expected non-empty clone expand',
    );

    // ensure that the email visibility and the custom data toggles state were copied
    final String cloneRawStr = _marshal(record.clone());
    for (final String f in extraFieldsCheck) {
      expect(
        cloneRawStr,
        contains(f),
        reason: 'Expected $f in clone\n$cloneRawStr',
      );
    }
  });

  test('RecordExpand', () {
    final Record record = newRecord(newBaseCollection('test'));

    Map<String, Object?> expand = record.expand();
    expect(expand.length, 0, reason: 'Expected empty map expand, got $expand');

    final Map<String, Object?> data1 = <String, Object?>{'a': 123, 'b': 456};
    final Map<String, Object?> data2 = <String, Object?>{'c': 123};
    record.setExpand(data1);
    record.setExpand(data2); // should overwrite the previous call

    // modify the expand map to check for shallow copy
    data2['d'] = 456;

    expand = record.expand();
    expect(expand.length, 1, reason: 'Expected empty map expand, got $expand');
    expect(
      expand['c'],
      123,
      reason: 'Expected to find expand.c 123, got ${expand['c']}',
    );
  });

  test('RecordMergeExpand', () {
    final Collection collection = newBaseCollection('test');
    collection.id = '_pbc_123';

    Record rec(String id) => newRecord(collection)..id = id;

    final Record m = rec('m');

    // a
    final Record a = rec('a');
    final Record a1 = rec('a1');
    final Record a2 = rec('a2');
    final Record a3 = rec('a3');
    final Record a31 = rec('a31');
    final Record a32 = rec('a32');
    a.setExpand(<String, Object?>{
      'a1': a1,
      'a23': <Record>[a2, a3],
    });
    a3.setExpand(<String, Object?>{
      'a31': a31,
      'a32': <Record>[a32],
    });

    // b
    final Record b = rec('b');
    final Record b1 = rec('b1');
    b.setExpand(<String, Object?>{'b1': b1});

    // c
    final Record c = rec('c');

    // load initial expand
    m.setExpand(<String, Object?>{
      'a': a,
      'b': b,
      'c': <Record>[c],
    });

    // a (new)
    final Record aNew = rec(a.id);
    final Record a3New = rec(a3.id);
    final Record a32New = rec('a32New');
    final Record a33New = rec('a33New');
    a3New.setExpand(<String, Object?>{
      'a32': <Record>[a32New],
      'a33New': a33New,
    });
    aNew.setExpand(<String, Object?>{
      'a23': <Record>[a2, a3New],
    });

    // b (new)
    final Record bNew = rec('bNew');
    final Record dNew = rec('dNew');

    // merge expands
    m.mergeExpand(<String, Object?>{
      'a': aNew,
      'b': <Record>[bNew],
      'dNew': dNew,
    });

    final Map<String, Object?> result = m.expand();

    final String rawStr = deterministicJson(result);

    const String expected =
        '{"a":{"collectionId":"_pbc_123","collectionName":"test","expand":{"a1":{"collectionId":"_pbc_123","collectionName":"test","id":"a1"},"a23":[{"collectionId":"_pbc_123","collectionName":"test","id":"a2"},{"collectionId":"_pbc_123","collectionName":"test","expand":{"a31":{"collectionId":"_pbc_123","collectionName":"test","id":"a31"},"a32":[{"collectionId":"_pbc_123","collectionName":"test","id":"a32"},{"collectionId":"_pbc_123","collectionName":"test","id":"a32New"}],"a33New":{"collectionId":"_pbc_123","collectionName":"test","id":"a33New"}},"id":"a3"}]},"id":"a"},"b":[{"collectionId":"_pbc_123","collectionName":"test","expand":{"b1":{"collectionId":"_pbc_123","collectionName":"test","id":"b1"}},"id":"b"},{"collectionId":"_pbc_123","collectionName":"test","id":"bNew"}],"c":[{"collectionId":"_pbc_123","collectionName":"test","id":"c"}],"dNew":{"collectionId":"_pbc_123","collectionName":"test","id":"dNew"}}';

    expect(rawStr, expected, reason: 'Expected \n$expected, \ngot \n$rawStr');
  });

  group('RecordMergeExpandNilCheck', () {
    final Collection collection = newBaseCollection('test');
    collection.id = '_pbc_123';

    final List<({String name, Map<String, Object?>? expand, String expected})>
    scenarios =
        <({String name, Map<String, Object?>? expand, String expected})>[
          (
            name: 'nil expand',
            expand: null,
            expected:
                '{"collectionId":"_pbc_123","collectionName":"test","id":""}',
          ),
          (
            name: 'empty expand',
            expand: <String, Object?>{},
            expected:
                '{"collectionId":"_pbc_123","collectionName":"test","id":""}',
          ),
          (
            name: 'non-empty expand',
            expand: <String, Object?>{'test': newRecord(collection)},
            expected: '{"collectionId":"_pbc_123","collectionName":"test","expand":{"test":{"collectionId":"_pbc_123","collectionName":"test","id":""}},"id":""}',
          ),
        ];

    for (final ({String name, Map<String, Object?>? expand, String expected}) s
        in scenarios) {
      test(s.name, () {
        final Record m = newRecord(collection);
        m.mergeExpand(s.expand ?? <String, Object?>{});

        final String rawStr = deterministicJson(m);

        expect(
          rawStr,
          s.expected,
          reason: 'Expected \n${s.expected}, \ngot \n$rawStr',
        );
      });
    }
  });

  test('RecordExpandedOne', () {
    final Collection collection = newBaseCollection('test');

    final Record main = newRecord(collection);

    final Record single = newRecord(collection)..id = 'single';
    final Record multiple1 = newRecord(collection)..id = 'multiple1';
    final Record multiple2 = newRecord(collection)..id = 'multiple2';

    main.setExpand(<String, Object?>{
      'single': single,
      'multiple': <Record>[multiple1, multiple2],
    });

    expect(
      main.expandedOne('missing'),
      isNull,
      reason: 'Expected nil, got ${main.expandedOne('missing')}',
    );

    Record? v = main.expandedOne('single');
    expect(v?.id, 'single', reason: 'Expected record with id "single", got $v');

    v = main.expandedOne('multiple');
    expect(
      v?.id,
      'multiple1',
      reason: 'Expected record with id "multiple1", got $v',
    );
  });

  test('RecordExpandedAll', () {
    final Collection collection = newBaseCollection('test');

    final Record main = newRecord(collection);

    final Record single = newRecord(collection)..id = 'single';
    final Record multiple1 = newRecord(collection)..id = 'multiple1';
    final Record multiple2 = newRecord(collection)..id = 'multiple2';

    main.setExpand(<String, Object?>{
      'single': single,
      'multiple': <Record>[multiple1, multiple2],
    });

    expect(
      main.expandedAll('missing'),
      isNull,
      reason: 'Expected nil, got ${main.expandedAll('missing')}',
    );

    List<Record>? v = main.expandedAll('single');
    expect(v?.length, 1, reason: 'Expected [single] slice, got $v');
    expect(v![0].id, 'single', reason: 'Expected [single] slice, got $v');

    v = main.expandedAll('multiple');
    expect(
      v?.length,
      2,
      reason: 'Expected [multiple1, multiple2] slice, got $v',
    );
    expect(
      v![0].id,
      'multiple1',
      reason: 'Expected [multiple1, multiple2] slice, got $v',
    );
    expect(
      v[1].id,
      'multiple2',
      reason: 'Expected [multiple1, multiple2] slice, got $v',
    );
  });

  test('RecordFieldsData', () {
    final Collection collection = newAuthCollection('test');
    collection.fields.add(TextField()..name = 'field1');
    collection.fields.add(TextField()..name = 'field2');

    final Record m = newRecord(collection);
    m.id = 'test_id'; // direct id assignment
    m.set('email', 'test@example.com');
    m.set('password', '123'); // hidden fields should be also returned
    m.set('tokenKey', '789');
    m.set('field1', 123);
    m.set('field2', 456);
    m.set('unknown', 789);

    final String v = deterministicJson(m.fieldsData());

    const String expected =
        '{"email":"test@example.com","emailVisibility":false,"field1":"123","field2":"456","id":"test_id","password":"123","tokenKey":"789","verified":false}';

    expect(v, expected, reason: 'Expected\n$expected\ngot\n$v');
  });

  test('RecordCustomData', () {
    final Collection collection = newAuthCollection('test');
    collection.fields.add(TextField()..name = 'field1');
    collection.fields.add(TextField()..name = 'field2');

    final Record m = newRecord(collection);
    m.id = 'test_id'; // direct id assignment
    m.set('email', 'test@example.com');
    m.set('password', '123'); // hidden fields should be also returned
    m.set('tokenKey', '789');
    m.set('field1', 123);
    m.set('field2', 456);
    m.set('unknown', 789);

    final String v = deterministicJson(m.customData());

    const String expected = '{"unknown":789}';

    expect(v, expected, reason: 'Expected\n$expected\ngot\n$v');
  });

  group('RecordSetGet', () {
    late Record record;
    setUpAll(() {
      final _MockField f1 = _MockField()..name = 'mock1';
      final _MockField f2 = _MockField()..name = 'mock2';
      final _MockField f3 = _MockField()..name = 'mock3';

      final Collection collection = newBaseCollection('test');
      collection.fields.add(TextField()..name = 'text1');
      collection.fields.add(TextField()..name = 'text2');
      collection.fields.add(f1);
      collection.fields.add(f2);
      collection.fields.add(f3);

      record = newRecord(collection);
      record.set(
        'text1',
        123,
      ); // should be converted to string using the ScanValue fallback
      record.setRaw('text2', 456);
      record.set('mock1', 1); // should be converted to string using the setter
      record.setRaw('mock2', 1);
      record.set('mock3:test', 'abc');
      record.set('unknown', 789);
    });

    test('GetRaw', () {
      final Map<String, Object?> expected = <String, Object?>{
        'text1': '123',
        'text2': 456,
        'mock1': '1',
        'mock2': 1,
        'mock3': 'modifier_set',
        'mock3:test': null,
        'unknown': 789,
      };

      for (final MapEntry<String, Object?> e in expected.entries) {
        final Object? raw = record.getRaw(e.key);
        expect(
          raw,
          e.value,
          reason: 'Expected "${e.key}" to be ${e.value}, got $raw',
        );
      }
    });

    test('Get', () {
      final Map<String, Object?> expected = <String, Object?>{
        'text1': '123',
        'text2': 456,
        'mock1': '1',
        'mock2': 1,
        'mock3': 'modifier_set',
        'mock3:test': 'modifier_get',
        'unknown': 789,
      };

      for (final MapEntry<String, Object?> e in expected.entries) {
        final Object? get = record.get(e.key);
        expect(
          get,
          e.value,
          reason: 'Expected "${e.key}" to be ${e.value}, got $get',
        );
      }
    });
  });

  test('RecordLoad', () {
    final Collection collection = newBaseCollection('test');
    collection.fields.add(TextField()..name = 'text');

    final Record record = newRecord(collection);
    record.load(<String, Object?>{'text': 123, 'custom': 456});

    final Map<String, Object?> expected = <String, Object?>{
      'text': '123',
      'custom': 456,
    };

    for (final MapEntry<String, Object?> e in expected.entries) {
      final Object? get = record.get(e.key);
      expect(
        get,
        e.value,
        reason: 'Expected "${e.key}" to be ${e.value}, got $get',
      );
    }
  });

  group('RecordGetBool', () {
    final List<({Object? value, bool expected})> scenarios =
        <({Object? value, bool expected})>[
          (value: null, expected: false),
          (value: '', expected: false),
          (value: 0, expected: false),
          (value: 1, expected: true),
          (value: <String>['true'], expected: false),
          (value: DateTime.now(), expected: false),
          (value: 'test', expected: false),
          (value: 'false', expected: false),
          (value: 'true', expected: true),
          (value: false, expected: false),
          (value: true, expected: true),
        ];

    final Record record = newRecord(newBaseCollection('test'));

    for (int i = 0; i < scenarios.length; i++) {
      final ({Object? value, bool expected}) s = scenarios[i];
      test('${i}_${s.value}', () {
        record.set('test', s.value);

        final bool result = record.getBool('test');
        expect(
          result,
          s.expected,
          reason: 'Expected ${s.expected}, got $result',
        );
      });
    }
  });

  group('RecordGetString', () {
    final List<({Object? value, String expected})> scenarios =
        <({Object? value, String expected})>[
          (value: null, expected: ''),
          (value: '', expected: ''),
          (value: 0, expected: '0'),
          (value: 1.4, expected: '1.4'),
          (value: <String>['true'], expected: ''),
          (value: <String, int>{'test': 1}, expected: ''),
          (value: Uint8List.fromList(utf8.encode('abc')), expected: 'abc'),
          (value: 'test', expected: 'test'),
          (value: false, expected: 'false'),
          (value: true, expected: 'true'),
        ];

    final Record record = newRecord(newBaseCollection('test'));

    for (int i = 0; i < scenarios.length; i++) {
      final ({Object? value, String expected}) s = scenarios[i];
      test('${i}_${s.value}', () {
        record.set('test', s.value);

        final String result = record.getString('test');
        expect(
          result,
          s.expected,
          reason: 'Expected "${s.expected}", got "$result"',
        );
      });
    }
  });

  group('RecordGetInt', () {
    final List<({Object? value, int expected})> scenarios =
        <({Object? value, int expected})>[
          (value: null, expected: 0),
          (value: '', expected: 0),
          (value: <String>['true'], expected: 0),
          (value: <String, int>{'test': 1}, expected: 0),
          (value: DateTime.now(), expected: 0),
          (value: 'test', expected: 0),
          (value: 123, expected: 123),
          (value: 2.4, expected: 2),
          (value: '123', expected: 123),
          (value: '123.5', expected: 123),
          (value: false, expected: 0),
          (value: true, expected: 1),
        ];

    final Record record = newRecord(newBaseCollection('test'));

    for (int i = 0; i < scenarios.length; i++) {
      final ({Object? value, int expected}) s = scenarios[i];
      test('${i}_${s.value}', () {
        record.set('test', s.value);

        final int result = record.getInt('test');
        expect(
          result,
          s.expected,
          reason: 'Expected ${s.expected}, got $result',
        );
      });
    }
  });

  // Dart has no separate GetInt64: the int is already 64 bit, so getInt is used.
  group('RecordGetInt64', () {
    final List<({Object? value, int expected})> scenarios =
        <({Object? value, int expected})>[
          (value: null, expected: 0),
          (value: '', expected: 0),
          (value: <String>['true'], expected: 0),
          (value: <String, int>{'test': 1}, expected: 0),
          (value: DateTime.now(), expected: 0),
          (value: 'test', expected: 0),
          (value: 123, expected: 123),
          (value: 2.4, expected: 2),
          (value: 9223372036854775807, expected: 9223372036854775807),
          (value: '123', expected: 123),
          (value: '123.5', expected: 123),
          (value: false, expected: 0),
          (value: true, expected: 1),
        ];

    final Record record = newRecord(newBaseCollection('test'));

    for (int i = 0; i < scenarios.length; i++) {
      final ({Object? value, int expected}) s = scenarios[i];
      test('${i}_${s.value}', () {
        record.set('test', s.value);

        final int result = record.getInt('test');
        expect(
          result,
          s.expected,
          reason: 'Expected ${s.expected}, got $result',
        );
      });
    }
  });

  group('RecordGetFloat', () {
    final List<({Object? value, double expected})> scenarios =
        <({Object? value, double expected})>[
          (value: null, expected: 0),
          (value: '', expected: 0),
          (value: <String>['true'], expected: 0),
          (value: <String, int>{'test': 1}, expected: 0),
          (value: DateTime.now(), expected: 0),
          (value: 'test', expected: 0),
          (value: 123, expected: 123),
          (value: 2.4, expected: 2.4),
          (value: '123', expected: 123),
          (value: '123.5', expected: 123.5),
          (value: false, expected: 0),
          (value: true, expected: 1),
        ];

    final Record record = newRecord(newBaseCollection('test'));

    for (int i = 0; i < scenarios.length; i++) {
      final ({Object? value, double expected}) s = scenarios[i];
      test('${i}_${s.value}', () {
        record.set('test', s.value);

        final double result = record.getFloat('test');
        expect(
          result,
          s.expected,
          reason: 'Expected ${s.expected}, got $result',
        );
      });
    }
  });

  group('RecordGetDateTime', () {
    final DateTime nowTime = DateTime.now().toUtc();
    final DateTime testTime = DateTime.utc(2022, 1, 1, 8, 0, 40);
    final DateTime zero = DateTimeValue.parse(null).time();

    final List<({Object? value, DateTime expected})> scenarios =
        <({Object? value, DateTime expected})>[
          (value: null, expected: zero),
          (value: '', expected: zero),
          (value: false, expected: zero),
          (value: true, expected: zero),
          (value: 'test', expected: zero),
          (value: <String>['true'], expected: zero),
          (value: <String, int>{'test': 1}, expected: zero),
          (value: 1641024040, expected: testTime),
          (value: '2022-01-01 08:00:40.000', expected: testTime),
          (value: nowTime, expected: nowTime),
        ];

    final Record record = newRecord(newBaseCollection('test'));

    for (int i = 0; i < scenarios.length; i++) {
      final ({Object? value, DateTime expected}) s = scenarios[i];
      test('${i}_${s.value}', () {
        record.set('test', s.value);

        final DateTimeValue result = record.getDateTime('test');
        expect(
          result.time().isAtSameMomentAs(s.expected),
          isTrue,
          reason: 'Expected ${s.expected}, got ${result.time()}',
        );
      });
    }
  });

  group('RecordGetStringSlice', () {
    final DateTime nowTime = DateTime.now();

    final List<({Object? value, List<String> expected})> scenarios =
        <({Object? value, List<String> expected})>[
          (value: null, expected: <String>[]),
          (value: '', expected: <String>[]),
          (value: false, expected: <String>['false']),
          (value: true, expected: <String>['true']),
          (value: nowTime, expected: <String>[]),
          (value: 123, expected: <String>['123']),
          (value: 'test', expected: <String>['test']),
          (value: <String, int>{'test': 1}, expected: <String>[]),
          (value: '["test1", "test2"]', expected: <String>['test1', 'test2']),
          (value: <int>[123, 123, 456], expected: <String>['123', '456']),
          (
            value: <String>['test', 'test', '123'],
            expected: <String>['test', '123'],
          ),
        ];

    final Record record = newRecord(newBaseCollection('test'));

    for (int i = 0; i < scenarios.length; i++) {
      final ({Object? value, List<String> expected}) s = scenarios[i];
      test('${i}_${s.value}', () {
        record.set('test', s.value);

        final List<String> result = record.getStringSlice('test');

        expect(
          result.length,
          s.expected.length,
          reason:
              'Expected ${s.expected.length} elements, got ${result.length}: $result',
        );

        for (final String v in result) {
          expect(
            s.expected,
            contains(v),
            reason: 'Cannot find $v in ${s.expected}',
          );
        }
      });
    }
  });

  group('RecordGetGeoPoint', () {
    final List<({Object? value, String expected})> scenarios =
        <({Object? value, String expected})>[
          (value: null, expected: '{"lon":0,"lat":0}'),
          (value: '', expected: '{"lon":0,"lat":0}'),
          (value: 0, expected: '{"lon":0,"lat":0}'),
          (value: false, expected: '{"lon":0,"lat":0}'),
          (value: '{}', expected: '{"lon":0,"lat":0}'),
          (value: '[]', expected: '{"lon":0,"lat":0}'),
          (value: <int>[1, 2], expected: '{"lon":0,"lat":0}'),
          (
            value: <String, Object?>{'lon': 1, 'lat': 2},
            expected: '{"lon":1,"lat":2}',
          ),
          (
            value: Uint8List.fromList(utf8.encode('{"lon":1,"lat":2}')),
            expected: '{"lon":1,"lat":2}',
          ),
          (value: '{"lon":1,"lat":2}', expected: '{"lon":1,"lat":2}'),
          (
            value: const GeoPoint(lon: 1, lat: 2),
            expected: '{"lon":1,"lat":2}',
          ),
        ];

    final Record record = newRecord(newBaseCollection('test'));

    for (int i = 0; i < scenarios.length; i++) {
      final ({Object? value, String expected}) s = scenarios[i];
      test('${i}_${s.value}', () {
        record.set('test', s.value);

        final String pointStr = record.getGeoPoint('test').toString();

        expect(
          pointStr,
          s.expected,
          reason: 'Expected "${s.expected}", got "$pointStr"',
        );
      });
    }
  });

  group('RecordGetUnsavedFiles', () {
    late TestApp app;
    late Record record;
    setUpAll(() async {
      app = await newTestApp();

      final fs.File f1 = fs.newFileFromBytes(utf8.encode('test'), 'f1')
        ..name = 'f1';
      final fs.File f2 = fs.newFileFromBytes(utf8.encode('test'), 'f2')
        ..name = 'f2';

      record = app.findRecordById('demo3', 'lcl9d87w22ml6jy');
      record.set('files+', <Object?>[f1, f2]);
    });
    tearDownAll(() => app.cleanup());

    final List<({String key, String expected})> scenarios =
        <({String key, String expected})>[
          (key: '', expected: '[]'),
          (key: 'title', expected: '[]'),
          (
            key: 'files',
            expected: '[{"name":"f1","originalName":"f1","size":4},{"name":"f2","originalName":"f2","size":4}]',
          ),
          (
            key: 'files:unsaved',
            expected: '[{"name":"f1","originalName":"f1","size":4},{"name":"f2","originalName":"f2","size":4}]',
          ),
        ];

    for (int i = 0; i < scenarios.length; i++) {
      final ({String key, String expected}) s = scenarios[i];
      test('${i}_"${s.key}"', () {
        final List<fs.File> v = record.getUnsavedFiles(s.key);

        final String str = deterministicJson(v);

        expect(str, s.expected, reason: 'Expected\n${s.expected}\ngot\n$str');
      });
    }
  });

  group('RecordFindFileFieldByFile', () {
    final Collection collection = newBaseCollection('test');
    collection.fields.add(TextField()..name = 'field1');
    collection.fields.add(
      FileField()
        ..name = 'field2'
        ..maxSelect = 1
        ..maxSize = 1,
    );
    collection.fields.add(
      FileField()
        ..name = 'field3'
        ..maxSelect = 2
        ..maxSize = 1,
    );

    final Record m = newRecord(collection);
    m.set('field1', 'test');
    m.set('field2', 'test.png');
    m.set('field3', <String>['test1.png', 'test2.png']);

    final List<({String filename, String expectField})> scenarios =
        <({String filename, String expectField})>[
          (filename: '', expectField: ''),
          (filename: 'test', expectField: ''),
          (filename: 'test2', expectField: ''),
          (filename: 'test.png', expectField: 'field2'),
          (filename: 'test2.png', expectField: 'field3'),
        ];

    for (int i = 0; i < scenarios.length; i++) {
      final ({String filename, String expectField}) s = scenarios[i];
      test('${i}_"${s.filename}"', () {
        final FileField? result = m.findFileFieldByFile(s.filename);

        final String fieldName = result?.name ?? '';

        expect(
          fieldName,
          s.expectField,
          reason: 'Expected field ${s.expectField}, got $result',
        );
      });
    }
  });

  group('RecordDBExport', () {
    late TestApp app;
    setUpAll(() async => app = await newTestApp());
    tearDownAll(() => app.cleanup());

    final TextField f1 = TextField()..name = 'field1';
    final FileField f2 = FileField()
      ..name = 'field2'
      ..maxSelect = 1
      ..maxSize = 1;
    final SelectField f3 = SelectField()
      ..name = 'field3'
      ..maxSelect = 2
      ..values = <String>['test1', 'test2', 'test3'];
    final RelationField f4 = RelationField()
      ..name = 'field4'
      ..maxSelect = 2;

    final Collection colBase = newBaseCollection('test_base');
    colBase.fields.addAll(<Field>[f1, f2, f3, f4]);

    final Collection colAuth = newAuthCollection('test_auth');
    colAuth.fields.addAll(<Field>[f1, f2, f3, f4]);

    final List<({Collection collection, String expected})> scenarios =
        <({Collection collection, String expected})>[
          (
            collection: colBase,
            expected: '{"field1":"test","field2":"test.png","field3":["test1","test2"],"field4":["test11","test12"],"id":"test_id"}',
          ),
          (
            collection: colAuth,
            expected: '{"email":"test_email","emailVisibility":1,"field1":"test","field2":"test.png","field3":["test1","test2"],"field4":["test11","test12"],"id":"test_id","password":"_TEST_","tokenKey":"test_tokenKey","verified":0}',
          ),
        ];

    final Map<String, Object?> data = <String, Object?>{
      'id': 'test_id',
      'field1': 'test',
      'field2': 'test.png',
      'field3': <String>['test1', 'test2'],
      'field4': <String>['test11', 'test12', 'test11'], // strip duplicate,
      'unknown': 'test_unknown',
      'password': 'test_passwordHash',
      'username': 'test_username',
      'emailVisibility': true,
      'email': 'test_email',
      'verified': 'invalid', // should be casted
      'tokenKey': 'test_tokenKey',
    };

    for (int i = 0; i < scenarios.length; i++) {
      final ({Collection collection, String expected}) s = scenarios[i];
      test('${i}_${s.collection.type}_${s.collection.name}', () {
        final Record record = newRecord(s.collection);

        record.load(data);

        final Map<String, Object?> result = record.dbExport(app);

        // Dart: the driver value of the bool fields is already the SQLite integer (emailVisibility 1, verified 0)
        // and of the multi value fields the JSON text for the db,
        // Go has a JSON array type that is marshaled as an array
        final String rawStr = deterministicJson(<String, Object?>{
          for (final MapEntry<String, Object?> e in result.entries)
            e.key: e.value is String && (e.value! as String).startsWith('[')
                ? jsonDecode(e.value! as String)
                : e.value,
        });

        // replace _TEST_ placeholder with .+ regex pattern
        final RegExp pattern = RegExp(
          '^${RegExp.escape(s.expected).replaceAll('_TEST_', '.+')}\$',
        );

        expect(
          pattern.hasMatch(rawStr),
          isTrue,
          reason: 'Expected\n${s.expected}\ngot\n$rawStr',
        );
      });
    }
  });

  group('RecordIgnoreUnchangedFields', () {
    late TestApp app;
    late Record newRec;
    late Record existing;
    setUpAll(() async {
      app = await newTestApp();

      final Collection col = app.findCollectionByNameOrId('demo3');

      newRec = newRecord(col);

      existing = app.findRecordById(col, 'mk5fmymtx4wsprk');
      existing.set('title', 'test_new');
      existing.set('files', existing.get('files')); // no change
    });
    tearDownAll(() => app.cleanup());

    final List<
      ({bool ignoreUnchangedFields, bool useExisting, List<String> expected})
    >
    scenarios =
        <
          ({
            bool ignoreUnchangedFields,
            bool useExisting,
            List<String> expected,
          })
        >[
          (
            ignoreUnchangedFields: false,
            useExisting: false,
            expected: <String>['id', 'created', 'updated', 'title', 'files'],
          ),
          (
            ignoreUnchangedFields: true,
            useExisting: false,
            expected: <String>['id', 'created', 'updated', 'title', 'files'],
          ),
          (
            ignoreUnchangedFields: false,
            useExisting: true,
            expected: <String>['id', 'created', 'updated', 'title', 'files'],
          ),
          (
            ignoreUnchangedFields: true,
            useExisting: true,
            expected: <String>['id', 'title'],
          ),
        ];

    for (int i = 0; i < scenarios.length; i++) {
      final ({
        bool ignoreUnchangedFields,
        bool useExisting,
        List<String> expected,
      })
      s = scenarios[i];
      final String action = s.useExisting ? 'update' : 'create';
      test('${i}_${action}_${s.ignoreUnchangedFields}', () {
        final Record record = s.useExisting ? existing : newRec;
        record.ignoreUnchangedFields(s.ignoreUnchangedFields);

        final Map<String, Object?> result = record.dbExport(app);

        expect(
          result.length,
          s.expected.length,
          reason:
              'Expected ${s.expected.length} keys, got ${result.length}:\n$result',
        );

        for (final String key in s.expected) {
          expect(
            result.containsKey(key),
            isTrue,
            reason: 'Missing expected key "$key" in\n$result',
          );
        }
      });
    }
  });

  group('RecordPublicExportAndMarshalJSON', () {
    final TextField f1 = TextField()..name = 'field1';
    final FileField f2 = FileField()
      ..name = 'field2'
      ..maxSelect = 1
      ..maxSize = 1;
    final SelectField f3 = SelectField()
      ..name = 'field3'
      ..maxSelect = 2
      ..values = <String>['test1', 'test2', 'test3'];
    final TextField f4 = TextField()
      ..name = 'field4'
      ..hidden = true;
    final TextField f5 = TextField()
      ..name = 'field5'
      ..hidden = true;
    final JSONField f6 = JSONField()..name = 'field6';

    final Collection colBase = newBaseCollection('test_base');
    colBase.id = '_pbc_base_123';
    colBase.fields.addAll(<Field>[f1, f2, f3, f4, f5, f6]);

    final Collection colAuth = newAuthCollection('test_auth');
    colAuth.id = '_pbc_auth_123';
    colAuth.fields.addAll(<Field>[f1, f2, f3, f4, f5, f6]);

    final List<
      ({
        String name,
        Collection collection,
        bool ignoreEmailVisibility,
        bool withCustomData,
        List<String> hideFields,
        List<String> unhideFields,
        String expectedJSON,
      })
    >
    scenarios =
        <
          ({
            String name,
            Collection collection,
            bool ignoreEmailVisibility,
            bool withCustomData,
            List<String> hideFields,
            List<String> unhideFields,
            String expectedJSON,
          })
        >[
          // base
          (
            name: '[base] no extra flags',
            collection: colBase,
            ignoreEmailVisibility: false,
            withCustomData: false,
            hideFields: <String>[],
            unhideFields: <String>[],
            expectedJSON: '{"collectionId":"_pbc_base_123","collectionName":"test_base","expand":{"test":123},"field1":"field_1\uFFFD","field2":"field_2.png","field3":["test1","test2"],"field6":{"a":1,"a":2},"id":"test_id"}',
          ),
          (
            name: '[base] with email visibility',
            collection: colBase,
            ignoreEmailVisibility: true, // should have no effect
            withCustomData: false,
            hideFields: <String>[],
            unhideFields: <String>[],
            expectedJSON: '{"collectionId":"_pbc_base_123","collectionName":"test_base","expand":{"test":123},"field1":"field_1\uFFFD","field2":"field_2.png","field3":["test1","test2"],"field6":{"a":1,"a":2},"id":"test_id"}',
          ),
          (
            name: '[base] with custom data',
            collection: colBase,
            ignoreEmailVisibility: true, // should have no effect
            withCustomData: true,
            hideFields: <String>[],
            unhideFields: <String>[],
            expectedJSON: '{"collectionId":"_pbc_base_123","collectionName":"test_base","email":"test_email","emailVisibility":"test_invalid","expand":{"test":123},"field1":"field_1\uFFFD","field2":"field_2.png","field3":["test1","test2"],"field6":{"a":1,"a":2},"id":"test_id","password":"test_passwordHash","tokenKey":"test_tokenKey","unknown":"test_unknown","verified":true}',
          ),
          (
            name: '[base] with explicit hide and unhide fields',
            collection: colBase,
            ignoreEmailVisibility: false,
            withCustomData: true,
            hideFields: <String>[
              'field3',
              'field1',
              'expand',
              'collectionId',
              'collectionName',
              'email',
              'tokenKey',
              'unknown',
            ],
            unhideFields: <String>['field4', '@pbInternalAbc'],
            expectedJSON: '{"emailVisibility":"test_invalid","field2":"field_2.png","field4":"field_4","field6":{"a":1,"a":2},"id":"test_id","password":"test_passwordHash","verified":true}',
          ),
          (
            name: '[base] trying to unhide custom fields without explicit WithCustomData',
            collection: colBase,
            ignoreEmailVisibility: false,
            withCustomData: true,
            hideFields: <String>[],
            unhideFields: <String>[
              'field5',
              '@pbInternalAbc',
              'email',
              'tokenKey',
              'unknown',
            ],
            expectedJSON: '{"collectionId":"_pbc_base_123","collectionName":"test_base","email":"test_email","emailVisibility":"test_invalid","expand":{"test":123},"field1":"field_1\uFFFD","field2":"field_2.png","field3":["test1","test2"],"field5":"field_5","field6":{"a":1,"a":2},"id":"test_id","password":"test_passwordHash","tokenKey":"test_tokenKey","unknown":"test_unknown","verified":true}',
          ),

          // auth
          (
            name: '[auth] no extra flags',
            collection: colAuth,
            ignoreEmailVisibility: false,
            withCustomData: false,
            hideFields: <String>[],
            unhideFields: <String>[],
            expectedJSON: '{"collectionId":"_pbc_auth_123","collectionName":"test_auth","emailVisibility":false,"expand":{"test":123},"field1":"field_1\uFFFD","field2":"field_2.png","field3":["test1","test2"],"field6":{"a":1,"a":2},"id":"test_id","verified":true}',
          ),
          (
            name: '[auth] with email visibility',
            collection: colAuth,
            ignoreEmailVisibility: true,
            withCustomData: false,
            hideFields: <String>[],
            unhideFields: <String>[],
            expectedJSON: '{"collectionId":"_pbc_auth_123","collectionName":"test_auth","email":"test_email","emailVisibility":false,"expand":{"test":123},"field1":"field_1\uFFFD","field2":"field_2.png","field3":["test1","test2"],"field6":{"a":1,"a":2},"id":"test_id","verified":true}',
          ),
          (
            name: '[auth] with custom data',
            collection: colAuth,
            ignoreEmailVisibility: false,
            withCustomData: true,
            hideFields: <String>[],
            unhideFields: <String>[],
            expectedJSON: '{"collectionId":"_pbc_auth_123","collectionName":"test_auth","emailVisibility":false,"expand":{"test":123},"field1":"field_1\uFFFD","field2":"field_2.png","field3":["test1","test2"],"field6":{"a":1,"a":2},"id":"test_id","unknown":"test_unknown","verified":true}',
          ),
          (
            name: '[auth] with explicit hide and unhide fields',
            collection: colAuth,
            ignoreEmailVisibility: true,
            withCustomData: true,
            hideFields: <String>[
              'field3',
              'field1',
              'expand',
              'collectionId',
              'collectionName',
              'email',
              'unknown',
            ],
            unhideFields: <String>['field4', '@pbInternalAbc'],
            expectedJSON: '{"emailVisibility":false,"field2":"field_2.png","field4":"field_4","field6":{"a":1,"a":2},"id":"test_id","verified":true}',
          ),
          (
            name: '[auth] trying to unhide custom fields without explicit WithCustomData',
            collection: colAuth,
            ignoreEmailVisibility: false,
            withCustomData: true,
            hideFields: <String>[],
            unhideFields: <String>[
              'field5',
              '@pbInternalAbc',
              'tokenKey',
              'unknown',
              'email',
            ], // emailVisibility:false has higher priority
            expectedJSON: '{"collectionId":"_pbc_auth_123","collectionName":"test_auth","emailVisibility":false,"expand":{"test":123},"field1":"field_1\uFFFD","field2":"field_2.png","field3":["test1","test2"],"field5":"field_5","field6":{"a":1,"a":2},"id":"test_id","unknown":"test_unknown","verified":true}',
          ),
        ];

    final Map<String, Object?> data = <String, Object?>{
      'id': 'test_id',
      'field1': 'field_1\uFFFD', // Go: invalid utf8 suffix to test mangling
      'field2': 'field_2.png',
      'field3': <String>['test1', 'test2'],
      'field4': 'field_4',
      'field5': 'field_5',
      'field6': JsonRaw(
        '{"a":1,"a":2}',
      ), // intentionally duplicated to check serialization
      'expand': <String, Object?>{'test': 123},
      'collectionId': 'm_id', // should be always ignored
      'collectionName': 'm_name', // should be always ignored
      'unknown': 'test_unknown',
      'password': 'test_passwordHash',
      'emailVisibility':
          'test_invalid', // for auth collections should be casted to bool
      'email': 'test_email',
      'verified': true,
      'tokenKey': 'test_tokenKey',
      '@pbInternalAbc': 'test_custom_inter', // always hidden
    };

    for (final _PublicExport s in scenarios) {
      test(s.name, () {
        final Record m = newRecord(s.collection);

        m.load(data);
        m.ignoreEmailVisibility(s.ignoreEmailVisibility);
        m.withCustomData(s.withCustomData);
        m.unhide(s.unhideFields);
        m.hide(s.hideFields);

        // Dart: the sorted export is encoded from the map, which keeps only the last of the duplicated JSON keys,
        // the marshaled record is written by writeJson and must keep both of them
        final String exportResultStr = deterministicJson(m.publicExport());

        final String marshalResultStr = utf8.decode(JSON.bytes(m));

        expect(
          exportResultStr,
          s.expectedJSON.replaceAll('{"a":1,"a":2}', '{"a":2}'),
          reason:
              'Expected the PublicExport to be the same as MarshalJSON, but got \n$exportResultStr \nvs \n$marshalResultStr',
        );

        expect(
          marshalResultStr,
          s.expectedJSON,
          reason: 'Expected json \n${s.expectedJSON} \ngot \n$marshalResultStr',
        );
      });
    }
  });

  test('RecordUnmarshalJSON', () {
    final Collection collection = newBaseCollection('test');
    collection.fields.add(TextField()..name = 'text');

    final Record record = newRecord(collection);

    final Map<String, Object?> data = <String, Object?>{
      'text': 123,
      'custom': 456.789,
    };
    final String rawData = jsonEncode(data);

    // Go: record.UnmarshalJSON(rawData)
    record.load(jsonDecode(rawData) as Map<String, Object?>);

    final Map<String, Object?> expected = <String, Object?>{
      'text': '123',
      'custom': 456.789,
    };

    for (final MapEntry<String, Object?> e in expected.entries) {
      final Object? get = record.get(e.key);
      expect(
        get,
        e.value,
        reason: 'Expected "${e.key}" to be ${e.value}, got $get',
      );
    }
  });

  test('RecordReplaceModifiers', () {
    final Collection collection = newBaseCollection('test');
    collection.fields.add(_MockField()..name = 'mock');
    collection.fields.add(NumberField()..name = 'number');

    final Map<String, Object?> originalData = <String, Object?>{
      'mock': 'a',
      'number': 2.1,
    };

    final Record record = newRecord(collection);
    originalData.forEach(record.set);

    final Map<String, Object?> result = record.replaceModifiers(
      <String, Object?>{'mock:test': 'b', 'number+': 3},
    );

    final Map<String, Object?> expected = <String, Object?>{
      'mock': 'modifier_set',
      'number': 5.1,
    };

    expect(
      result.length,
      expected.length,
      reason: 'Expected\n$expected\ngot\n$result',
    );

    for (final MapEntry<String, Object?> e in expected.entries) {
      expect(
        result[e.key],
        e.value,
        reason: 'Expected ${e.key} ${e.value}, got ${result[e.key]}',
      );
    }

    // ensure that the original data hasn't changed
    for (final MapEntry<String, Object?> e in originalData.entries) {
      final Object? rv = record.get(e.key);
      expect(
        rv,
        e.value,
        reason: 'Expected original ${e.key} ${e.value}, got $rv',
      );
    }
  });

  group('RecordValidate', () {
    late TestApp app;
    late Record record;
    setUpAll(() async {
      app = await newTestApp();

      // dummy collection to ensure that the specified field validators are triggered
      final Collection collection = newBaseCollection('validate_test');
      collection.fields.add(
        TextField()
          ..name = 'f1'
          ..min = 3,
      );
      collection.fields.add(
        NumberField()
          ..name = 'f2'
          ..required = true,
      );
      await app.save(collection);

      record = newRecord(collection);
      record.id = '!invalid';
    });
    tearDownAll(() => app.cleanup());

    test('no data set', () async {
      testValidationErrors(await errOf(() => app.validate(record)), <String>[
        'id',
        'f2',
      ]);
    });

    test('failing the text field min requirement', () async {
      record.set('f1', 'a');
      testValidationErrors(await errOf(() => app.validate(record)), <String>[
        'id',
        'f1',
        'f2',
      ]);
    });

    test('satisfying the fields validations', () async {
      record.id = 'b' * 15;
      record.set('f1', 'abc');
      record.set('f2', 1);
      testValidationErrors(await errOf(() => app.validate(record)), <String>[]);
    });
  });

  test('RecordModelEventSync', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final Collection col = app.findCollectionByNameOrId('demo3');

    final List<Record> testRecords = <Record>[];
    for (int i = 0; i < 4; i++) {
      final Record r = newRecord(col);
      r.set('title', 'sync_test_$i');
      await app.save(r);
      testRecords.add(r);
    }

    ModelEvent createModelEvent() => ModelEvent()
      ..app = app
      ..type = 'test_a'
      ..model = testRecords[0];

    ModelErrorEvent createModelErrorEvent() =>
        ModelErrorEvent.from(createModelEvent(), Exception('error_a'));

    void changeRecordEventBefore(RecordEvent e) {
      e.type = 'test_b';
      e.record = testRecords[1];
    }

    void modelEventFinalizerChange(ModelEvent e) {
      e.type = 'test_c';
      e.model = testRecords[2];
    }

    void changeRecordEventAfter(RecordEvent e) {
      e.type = 'test_d';
      e.record = testRecords[3];
    }

    void expectedBeforeModelEventHandlerChecks(ModelEvent e) {
      expect(
        e.type,
        'test_a',
        reason: 'Expected type "test_a", got "${e.type}"',
      );
      expect(
        e.model!.pk(),
        testRecords[0].id,
        reason:
            'Expected record with id "${testRecords[0].id}", got "${e.model!.pk()}" (0)',
      );
    }

    void expectedAfterModelEventHandlerChecks(ModelEvent e) {
      expect(
        e.type,
        'test_d',
        reason: 'Expected type "test_d", got "${e.type}"',
      );

      // note: currently the Model and Record values are not synced due to performance consideration
      expect(
        e.model!.pk(),
        testRecords[2].id,
        reason:
            'Expected record with id "${testRecords[2].id}", got "${e.model!.pk()}" (2)',
      );
    }

    void expectedBeforeRecordEventHandlerChecks(RecordEvent e) {
      expect(
        e.type,
        'test_a',
        reason: 'Expected type "test_a", got "${e.type}"',
      );
      expect(
        e.record!.id,
        testRecords[0].id,
        reason:
            'Expected record with id "${testRecords[0].id}", got "${e.record!.id}" (2)',
      );
    }

    void expectedAfterRecordEventHandlerChecks(RecordEvent e) {
      expect(
        e.type,
        'test_c',
        reason: 'Expected type "test_c", got "${e.type}"',
      );

      // note: currently the Model and Record values are not synced due to performance consideration
      expect(
        e.record!.id,
        testRecords[1].id,
        reason:
            'Expected record with id "${testRecords[1].id}", got "${e.record!.id}" (1)',
      );
    }

    FutureOr<void> modelEventFinalizer(ModelEvent e) {
      modelEventFinalizerChange(e);
    }

    FutureOr<void> modelErrorEventFinalizer(ModelErrorEvent e) {
      modelEventFinalizerChange(e);
      e.error = Exception('error_c');
    }

    final Handler<ModelEvent> modelEventHandler = Handler<ModelEvent>(
      priority: -999,
      func: (ModelEvent e) async {
        expectedBeforeModelEventHandlerChecks(e);

        await e.next();

        expectedAfterModelEventHandlerChecks(e);
      },
    );

    String errText(Object? e) => e.toString().replaceFirst('Exception: ', '');

    final Handler<ModelErrorEvent> modelErrorEventHandler =
        Handler<ModelErrorEvent>(
          priority: -999,
          func: (ModelErrorEvent e) async {
            expectedBeforeModelEventHandlerChecks(e);
            expect(
              errText(e.error),
              'error_a',
              reason: 'Expected error "error_a", got "${e.error}"',
            );

            await e.next();

            expectedAfterModelEventHandlerChecks(e);
            expect(
              errText(e.error),
              'error_d',
              reason: 'Expected error "error_d", got "${e.error}"',
            );
          },
        );

    final Handler<RecordEvent> recordEventHandler = Handler<RecordEvent>(
      priority: -999,
      func: (RecordEvent e) async {
        expectedBeforeRecordEventHandlerChecks(e);

        changeRecordEventBefore(e);

        await e.next();

        expectedAfterRecordEventHandlerChecks(e);

        changeRecordEventAfter(e);
      },
    );

    final Handler<RecordErrorEvent> recordErrorEventHandler =
        Handler<RecordErrorEvent>(
          priority: -999,
          func: (RecordErrorEvent e) async {
            expectedBeforeRecordEventHandlerChecks(e);
            expect(
              errText(e.error),
              'error_a',
              reason: 'Expected error "error_a", got "${e.error}"',
            );

            changeRecordEventBefore(e);
            e.error = Exception('error_b');

            await e.next();

            expectedAfterRecordEventHandlerChecks(e);
            expect(
              errText(e.error),
              'error_c',
              reason: 'Expected error "error_c", got "${e.error}"',
            );

            changeRecordEventAfter(e);
            e.error = Exception('error_d');
          },
        );

    // OnModelValidate
    app.onRecordValidate().bind(recordEventHandler);
    app.onModelValidate().bind(modelEventHandler);
    await app.onModelValidate().trigger(
      createModelEvent(),
      modelEventFinalizer,
    );

    // OnModelCreate
    app.onRecordCreate().bind(recordEventHandler);
    app.onModelCreate().bind(modelEventHandler);
    await app.onModelCreate().trigger(createModelEvent(), modelEventFinalizer);

    // OnModelCreateExecute
    app.onRecordCreateExecute().bind(recordEventHandler);
    app.onModelCreateExecute().bind(modelEventHandler);
    await app.onModelCreateExecute().trigger(
      createModelEvent(),
      modelEventFinalizer,
    );

    // OnModelAfterCreateSuccess
    app.onRecordAfterCreateSuccess().bind(recordEventHandler);
    app.onModelAfterCreateSuccess().bind(modelEventHandler);
    await app.onModelAfterCreateSuccess().trigger(
      createModelEvent(),
      modelEventFinalizer,
    );

    // OnModelAfterCreateError
    app.onRecordAfterCreateError().bind(recordErrorEventHandler);
    app.onModelAfterCreateError().bind(modelErrorEventHandler);
    await app.onModelAfterCreateError().trigger(
      createModelErrorEvent(),
      modelErrorEventFinalizer,
    );

    // OnModelUpdate
    app.onRecordUpdate().bind(recordEventHandler);
    app.onModelUpdate().bind(modelEventHandler);
    await app.onModelUpdate().trigger(createModelEvent(), modelEventFinalizer);

    // OnModelUpdateExecute
    app.onRecordUpdateExecute().bind(recordEventHandler);
    app.onModelUpdateExecute().bind(modelEventHandler);
    await app.onModelUpdateExecute().trigger(
      createModelEvent(),
      modelEventFinalizer,
    );

    // OnModelAfterUpdateSuccess
    app.onRecordAfterUpdateSuccess().bind(recordEventHandler);
    app.onModelAfterUpdateSuccess().bind(modelEventHandler);
    await app.onModelAfterUpdateSuccess().trigger(
      createModelEvent(),
      modelEventFinalizer,
    );

    // OnModelAfterUpdateError
    app.onRecordAfterUpdateError().bind(recordErrorEventHandler);
    app.onModelAfterUpdateError().bind(modelErrorEventHandler);
    await app.onModelAfterUpdateError().trigger(
      createModelErrorEvent(),
      modelErrorEventFinalizer,
    );

    // OnModelDelete
    app.onRecordDelete().bind(recordEventHandler);
    app.onModelDelete().bind(modelEventHandler);
    await app.onModelDelete().trigger(createModelEvent(), modelEventFinalizer);

    // OnModelDeleteExecute
    app.onRecordDeleteExecute().bind(recordEventHandler);
    app.onModelDeleteExecute().bind(modelEventHandler);
    await app.onModelDeleteExecute().trigger(
      createModelEvent(),
      modelEventFinalizer,
    );

    // OnModelAfterDeleteSuccess
    app.onRecordAfterDeleteSuccess().bind(recordEventHandler);
    app.onModelAfterDeleteSuccess().bind(modelEventHandler);
    await app.onModelAfterDeleteSuccess().trigger(
      createModelEvent(),
      modelEventFinalizer,
    );

    // OnModelAfterDeleteError
    app.onRecordAfterDeleteError().bind(recordErrorEventHandler);
    app.onModelAfterDeleteError().bind(modelErrorEventHandler);
    await app.onModelAfterDeleteError().trigger(
      createModelErrorEvent(),
      modelErrorEventFinalizer,
    );
  });

  group('RecordSave', () {
    final List<
      ({
        String name,
        FutureOr<Record> Function(TestApp app) record,
        bool expectError,
      })
    >
    scenarios =
        <
          ({
            String name,
            FutureOr<Record> Function(TestApp app) record,
            bool expectError,
          })
        >[
          // trigger validators
          (
            name: 'create - trigger validators',
            record: (TestApp app) =>
                newRecord(app.findCollectionByNameOrId('demo2')),
            expectError: true,
          ),
          (
            name: 'update - trigger validators',
            record: (TestApp app) {
              final Record record = app.findFirstRecordByData(
                'demo2',
                'title',
                'test1',
              );
              record.set('title', '');
              return record;
            },
            expectError: true,
          ),

          // create
          (
            name: 'create base record',
            record: (TestApp app) {
              final Record record = newRecord(
                app.findCollectionByNameOrId('demo2'),
              );
              record.set('title', 'new_test');
              return record;
            },
            expectError: false,
          ),
          (
            name: 'create auth record',
            record: (TestApp app) {
              final Record record = newRecord(
                app.findCollectionByNameOrId('nologin'),
              );
              record.set('email', 'test_new@example.com');
              record.set('password', '1234567890');
              return record;
            },
            expectError: false,
          ),
          (
            name: 'create view record',
            record: (TestApp app) {
              final Record record = newRecord(
                app.findCollectionByNameOrId('view2'),
              );
              record.set('state', true);
              return record;
            },
            expectError: true, // view records are read-only
          ),

          // update
          (
            name: 'update base record',
            record: (TestApp app) {
              final Record record = app.findFirstRecordByData(
                'demo2',
                'title',
                'test1',
              );
              record.set('title', 'test_new');
              return record;
            },
            expectError: false,
          ),
          (
            name: 'update auth record',
            record: (TestApp app) {
              final Record record = app.findAuthRecordByEmail(
                'nologin',
                'test@example.com',
              );
              record.set('name', 'test_new');
              record.set('email', 'test_new@example.com');
              return record;
            },
            expectError: false,
          ),
          (
            name: 'update view record',
            record: (TestApp app) {
              final Record record = app.findFirstRecordByData(
                'view2',
                'state',
                true,
              );
              record.set('state', false);
              return record;
            },
            expectError: true, // view records are read-only
          ),
        ];

    for (final ({
          String name,
          FutureOr<Record> Function(TestApp app) record,
          bool expectError,
        })
        s
        in scenarios) {
      test(s.name, () async {
        final TestApp app = await newTestApp();
        addTearDown(app.cleanup);

        final Record record = await s.record(app);

        final Object? saveErr = await errOf(() => app.save(record));

        final bool hasErr = saveErr != null;
        expect(
          hasErr,
          s.expectError,
          reason: 'Expected hasErr ${s.expectError}, got $hasErr ($saveErr)',
        );

        if (hasErr) return;

        // the record should always have an id after successful Save
        expect(record.id, isNot(''), reason: 'Expected record id to be set');

        expect(
          record.isNew(),
          isFalse,
          reason: 'Expected the record to be marked as not new',
        );

        // refetch and compare the serialization
        final Record refreshed = app.findRecordById(
          record.collection(),
          record.id,
        );

        final String rawRefreshed = _marshal(refreshed);

        final String raw = _marshal(record);

        expect(
          raw,
          rawRefreshed,
          reason:
              'Expected the refreshed record to be the same as the saved one, got\n$raw\nVS\n$rawRefreshed',
        );
      });
    }
  });

  test('RecordSaveIdFromOtherCollection', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final Collection baseCollection = app.findCollectionByNameOrId('demo2');
    final Collection authCollection = app.findCollectionByNameOrId('nologin');

    // base collection test
    final Record r1 = newRecord(baseCollection);
    r1.set('title', 'test_new');
    r1.set('id', 'mk5fmymtx4wsprk'); // existing id of demo3 record
    expect(
      await errOf(() => app.save(r1)),
      isNull,
      reason: 'Expected nil, got error',
    );

    // auth collection test
    final Record r2 = newRecord(authCollection);
    r2.setEmail('test_new@example.com');
    r2.setPassword('1234567890');
    r2.set('id', 'gk390qegs4y47wn'); // existing id of "clients" record
    expect(
      await errOf(() => app.save(r2)),
      isNotNull,
      reason: 'Expected error, got nil',
    );

    // try again with unique id
    r2.set('id', 'a' * 15);
    expect(
      await errOf(() => app.save(r2)),
      isNull,
      reason: 'Expected nil, got error',
    );
  });

  test('RecordSaveIdUpdateNoValidation', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final Record rec = app.findRecordById('demo3', '7nwo8tuiatetxdm');

    rec.id = 'a' * 15;

    expect(
      await errOf(() => app.saveNoValidate(rec)),
      isNotNull,
      reason: 'Expected save to fail, got nil',
    );

    // no changes
    rec.load(rec.original().fieldsData());
    final Object? err = await errOf(() => app.saveNoValidate(rec));
    expect(err, isNull, reason: 'Expected save to succeed, got error $err');
  });

  group('RecordSaveWithAutoTokenKeyRefresh', () {
    late TestApp app;
    setUpAll(() async => app = await newTestApp());
    tearDownAll(() => app.cleanup());

    final List<
      ({String name, Map<String, Object?> payload, bool expectedChange})
    >
    scenarios =
        <({String name, Map<String, Object?> payload, bool expectedChange})>[
          (
            name: 'no email or password change',
            payload: <String, Object?>{'name': 'example'},
            expectedChange: false,
          ),
          (
            name: 'password change',
            payload: <String, Object?>{'password': '1234567890'},
            expectedChange: true,
          ),
          (
            name: 'email change',
            payload: <String, Object?>{'email': 'test_update@example.com'},
            expectedChange: true,
          ),
        ];

    for (final ({
          String name,
          Map<String, Object?> payload,
          bool expectedChange,
        })
        s
        in scenarios) {
      test(s.name, () async {
        final Record record = app.findFirstRecordByFilter('nologin', '1=1');

        final String originalTokenKey = record.tokenKey();

        record.load(s.payload);

        await app.save(record);

        final String newTokenKey = record.tokenKey();

        final bool hasChange = originalTokenKey != newTokenKey;

        expect(
          hasChange,
          s.expectedChange,
          reason: 'Expected hasChange ${s.expectedChange}, got $hasChange',
        );
      });
    }
  });

  test('RecordDelete', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final Collection demoCollection = app.findCollectionByNameOrId('demo2');

    // delete unsaved record
    // ---
    final Record newRec = newRecord(demoCollection);
    expect(
      await errOf(() => app.delete(newRec)),
      isNotNull,
      reason: "(newRec) Didn't expect to succeed deleting unsaved record",
    );

    // delete view record
    // ---
    Record? viewRec = app.findRecordById('view2', '84nmscqy84lsi1t');
    expect(
      await errOf(() => app.delete(viewRec!)),
      isNotNull,
      reason: "(viewRec) Didn't expect to succeed deleting view record",
    );
    // check if it still exists
    viewRec = app.findRecordById(viewRec.collection().id, viewRec.id);
    expect(
      viewRec,
      isNotNull,
      reason: '(viewRec) Expected view record to still exists',
    );

    // delete existing record + external auths
    // ---
    final Record rec1 = app.findRecordById('users', '4q1xlclmfloku33');
    final Object? rec1Err = await errOf(() => app.delete(rec1));
    expect(rec1Err, isNull, reason: '(rec1) Expected nil, got error $rec1Err');
    // check if it was really deleted
    expect(
      await errOf(() => app.findRecordById(rec1.collection().id, rec1.id)),
      isNotNull,
      reason: '(rec1) Expected record to be deleted',
    );
    // check if the external auths were deleted
    final List<ExternalAuth> auths = app.findAllExternalAuthsByRecord(rec1);
    expect(
      auths,
      isEmpty,
      reason: '(rec1) Expected external auths to be deleted, got $auths',
    );

    // delete existing record while being part of a non-cascade required relation
    // ---
    final Record rec2 = app.findRecordById('demo3', '7nwo8tuiatetxdm');
    expect(
      await errOf(() => app.delete(rec2)),
      isNotNull,
      reason: '(rec2) Expected error, got nil',
    );

    // delete existing record + cascade
    // ---
    // Go records the queries with QueryLogFunc/ExecLogFunc, Dart has no such hook:
    // the dev mode prints every executed statement, so the stdout is captured instead
    final TestApp devApp = await IOOverrides.runZoned(
      () => newTestAppWithConfig(const BaseAppConfig(dataDir: '', isDev: true)),
      stdout: _CapturedStdout.new,
    );
    addTearDown(devApp.cleanup);

    final _CapturedStdout out = _CapturedStdout();
    Record? rec3 = devApp.findRecordById('users', 'oap640cot4yru2s');
    // delete
    final Object? rec3Err = await IOOverrides.runZoned(
      () => errOf(() => devApp.delete(rec3!)),
      stdout: () => out,
    );
    expect(rec3Err, isNull, reason: '(rec3) Expected nil, got error $rec3Err');
    // check if it was really deleted
    expect(
      await errOf(() => devApp.findRecordById(rec3!.collection().id, rec3.id)),
      isNotNull,
      reason: '(rec3) Expected record to be deleted',
    );
    rec3 = null;
    // check if the operation cascaded
    expect(
      await errOf(() => devApp.findRecordById('demo1', '84nmscqy84lsi1t')),
      isNotNull,
      reason: '(rec3) Expected the delete to cascade',
    );
    // ensure that the json rel fields were prefixed
    final List<String> calledQueries = _calledQueries(out.buffer.toString());
    final String joinedQueries = calledQueries.join(' ');

    // Dart: the dev mode prints the final statement with the quoted identifiers,
    // while Go's QueryLogFunc gets the statement with the [[...]] and {{...}} placeholders
    String quoted(String sql) => sql
        .replaceAllMapped(
          RegExp(r'\[\[(\w+)\.(\w+)\]\]'),
          (Match m) => '`${m[1]}`.`${m[2]}`',
        )
        .replaceAllMapped(RegExp(r'\{\{(\w+)\}\}'), (Match m) => '`${m[1]}`');
    const String expectedRelManyPart =
        "SELECT `demo1`.`id` FROM `demo1` WHERE EXISTS (SELECT 1 FROM json_each(CASE WHEN iif(json_valid([[demo1.rel_many]]), json_type([[demo1.rel_many]])='array', FALSE) THEN [[demo1.rel_many]] ELSE json_array([[demo1.rel_many]]) END) {{__je__}} WHERE [[__je__.value]]='";
    expect(
      joinedQueries,
      contains(quoted(expectedRelManyPart)),
      reason:
          '(rec3) Expected the cascade delete to call the query \n$expectedRelManyPart, got \n$calledQueries',
    );
    const String expectedRelOnePart =
        "SELECT `demo1`.`id` FROM `demo1` WHERE (`demo1`.`rel_one`='";
    expect(
      joinedQueries,
      contains(expectedRelOnePart),
      reason:
          '(rec3) Expected the cascade delete to call the query \n$expectedRelOnePart, got \n$calledQueries',
    );
  });

  test('RecordDeleteWithMultipleRelationCascade', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    // create a mock collection with self referencing multiple relation field
    // ---
    final Collection collection = newBaseCollection('test');
    await app.save(collection);

    // for simpler mocks
    (collection.fields.getByName('id')! as TextField).min = 1;

    collection.fields.add(
      RelationField()
        ..name = 'rels'
        ..collectionId = collection.id
        ..maxSelect = 99
        ..cascadeDelete = true,
    );

    await app.save(collection);

    // create mock records
    // ---
    final Map<String, List<String>?> relsData = <String, List<String>?>{
      'a': null,
      'b': <String>['a'],
      'c': <String>['a', 'b'],
      'd': <String>[],
      'e': <String>['c', 'd'],
    };
    for (final MapEntry<String, List<String>?> e in relsData.entries) {
      final Record record = newRecord(collection);
      record.set('id', e.key);
      record.set('rels', e.value);
      await app.saveNoValidate(record); // map is not ordered
    }

    // trigger cascade delete for the top record
    // ---
    final Record aRecord = app.findRecordById(collection, 'a');

    await app.delete(aRecord);

    // verify cascade delete
    // ---
    final Map<String, List<String>> expectedRels = <String, List<String>>{
      'd': <String>[],
      'e': <String>['d'],
    };

    final List<Record> allRecords = app.findAllRecords(collection);

    expect(
      allRecords.length,
      expectedRels.length,
      reason:
          'Expected ${expectedRels.length} remaining records, got ${allRecords.length}',
    );

    for (final Record r in allRecords) {
      final List<String>? expected = expectedRels[r.id];
      expect(
        expected,
        isNotNull,
        reason: 'Record "${r.id}" wasn\'t found in $expectedRels',
      );

      final List<String> rels = r.getStringSlice('rels');
      expect(
        rels,
        expected,
        reason: 'Record "${r.id}" expected rels\n$expected\ngot\n$rels',
      );
    }
  });

  test('RecordDeleteBatchProcessing', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    await _createMockBatchProcessingData(app);

    // find and delete the first c1 record to trigger cascade
    final Record mainRecord = app.findRecordById('c1', 'a');
    await app.delete(mainRecord);

    // check if the main record was deleted
    expect(
      await errOf(
        () => app.findRecordById(mainRecord.collection().id, mainRecord.id),
      ),
      isNotNull,
      reason: "The main record wasn't deleted",
    );

    // check if the c1 b rel field were updated
    final Record c1RecordB = app.findRecordById('c1', 'b');
    expect(
      c1RecordB.getString('rel'),
      '',
      reason:
          'Expected c1RecordB.rel to be nil, got ${c1RecordB.getString('rel')}',
    );

    // check if the c2 rel fields were updated
    final List<Record> c2Records = app.findAllRecords('c2');
    expect(c2Records, isNotEmpty, reason: 'Failed to fetch c2 records');
    for (final Record r in c2Records) {
      final List<String> ids = r.getStringSlice('rel');
      expect(ids, <String>['b'], reason: "Expected only 'b' rel id, got $ids");
    }

    // check if all c3 relations were deleted
    final List<Record> c3Records = app.findAllRecords('c3');
    expect(
      c3Records.length,
      0,
      reason: 'Expected c3 records to be deleted, found ${c3Records.length}',
    );
  });
}

Future<void> _createMockBatchProcessingData(App app) async {
  // create mock collection without relation
  final Collection c1 = newBaseCollection('c1');
  c1.id = 'c1';
  c1.fields.add(TextField()..name = 'text');
  c1.fields.add(
    RelationField()
      ..name = 'rel'
      ..maxSelect = 1
      ..collectionId = 'c1'
      ..cascadeDelete = false, // should unset all rel fields
  );
  await app.saveNoValidate(c1);

  // create mock collection with a multi-rel field
  final Collection c2 = newBaseCollection('c2');
  c2.id = 'c2';
  c2.fields.add(TextField()..name = 'text');
  c2.fields.add(
    RelationField()
      ..name = 'rel'
      ..maxSelect = 10
      ..collectionId = 'c1'
      ..cascadeDelete = false, // should unset all rel fields
  );
  await app.saveNoValidate(c2);

  // create mock collection with a single-rel field
  final Collection c3 = newBaseCollection('c3');
  c3.id = 'c3';
  c3.fields.add(
    RelationField()
      ..name = 'rel'
      ..maxSelect = 1
      ..collectionId = 'c1'
      ..cascadeDelete = true, // should delete all c3 records
  );
  await app.saveNoValidate(c3);

  // insert mock records
  final Record c1RecordA = newRecord(c1);
  c1RecordA.id = 'a';
  c1RecordA.set('rel', c1RecordA.id); // self reference
  await app.saveNoValidate(c1RecordA);
  final Record c1RecordB = newRecord(c1);
  c1RecordB.id = 'b';
  c1RecordB.set(
    'rel',
    c1RecordA.id,
  ); // rel to another record from the same collection
  await app.saveNoValidate(c1RecordB);
  for (int i = 0; i < 4500; i++) {
    final Record c2Record = newRecord(c2);
    c2Record.set('rel', <String>[c1RecordA.id, c1RecordB.id]);
    await app.saveNoValidate(c2Record);

    final Record c3Record = newRecord(c3);
    c3Record.set('rel', c1RecordA.id);
    await app.saveNoValidate(c3Record);
  }

  // set the same id as the relation for at least 1 record
  // to check whether the correct condition will be added
  final Record c3Record = newRecord(c3);
  c3Record.set('rel', c1RecordA.id);
  c3Record.id = c1RecordA.id;
  await app.saveNoValidate(c3Record);
}

/// A stdout that only records what is written.
class _CapturedStdout implements Stdout {
  final StringBuffer buffer = StringBuffer();

  @override
  void write(Object? object) => buffer.write(object);

  @override
  void writeln([Object? object = '']) => buffer.writeln(object);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// The executed statements as printed by the dev mode (without the color codes and the time prefix).
List<String> _calledQueries(String out) => <String>[
  for (final String line in const LineSplitter().convert(out))
    line
        .replaceAll(RegExp(r'\x1b\[\d+m'), '')
        .replaceFirst(RegExp(r'^\[[\d.]+ms\] '), ''),
];
