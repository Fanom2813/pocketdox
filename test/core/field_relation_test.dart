// Ported from: core/field_relation_test.go

import 'package:pocketdox/src/core/field_relation.dart';
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/field.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/tools/types/types.dart';
import 'package:test/test.dart';

import '../support/request.dart';
import '../support/test_app.dart';
import '../support/validation_errors.dart';
import '../support/sprintf.dart';
import '../support/step.dart';
import 'field_test.dart';

typedef _RelationFieldColumnType0 = ({
  String name,
  RelationField field,
  String expected,
});
typedef _RelationFieldIsMultiple0 = ({
  String name,
  RelationField field,
  bool expected,
});
typedef _RelationFieldPrepareValue0 = ({
  Object? raw,
  RelationField field,
  String expected,
});
typedef _RelationFieldDriverValue0 = ({
  Object? raw,
  RelationField field,
  String expected,
});
typedef _RelationFieldValidateValue0 = ({
  String name,
  RelationField field,
  Record Function() record,
  bool expectError,
});
typedef _RelationFieldValidateSettings0 = ({
  String name,
  RelationField Function(Collection) field,
  List<String> expectErrors,
});
typedef _RelationFieldFindSetter0 = ({
  String name,
  String key,
  Object? value,
  RelationField field,
  bool hasSetter,
  String expected,
});

void main() {
  group('RelationFieldBaseMethods', () {
    testFieldBaseMethods(fieldTypeRelation);
  });

  group('RelationFieldColumnType', () {
    final List<_RelationFieldColumnType0> scenarios =
        <_RelationFieldColumnType0>[
          (
            name: 'single (zero)',
            field: (RelationField()),
            expected: 'TEXT DEFAULT \'\' NOT NULL',
          ),
          (
            name: 'single',
            field: (RelationField()..maxSelect = 1),
            expected: 'TEXT DEFAULT \'\' NOT NULL',
          ),
          (
            name: 'multiple',
            field: (RelationField()..maxSelect = 2),
            expected: 'JSON DEFAULT \'[]\' NOT NULL',
          ),
        ];

    for (final _RelationFieldColumnType0 s in scenarios) {
      test(s.name, () async {
        final TestApp app = await newTestApp();
        addTearDown(app.cleanup);
        {
          final Object v = s.field.columnType(app);
          if (v != s.expected) {
            fail('Expected\n${s.expected}\ngot\n$v');
          }
        }
      });
    }
  });

  group('RelationFieldIsMultiple', () {
    final List<_RelationFieldIsMultiple0> scenarios =
        <_RelationFieldIsMultiple0>[
          (name: 'zero', field: (RelationField()), expected: false),
          (
            name: 'single',
            field: (RelationField()..maxSelect = 1),
            expected: false,
          ),
          (
            name: 'multiple',
            field: (RelationField()..maxSelect = 2),
            expected: true,
          ),
        ];

    for (final _RelationFieldIsMultiple0 s in scenarios) {
      test(s.name, () async {
        {
          final Object v = s.field.isMultiple();
          if (v != s.expected) {
            fail('Expected ${s.expected}, got $v');
          }
        }
      });
    }
  });

  group('RelationFieldPrepareValue', () {
    final Record record = newRecord(newBaseCollection('test'));

    final List<_RelationFieldPrepareValue0>
    scenarios = <_RelationFieldPrepareValue0>[
      (raw: null, field: (RelationField()..maxSelect = 1), expected: '""'),
      (raw: '', field: (RelationField()..maxSelect = 1), expected: '""'),
      (raw: 123, field: (RelationField()..maxSelect = 1), expected: '"123"'),
      (raw: 'a', field: (RelationField()..maxSelect = 1), expected: '"a"'),
      (raw: '["a"]', field: (RelationField()..maxSelect = 1), expected: '"a"'),
      (
        raw: <String>[],
        field: (RelationField()..maxSelect = 1),
        expected: '""',
      ),
      (
        raw: <String>['a', 'b'],
        field: (RelationField()..maxSelect = 1),
        expected: '"b"',
      ),
      (raw: null, field: (RelationField()..maxSelect = 2), expected: '[]'),
      (raw: '', field: (RelationField()..maxSelect = 2), expected: '[]'),
      (raw: 123, field: (RelationField()..maxSelect = 2), expected: '["123"]'),
      (raw: 'a', field: (RelationField()..maxSelect = 2), expected: '["a"]'),
      (
        raw: '["a"]',
        field: (RelationField()..maxSelect = 2),
        expected: '["a"]',
      ),
      (
        raw: <String>[],
        field: (RelationField()..maxSelect = 2),
        expected: '[]',
      ),
      (
        raw: <String>['a', 'b', 'c'],
        field: (RelationField()..maxSelect = 2),
        expected: '["a","b","c"]',
      ),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final _RelationFieldPrepareValue0 s = scenarios[i];
      test(sprintf_('%d_%#v_%v', i, s.raw, s.field.isMultiple()), () async {
        final Object? v = s.field.prepareValue(record, s.raw);

        final String vRaw = encodeJson(v);

        if (vRaw != s.expected) {
          fail('Expected ${s.expected}, got $vRaw');
        }
      });
    }
  });

  group('RelationFieldDriverValue', () {
    final List<_RelationFieldDriverValue0>
    scenarios = <_RelationFieldDriverValue0>[
      (raw: null, field: (RelationField()..maxSelect = 1), expected: '""'),
      (raw: '', field: (RelationField()..maxSelect = 1), expected: '""'),
      (raw: 123, field: (RelationField()..maxSelect = 1), expected: '"123"'),
      (raw: 'a', field: (RelationField()..maxSelect = 1), expected: '"a"'),
      (raw: '["a"]', field: (RelationField()..maxSelect = 1), expected: '"a"'),
      (
        raw: <String>[],
        field: (RelationField()..maxSelect = 1),
        expected: '""',
      ),
      (
        raw: <String>['a', 'b'],
        field: (RelationField()..maxSelect = 1),
        expected: '"b"',
      ),
      (raw: null, field: (RelationField()..maxSelect = 2), expected: '[]'),
      (raw: '', field: (RelationField()..maxSelect = 2), expected: '[]'),
      (raw: 123, field: (RelationField()..maxSelect = 2), expected: '["123"]'),
      (raw: 'a', field: (RelationField()..maxSelect = 2), expected: '["a"]'),
      (
        raw: '["a"]',
        field: (RelationField()..maxSelect = 2),
        expected: '["a"]',
      ),
      (
        raw: <String>[],
        field: (RelationField()..maxSelect = 2),
        expected: '[]',
      ),
      (
        raw: <String>['a', 'b', 'c'],
        field: (RelationField()..maxSelect = 2),
        expected: '["a","b","c"]',
      ),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final _RelationFieldDriverValue0 s = scenarios[i];
      test(sprintf_('%d_%#v_%v', i, s.raw, s.field.isMultiple()), () async {
        final Record record = newRecord(newBaseCollection('test'));
        record.setRaw(s.field.name, s.raw);

        final Object? v = s.field.driverValue(record);

        if (s.field.isMultiple()) {
          // Go returns types.JSONArray[string] (marshaled by the db driver); the Dart driverValue is already the JSON text
          final bool ok = v is String;
          if (!ok) {
            fail('Expected types.JSONArray value, got $v');
          }
        } else {
          final bool ok = v is String;
          if (!ok) {
            fail('Expected string value, got $v');
          }
        }

        final String vRaw = s.field.isMultiple() ? v : encodeJson(v);

        if (vRaw != s.expected) {
          fail('Expected ${s.expected}, got $vRaw');
        }
      });
    }
  });

  test('RelationFieldValidateValue', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final Collection demo1 = app.findCollectionByNameOrId('demo1');

    final List<_RelationFieldValidateValue0>
    scenarios = <_RelationFieldValidateValue0>[
      (
        name: '[single] zero field value (not required)',
        field: (RelationField()
          ..name = 'test'
          ..maxSelect = 1
          ..collectionId = demo1.id),
        record: () {
          final Record record = newRecord(newBaseCollection('test_collection'));
          record.setRaw('test', '');
          return record;
        },
        expectError: false,
      ),
      (
        name: '[single] zero field value (required)',
        field: (RelationField()
          ..name = 'test'
          ..maxSelect = 1
          ..collectionId = demo1.id
          ..required = true),
        record: () {
          final Record record = newRecord(newBaseCollection('test_collection'));
          record.setRaw('test', '');
          return record;
        },
        expectError: true,
      ),
      (
        name: '[single] id from other collection',
        field: (RelationField()
          ..name = 'test'
          ..maxSelect = 1
          ..collectionId = demo1.id),
        record: () {
          final Record record = newRecord(newBaseCollection('test_collection'));
          record.setRaw('test', 'achvryl401bhse3');
          return record;
        },
        expectError: true,
      ),
      (
        name: '[single] valid id',
        field: (RelationField()
          ..name = 'test'
          ..maxSelect = 1
          ..collectionId = demo1.id),
        record: () {
          final Record record = newRecord(newBaseCollection('test_collection'));
          record.setRaw('test', '84nmscqy84lsi1t');
          return record;
        },
        expectError: false,
      ),
      (
        name: '[single] > MaxSelect',
        field: (RelationField()
          ..name = 'test'
          ..maxSelect = 1
          ..collectionId = demo1.id),
        record: () {
          final Record record = newRecord(newBaseCollection('test_collection'));
          record.setRaw('test', <String>['84nmscqy84lsi1t', 'al1h9ijdeojtsjy']);
          return record;
        },
        expectError: true,
      ),
      (
        name: '[multiple] zero field value (not required)',
        field: (RelationField()
          ..name = 'test'
          ..maxSelect = 2
          ..collectionId = demo1.id),
        record: () {
          final Record record = newRecord(newBaseCollection('test_collection'));
          record.setRaw('test', <String>[]);
          return record;
        },
        expectError: false,
      ),
      (
        name: '[multiple] zero field value (required)',
        field: (RelationField()
          ..name = 'test'
          ..maxSelect = 2
          ..collectionId = demo1.id
          ..required = true),
        record: () {
          final Record record = newRecord(newBaseCollection('test_collection'));
          record.setRaw('test', <String>[]);
          return record;
        },
        expectError: true,
      ),
      (
        name: '[multiple] id from other collection',
        field: (RelationField()
          ..name = 'test'
          ..maxSelect = 2
          ..collectionId = demo1.id),
        record: () {
          final Record record = newRecord(newBaseCollection('test_collection'));
          record.setRaw('test', <String>['84nmscqy84lsi1t', 'achvryl401bhse3']);
          return record;
        },
        expectError: true,
      ),
      (
        name: '[multiple] valid id',
        field: (RelationField()
          ..name = 'test'
          ..maxSelect = 2
          ..collectionId = demo1.id),
        record: () {
          final Record record = newRecord(newBaseCollection('test_collection'));
          record.setRaw('test', <String>['84nmscqy84lsi1t', 'al1h9ijdeojtsjy']);
          return record;
        },
        expectError: false,
      ),
      (
        name: '[multiple] > MaxSelect',
        field: (RelationField()
          ..name = 'test'
          ..maxSelect = 2
          ..collectionId = demo1.id),
        record: () {
          final Record record = newRecord(newBaseCollection('test_collection'));
          record.setRaw('test', <String>[
            '84nmscqy84lsi1t',
            'al1h9ijdeojtsjy',
            'imy661ixudk5izi',
          ]);
          return record;
        },
        expectError: true,
      ),
      (
        name: '[multiple] < MinSelect',
        field: (RelationField()
          ..name = 'test'
          ..minSelect = 2
          ..maxSelect = 99
          ..collectionId = demo1.id),
        record: () {
          final Record record = newRecord(newBaseCollection('test_collection'));
          record.setRaw('test', <String>['84nmscqy84lsi1t']);
          return record;
        },
        expectError: true,
      ),
      (
        name: '[multiple] >= MinSelect',
        field: (RelationField()
          ..name = 'test'
          ..minSelect = 2
          ..maxSelect = 99
          ..collectionId = demo1.id),
        record: () {
          final Record record = newRecord(newBaseCollection('test_collection'));
          record.setRaw('test', <String>[
            '84nmscqy84lsi1t',
            'al1h9ijdeojtsjy',
            'imy661ixudk5izi',
          ]);
          return record;
        },
        expectError: false,
      ),
    ];

    for (final _RelationFieldValidateValue0 s in scenarios) {
      await step(s.name, () async {
        Object? err;
        err = await errOf(() => s.field.validateValue(app, s.record()));

        final bool hasErr = err != null;
        if (hasErr != s.expectError) {
          fail('Expected hasErr ${s.expectError}, got $hasErr ($err)');
        }
      });
    }
  });

  group('RelationFieldValidateSettings', () {
    late final TestApp app;
    late final Collection demo1;
    setUpAll(() async {
      app = await newTestApp();
      demo1 = app.findCollectionByNameOrId('demo1');
    });
    tearDownAll(() => app.cleanup());
    testDefaultFieldIdValidation(fieldTypeRelation);
    testDefaultFieldNameValidation(fieldTypeRelation);
    testDefaultFieldHelpValidation(fieldTypeRelation);

    final List<_RelationFieldValidateSettings0> scenarios =
        <_RelationFieldValidateSettings0>[
          (
            name: 'zero minimal',
            field: (Collection col) {
              return (RelationField()
                ..id = 'test'
                ..name = 'test');
            },
            expectErrors: <String>['collectionId'],
          ),
          (
            name: 'invalid collectionId',
            field: (Collection col) {
              return (RelationField()
                ..id = 'test'
                ..name = 'test'
                ..collectionId = demo1.name);
            },
            expectErrors: <String>['collectionId'],
          ),
          (
            name: 'valid collectionId',
            field: (Collection col) {
              return (RelationField()
                ..id = 'test'
                ..name = 'test'
                ..collectionId = demo1.id);
            },
            expectErrors: <String>[],
          ),
          (
            name: 'base->view',
            field: (Collection col) {
              return (RelationField()
                ..id = 'test'
                ..name = 'test'
                ..collectionId = 'v9gwnfh02gjq1q0');
            },
            expectErrors: <String>['collectionId'],
          ),
          (
            name: 'view->view',
            field: (Collection col) {
              col.type = collectionTypeView;
              return (RelationField()
                ..id = 'test'
                ..name = 'test'
                ..collectionId = 'v9gwnfh02gjq1q0');
            },
            expectErrors: <String>[],
          ),
          (
            name: 'MinSelect < 0',
            field: (Collection col) {
              return (RelationField()
                ..id = 'test'
                ..name = 'test'
                ..collectionId = demo1.id
                ..minSelect = -1);
            },
            expectErrors: <String>['minSelect'],
          ),
          (
            name: 'MinSelect > 0',
            field: (Collection col) {
              return (RelationField()
                ..id = 'test'
                ..name = 'test'
                ..collectionId = demo1.id
                ..minSelect = 1);
            },
            expectErrors: <String>['maxSelect'],
          ),
          (
            name: 'MaxSelect < MinSelect',
            field: (Collection col) {
              return (RelationField()
                ..id = 'test'
                ..name = 'test'
                ..collectionId = demo1.id
                ..minSelect = 2
                ..maxSelect = 1);
            },
            expectErrors: <String>['maxSelect'],
          ),
          (
            name: 'MaxSelect >= MinSelect',
            field: (Collection col) {
              return (RelationField()
                ..id = 'test'
                ..name = 'test'
                ..collectionId = demo1.id
                ..minSelect = 2
                ..maxSelect = 2);
            },
            expectErrors: <String>[],
          ),
        ];

    for (final _RelationFieldValidateSettings0 s in scenarios) {
      test(s.name, () async {
        final Collection collection = newBaseCollection('test_collection');
        // set a dummy known id so that it can be replaced
        collection.fields.getByName('id')!.id = 'test';

        final RelationField field = s.field(collection);

        collection.fields.add(field);

        final Object? errs = await errOf(
          () => field.validateSettings(app, collection),
        );

        testValidationErrors(errs, s.expectErrors);
      });
    }
  });

  group('RelationFieldFindSetter', () {
    final List<_RelationFieldFindSetter0> scenarios =
        <_RelationFieldFindSetter0>[
          (
            name: 'no match',
            key: 'example',
            value: 'b',
            field: (RelationField()
              ..name = 'test'
              ..maxSelect = 1),
            hasSetter: false,
            expected: '',
          ),
          (
            name: 'exact match (single)',
            key: 'test',
            value: 'b',
            field: (RelationField()
              ..name = 'test'
              ..maxSelect = 1),
            hasSetter: true,
            expected: '"b"',
          ),
          (
            name: 'exact match (multiple)',
            key: 'test',
            value: <String>['a', 'b'],
            field: (RelationField()
              ..name = 'test'
              ..maxSelect = 2),
            hasSetter: true,
            expected: '["a","b"]',
          ),
          (
            name: 'append (single)',
            key: 'test+',
            value: 'b',
            field: (RelationField()
              ..name = 'test'
              ..maxSelect = 1),
            hasSetter: true,
            expected: '"b"',
          ),
          (
            name: 'append (multiple)',
            key: 'test+',
            value: <String>['a'],
            field: (RelationField()
              ..name = 'test'
              ..maxSelect = 2),
            hasSetter: true,
            expected: '["c","d","a"]',
          ),
          (
            name: 'prepend (single)',
            key: '+test',
            value: 'b',
            field: (RelationField()
              ..name = 'test'
              ..maxSelect = 1),
            hasSetter: true,
            expected: '"d"',
          ),
          (
            name: 'prepend (multiple)',
            key: '+test',
            value: <String>['a'],
            field: (RelationField()
              ..name = 'test'
              ..maxSelect = 2),
            hasSetter: true,
            expected: '["a","c","d"]',
          ),
          (
            name: 'subtract (single)',
            key: 'test-',
            value: 'd',
            field: (RelationField()
              ..name = 'test'
              ..maxSelect = 1),
            hasSetter: true,
            expected: '"c"',
          ),
          (
            name: 'subtract (multiple)',
            key: 'test-',
            value: <String>['unknown', 'c'],
            field: (RelationField()
              ..name = 'test'
              ..maxSelect = 2),
            hasSetter: true,
            expected: '["d"]',
          ),
        ];

    for (final _RelationFieldFindSetter0 s in scenarios) {
      test(s.name, () async {
        final Collection collection = newBaseCollection('test_collection');
        collection.fields.add(s.field);

        final SetterFunc? setter = s.field.findSetter(s.key);

        final bool hasSetter = setter != null;
        if (hasSetter != s.hasSetter) {
          fail('Expected hasSetter ${s.hasSetter}, got $hasSetter');
        }

        if (!hasSetter) {
          return;
        }

        final Record record = newRecord(collection);
        record.setRaw(s.field.name, <String>['c', 'd']);

        setter(record, s.value);

        final String raw = encodeJson(record.get(s.field.name));
        final String rawStr = raw;

        if (rawStr != s.expected) {
          fail('Expected ${s.expected}, got $rawStr');
        }
      });
    }
  });
}
