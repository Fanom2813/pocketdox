// Ported from: core/field_file_test.go
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:pocketdox/src/core/field_file.dart';
import 'package:pocketdox/src/tools/filesystem/file.dart';
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/field.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/tools/types/types.dart';
import 'package:pocketdox/src/core/field_text.dart';
import 'package:pocketdox/src/tools/list/list.dart';
import 'package:pocketdox/src/tools/filesystem/filesystem.dart' as filesystem;
import 'package:pocketdox/src/tools/filesystem/blob/bucket.dart'
    show ListObject;
import 'package:test/test.dart';

import '../support/request.dart';
import '../support/test_app.dart';
import '../support/validation_errors.dart';
import '../support/sprintf.dart';
import '../support/step.dart';
import 'field_test.dart';

typedef _FileFieldColumnType0 = ({
  String name,
  FileField field,
  String expected,
});
typedef _FileFieldIsMultiple0 = ({String name, FileField field, bool expected});
typedef _FileFieldPrepareValue0 = ({
  Object? raw,
  FileField field,
  String expected,
});
typedef _FileFieldDriverValue0 = ({
  Object? raw,
  FileField field,
  String expected,
});
typedef _FileFieldValidateValue0 = ({
  String name,
  FileField field,
  Record Function() record,
  bool expectError,
});
typedef _FileFieldValidateSettings0 = ({
  String name,
  FileField Function() field,
  List<String> expectErrors,
});
typedef _FileFieldCalculateMaxBodySize0 = ({FileField field, int expected});
typedef _FileFieldFindGetter0 = ({
  String name,
  String key,
  bool hasGetter,
  String expected,
});
typedef _FileFieldFindSetter0 = ({
  String name,
  String key,
  Object? value,
  FileField field,
  bool hasSetter,
  String expected,
});

void main() {
  group('FileFieldBaseMethods', () {
    testFieldBaseMethods(fieldTypeFile);
  });

  group('FileFieldColumnType', () {
    final List<_FileFieldColumnType0> scenarios = <_FileFieldColumnType0>[
      (
        name: 'single (zero)',
        field: (FileField()),
        expected: 'TEXT DEFAULT \'\' NOT NULL',
      ),
      (
        name: 'single',
        field: (FileField()..maxSelect = 1),
        expected: 'TEXT DEFAULT \'\' NOT NULL',
      ),
      (
        name: 'multiple',
        field: (FileField()..maxSelect = 2),
        expected: 'JSON DEFAULT \'[]\' NOT NULL',
      ),
    ];

    for (final _FileFieldColumnType0 s in scenarios) {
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

  group('FileFieldIsMultiple', () {
    final List<_FileFieldIsMultiple0> scenarios = <_FileFieldIsMultiple0>[
      (name: 'zero', field: (FileField()), expected: false),
      (name: 'single', field: (FileField()..maxSelect = 1), expected: false),
      (name: 'multiple', field: (FileField()..maxSelect = 2), expected: true),
    ];

    for (final _FileFieldIsMultiple0 s in scenarios) {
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

  group('FileFieldPrepareValue', () {
    final Record record = newRecord(newBaseCollection('test'));

    final File f1 = newFileFromBytes(utf8.encode('test'), 'test1.txt');
    final String f1Raw = encodeJson(f1);

    final File? nullFile = null;

    final List<_FileFieldPrepareValue0> scenarios = <_FileFieldPrepareValue0>[
      (raw: null, field: (FileField()..maxSelect = 1), expected: '""'),
      (raw: '', field: (FileField()..maxSelect = 1), expected: '""'),
      (raw: 123, field: (FileField()..maxSelect = 1), expected: '"123"'),
      (raw: 'a', field: (FileField()..maxSelect = 1), expected: '"a"'),
      (raw: '["a"]', field: (FileField()..maxSelect = 1), expected: '"a"'),
      (raw: f1, field: (FileField()..maxSelect = 1), expected: f1Raw),
      (raw: f1, field: (FileField()..maxSelect = 1), expected: f1Raw),
      (raw: nullFile, field: (FileField()..maxSelect = 1), expected: '""'),
      (raw: <String>[], field: (FileField()..maxSelect = 1), expected: '""'),
      (
        raw: <String>['a', 'b'],
        field: (FileField()..maxSelect = 1),
        expected: '"b"',
      ),
      (raw: null, field: (FileField()..maxSelect = 2), expected: '[]'),
      (raw: '', field: (FileField()..maxSelect = 2), expected: '[]'),
      (raw: 123, field: (FileField()..maxSelect = 2), expected: '["123"]'),
      (raw: 'a', field: (FileField()..maxSelect = 2), expected: '["a"]'),
      (raw: '["a"]', field: (FileField()..maxSelect = 2), expected: '["a"]'),
      (
        raw: <Object?>[f1],
        field: (FileField()..maxSelect = 2),
        expected: '[$f1Raw]',
      ),
      (
        raw: <Object?>[f1],
        field: (FileField()..maxSelect = 2),
        expected: '[$f1Raw]',
      ),
      (
        raw: <Object?>[f1],
        field: (FileField()..maxSelect = 2),
        expected: '[$f1Raw]',
      ),
      (
        raw: <Object?>[nullFile, f1],
        field: (FileField()..maxSelect = 2),
        expected: '[$f1Raw]',
      ),
      (raw: <String>[], field: (FileField()..maxSelect = 2), expected: '[]'),
      (
        raw: <String>['a', 'b', 'c'],
        field: (FileField()..maxSelect = 2),
        expected: '["a","b","c"]',
      ),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final _FileFieldPrepareValue0 s = scenarios[i];
      test(sprintf_('%d_%#v_%v', i, s.raw, s.field.isMultiple()), () async {
        final Object? v = s.field.prepareValue(record, s.raw);

        final String vRaw = encodeJson(v);

        if (vRaw != s.expected) {
          fail('Expected ${s.expected}, got $vRaw');
        }
      });
    }
  });

  group('FileFieldDriverValue', () {
    final File f1 = newFileFromBytes(utf8.encode('test'), 'test.txt');

    final List<_FileFieldDriverValue0> scenarios = <_FileFieldDriverValue0>[
      (raw: null, field: (FileField()..maxSelect = 1), expected: '""'),
      (raw: '', field: (FileField()..maxSelect = 1), expected: '""'),
      (raw: 123, field: (FileField()..maxSelect = 1), expected: '"123"'),
      (raw: 'a', field: (FileField()..maxSelect = 1), expected: '"a"'),
      (raw: '["a"]', field: (FileField()..maxSelect = 1), expected: '"a"'),
      (raw: f1, field: (FileField()..maxSelect = 1), expected: '"${f1.name}"'),
      (raw: <String>[], field: (FileField()..maxSelect = 1), expected: '""'),
      (
        raw: <String>['a', 'b'],
        field: (FileField()..maxSelect = 1),
        expected: '"b"',
      ),
      (raw: null, field: (FileField()..maxSelect = 2), expected: '[]'),
      (raw: '', field: (FileField()..maxSelect = 2), expected: '[]'),
      (raw: 123, field: (FileField()..maxSelect = 2), expected: '["123"]'),
      (raw: 'a', field: (FileField()..maxSelect = 2), expected: '["a"]'),
      (raw: '["a"]', field: (FileField()..maxSelect = 2), expected: '["a"]'),
      (
        raw: <Object?>['a', f1],
        field: (FileField()..maxSelect = 2),
        expected: '["a","${f1.name}"]',
      ),
      (raw: <String>[], field: (FileField()..maxSelect = 2), expected: '[]'),
      (
        raw: <String>['a', 'b', 'c'],
        field: (FileField()..maxSelect = 2),
        expected: '["a","b","c"]',
      ),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final _FileFieldDriverValue0 s = scenarios[i];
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

  test('FileFieldValidateValue', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final Collection collection = newBaseCollection('test_collection');

    final File f1 = newFileFromBytes(utf8.encode('test'), 'test1.txt');

    final File f2 = newFileFromBytes(utf8.encode('test'), 'test2.txt');

    final File f3 = newFileFromBytes(utf8.encode('test_abc'), 'test3.txt');

    final File f4 = newFileFromBytes(
      Uint8List(defaultFileFieldMaxSize + 1),
      'test4.txt',
    );

    final File f5 = newFileFromBytes(
      Uint8List(defaultFileFieldMaxSize),
      'test5.txt',
    );

    final List<_FileFieldValidateValue0> scenarios = <_FileFieldValidateValue0>[
      (
        name: 'zero field value (not required)',
        field: (FileField()
          ..name = 'test'
          ..maxSize = 9999
          ..maxSelect = 1),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', '');
          return record;
        },
        expectError: false,
      ),
      (
        name: 'zero field value (required)',
        field: (FileField()
          ..name = 'test'
          ..maxSize = 9999
          ..maxSelect = 1
          ..required = true),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', '');
          return record;
        },
        expectError: true,
      ),
      (
        name: 'new plain filename',
        field: (FileField()
          ..name = 'test'
          ..maxSize = 9999
          ..maxSelect = 1),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', 'a');
          return record;
        },
        expectError: true,
      ),
      (
        name: 'new file',
        field: (FileField()
          ..name = 'test'
          ..maxSize = 9999
          ..maxSelect = 1),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', f1);
          return record;
        },
        expectError: false,
      ),
      (
        name: 'new files > MaxSelect',
        field: (FileField()
          ..name = 'test'
          ..maxSize = 9999
          ..maxSelect = 1),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', <Object?>[f1, f2]);
          return record;
        },
        expectError: true,
      ),
      (
        name: 'new files <= MaxSelect',
        field: (FileField()
          ..name = 'test'
          ..maxSize = 9999
          ..maxSelect = 2),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', <Object?>[f1, f2]);
          return record;
        },
        expectError: false,
      ),
      (
        name: '> default MaxSize',
        field: (FileField()..name = 'test'),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', f4);
          return record;
        },
        expectError: true,
      ),
      (
        name: '<= default MaxSize',
        field: (FileField()..name = 'test'),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', f5);
          return record;
        },
        expectError: false,
      ),
      (
        name: '> MaxSize',
        field: (FileField()
          ..name = 'test'
          ..maxSize = 4
          ..maxSelect = 3),
        record: () {
          final Record record = newRecord(collection);

          record.setRaw('test', <Object?>[f1, f2, f3]);
          return record;
        },
        expectError: true,
      ),
      (
        name: '<= MaxSize',
        field: (FileField()
          ..name = 'test'
          ..maxSize = 8
          ..maxSelect = 3),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', <Object?>[f1, f2, f3]);
          return record;
        },
        expectError: false,
      ),
      (
        name: 'non-matching MimeType',
        field: (FileField()
          ..name = 'test'
          ..maxSize = 999
          ..maxSelect = 3
          ..mimeTypes = <String>['a', 'b']),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', <Object?>[f1, f2]);
          return record;
        },
        expectError: true,
      ),
      (
        name: 'matching MimeType',
        field: (FileField()
          ..name = 'test'
          ..maxSize = 999
          ..maxSelect = 3
          ..mimeTypes = <String>['text/plain', 'b']),
        record: () {
          final Record record = newRecord(collection);
          record.setRaw('test', <Object?>[f1, f2]);
          return record;
        },
        expectError: false,
      ),
      (
        name: 'existing files > MaxSelect',
        field: (FileField()
          ..name = 'file_many'
          ..maxSize = 999
          ..maxSelect = 2),
        record: () {
          final Record record = app.findRecordById('demo1', '84nmscqy84lsi1t');
          return record;
        },
        expectError: true,
      ),
      (
        name: 'existing files should ignore the MaxSize and Mimetypes checks',
        field: (FileField()
          ..name = 'file_many'
          ..maxSize = 1
          ..maxSelect = 5
          ..mimeTypes = <String>['a', 'b']),
        record: () {
          final Record record = app.findRecordById('demo1', '84nmscqy84lsi1t');
          return record;
        },
        expectError: false,
      ),
      (
        name: 'existing + new file > MaxSelect (5+2)',
        field: (FileField()
          ..name = 'file_many'
          ..maxSize = 999
          ..maxSelect = 6),
        record: () {
          final Record record = app.findRecordById('demo1', '84nmscqy84lsi1t');
          record.set('file_many+', <Object?>[f1, f2]);
          return record;
        },
        expectError: true,
      ),
      (
        name: 'existing + new file <= MaxSelect (5+2)',
        field: (FileField()
          ..name = 'file_many'
          ..maxSize = 999
          ..maxSelect = 7),
        record: () {
          final Record record = app.findRecordById('demo1', '84nmscqy84lsi1t');
          record.set('file_many+', <Object?>[f1, f2]);
          return record;
        },
        expectError: false,
      ),
      (
        name: 'existing + new filename',
        field: (FileField()
          ..name = 'file_many'
          ..maxSize = 999
          ..maxSelect = 99),
        record: () {
          final Record record = app.findRecordById('demo1', '84nmscqy84lsi1t');
          record.set('file_many+', 'test123.png');
          return record;
        },
        expectError: true,
      ),
    ];

    for (final _FileFieldValidateValue0 s in scenarios) {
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

  group('FileFieldValidateSettings', () {
    testDefaultFieldIdValidation(fieldTypeFile);
    testDefaultFieldNameValidation(fieldTypeFile);
    testDefaultFieldHelpValidation(fieldTypeFile);

    final List<_FileFieldValidateSettings0> scenarios =
        <_FileFieldValidateSettings0>[
          (
            name: 'zero minimal',
            field: () {
              return (FileField()
                ..id = 'test'
                ..name = 'test');
            },
            expectErrors: <String>[],
          ),
          (
            name: '0x0 thumb',
            field: () {
              return (FileField()
                ..id = 'test'
                ..name = 'test'
                ..maxSelect = 1
                ..thumbs = <String>['100x200', '0x0']);
            },
            expectErrors: <String>['thumbs'],
          ),
          (
            name: '0x0t thumb',
            field: () {
              return (FileField()
                ..id = 'test'
                ..name = 'test'
                ..maxSize = 1
                ..maxSelect = 1
                ..thumbs = <String>['100x200', '0x0t']);
            },
            expectErrors: <String>['thumbs'],
          ),
          (
            name: '0x0b thumb',
            field: () {
              return (FileField()
                ..id = 'test'
                ..name = 'test'
                ..maxSize = 1
                ..maxSelect = 1
                ..thumbs = <String>['100x200', '0x0b']);
            },
            expectErrors: <String>['thumbs'],
          ),
          (
            name: '0x0f thumb',
            field: () {
              return (FileField()
                ..id = 'test'
                ..name = 'test'
                ..maxSize = 1
                ..maxSelect = 1
                ..thumbs = <String>['100x200', '0x0f']);
            },
            expectErrors: <String>['thumbs'],
          ),
          (
            name: 'invalid format',
            field: () {
              return (FileField()
                ..id = 'test'
                ..name = 'test'
                ..maxSize = 1
                ..maxSelect = 1
                ..thumbs = <String>['100x200', '100x']);
            },
            expectErrors: <String>['thumbs'],
          ),
          (
            name: 'valid thumbs',
            field: () {
              return (FileField()
                ..id = 'test'
                ..name = 'test'
                ..maxSize = 1
                ..maxSelect = 1
                ..thumbs = <String>['100x200', '100x40', '100x200']);
            },
            expectErrors: <String>[],
          ),
          (
            name: 'MaxSize > safe json int',
            field: () {
              return (FileField()
                ..id = 'test'
                ..name = 'test'
                ..maxSize = 1 << 53);
            },
            expectErrors: <String>['maxSize'],
          ),
          (
            name: 'MaxSize < 0',
            field: () {
              return (FileField()
                ..id = 'test'
                ..name = 'test'
                ..maxSize = -1);
            },
            expectErrors: <String>['maxSize'],
          ),
          (
            name: 'MaxSelect > safe json int',
            field: () {
              return (FileField()
                ..id = 'test'
                ..name = 'test'
                ..maxSelect = 1 << 53);
            },
            expectErrors: <String>['maxSelect'],
          ),
          (
            name: 'MaxSelect < 0',
            field: () {
              return (FileField()
                ..id = 'test'
                ..name = 'test'
                ..maxSelect = -1);
            },
            expectErrors: <String>['maxSelect'],
          ),
        ];

    for (final _FileFieldValidateSettings0 s in scenarios) {
      test(s.name, () async {
        final TestApp app = await newTestApp();
        addTearDown(app.cleanup);
        final FileField field = s.field();

        final Collection collection = newBaseCollection('test_collection');
        collection.fields.add(field);

        final Object? errs = await errOf(
          () => field.validateSettings(app, collection),
        );

        testValidationErrors(errs, s.expectErrors);
      });
    }
  });

  group('FileFieldCalculateMaxBodySize', () {
    final List<_FileFieldCalculateMaxBodySize0> scenarios =
        <_FileFieldCalculateMaxBodySize0>[
          (field: (FileField()), expected: defaultFileFieldMaxSize),
          (
            field: (FileField()..maxSelect = 2),
            expected: 2 * defaultFileFieldMaxSize,
          ),
          (field: (FileField()..maxSize = 10), expected: 10),
          (
            field: (FileField()
              ..maxSize = 10
              ..maxSelect = 1),
            expected: 10,
          ),
          (
            field: (FileField()
              ..maxSize = 10
              ..maxSelect = 2),
            expected: 20,
          ),
        ];

    for (int i = 0; i < scenarios.length; i++) {
      final _FileFieldCalculateMaxBodySize0 s = scenarios[i];
      test(
        sprintf_('%d_%d_%d', i, s.field.maxSelect, s.field.maxSize),
        () async {
          final int result = s.field.calculateMaxBodySize();

          if (result != s.expected) {
            fail('Expected ${s.expected}, got $result');
          }
        },
      );
    }
  });

  test('FileFieldFindGetter', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final File f1 = newFileFromBytes(utf8.encode('test'), 'f1');
    f1.name = 'f1';

    final File f2 = newFileFromBytes(utf8.encode('test'), 'f2');
    f2.name = 'f2';

    final Record record = app.findRecordById('demo3', 'lcl9d87w22ml6jy');
    record.set('files+', <Object?>[f1, f2]);
    record.set('files-', 'test_FLurQTgrY8.txt');

    final Field? fld = record.collection().fields.getByName('files');
    if (fld is! FileField) {
      fail('Expected *core.FileField, got $fld');
    }
    final FileField field = fld;

    final List<_FileFieldFindGetter0> scenarios = <_FileFieldFindGetter0>[
      (name: 'no match', key: 'example', hasGetter: false, expected: ''),
      (
        name: 'exact match',
        key: field.name,
        hasGetter: true,
        expected: '["300_UhLKX91HVb.png",{"name":"f1","originalName":"f1","size":4},{"name":"f2","originalName":"f2","size":4}]',
      ),
      (
        name: 'unsaved',
        key: '${field.name}:unsaved',
        hasGetter: true,
        expected: '[{"name":"f1","originalName":"f1","size":4},{"name":"f2","originalName":"f2","size":4}]',
      ),
    ];

    for (final _FileFieldFindGetter0 s in scenarios) {
      await step(s.name, () async {
        final GetterFunc? getter = field.findGetter(s.key);

        final bool hasGetter = getter != null;
        if (hasGetter != s.hasGetter) {
          fail('Expected hasGetter ${s.hasGetter}, got $hasGetter');
        }

        if (!hasGetter) {
          return;
        }

        final Object? v = getter(record);

        final String raw = encodeJson(v);
        final String rawStr = raw;

        if (rawStr != s.expected) {
          fail('Expected\n${s.expected}\ngot\n$rawStr');
        }
      });
    }
  });

  group('FileFieldFindSetter', () {
    final List<_FileFieldFindSetter0> scenarios = <_FileFieldFindSetter0>[
      (
        name: 'no match',
        key: 'example',
        value: 'b',
        field: (FileField()
          ..name = 'test'
          ..maxSelect = 1),
        hasSetter: false,
        expected: '',
      ),
      (
        name: 'exact match (single)',
        key: 'test',
        value: 'b',
        field: (FileField()
          ..name = 'test'
          ..maxSelect = 1),
        hasSetter: true,
        expected: '"b"',
      ),
      (
        name: 'exact match (multiple)',
        key: 'test',
        value: <String>['a', 'b', 'b'],
        field: (FileField()
          ..name = 'test'
          ..maxSelect = 2),
        hasSetter: true,
        expected: '["a","b"]',
      ),
      (
        name: 'append (single)',
        key: 'test+',
        value: 'b',
        field: (FileField()
          ..name = 'test'
          ..maxSelect = 1),
        hasSetter: true,
        expected: '"b"',
      ),
      (
        name: 'append (multiple)',
        key: 'test+',
        value: <String>['a'],
        field: (FileField()
          ..name = 'test'
          ..maxSelect = 2),
        hasSetter: true,
        expected: '["c","d","a"]',
      ),
      (
        name: 'prepend (single)',
        key: '+test',
        value: 'b',
        field: (FileField()
          ..name = 'test'
          ..maxSelect = 1),
        hasSetter: true,
        expected: '"d"',
      ),
      (
        name: 'prepend (multiple)',
        key: '+test',
        value: <String>['a'],
        field: (FileField()
          ..name = 'test'
          ..maxSelect = 2),
        hasSetter: true,
        expected: '["a","c","d"]',
      ),
      (
        name: 'subtract (single)',
        key: 'test-',
        value: 'd',
        field: (FileField()
          ..name = 'test'
          ..maxSelect = 1),
        hasSetter: true,
        expected: '"c"',
      ),
      (
        name: 'subtract (multiple)',
        key: 'test-',
        value: <String>['unknown', 'c'],
        field: (FileField()
          ..name = 'test'
          ..maxSelect = 2),
        hasSetter: true,
        expected: '["d"]',
      ),
    ];

    for (final _FileFieldFindSetter0 s in scenarios) {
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

  test('FileFieldIntercept', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final Collection demo1 = app.findCollectionByNameOrId('demo1');
    // trigger validation error
    (demo1.fields.getByName('text')! as TextField).required = true;

    final File f1 = newFileFromBytes(utf8.encode('test'), 'new1.txt');

    final File f2 = newFileFromBytes(utf8.encode('test'), 'new2.txt');

    final File f3 = newFileFromBytes(utf8.encode('test'), 'new3.txt');

    final File f4 = newFileFromBytes(utf8.encode('test'), 'new4.txt');

    final Record record = newRecord(demo1);

    await step('1. create - with validation error', () async {
      Object? err;
      record.set('file_many', <Object?>[f1, f2]);

      err = await errOf(() => app.save(record));

      testValidationErrors(err, <String>['text']);

      List<Object?> value = record.getRaw('file_many') as List<Object?>;
      if (value.length != 2) {
        fail('Expected the file field value to be unchanged, got $value');
      }
    });

    await step('2. create - fixing the validation error', () async {
      record.set('text', 'abc');

      await app.save(record);

      final List<String> expectedKeys = <String>[f1.name, f2.name];

      Object? raw = record.getRaw('file_many');

      // ensure that the value was replaced with the file names
      final List<String> value = toUniqueStringSlice(raw);
      if (value.length != expectedKeys.length) {
        fail(
          'Expected the file field to be updated with the ${expectedKeys.length} file names, got\n$raw',
        );
      }
      for (final String name in expectedKeys) {
        if (!value.contains(name)) {
          fail('Missing file $name in $value');
        }
      }

      await checkRecordFiles(app, record, expectedKeys);
    });

    await step('3. update - validation error', () async {
      Object? err;
      record.set('text', '');
      record.set('file_many+', f3);
      record.set('file_many-', f2.name);

      err = await errOf(() => app.save(record));

      testValidationErrors(err, <String>['text']);

      final String raw = encodeJson(record.getRaw('file_many'));
      String expectedRaw = encodeJson(<Object?>[f1.name, f3]);
      if (expectedRaw != raw) {
        fail('Expected file field value\n$expectedRaw\ngot\n$raw');
      }

      await checkRecordFiles(app, record, <String>[f1.name, f2.name]);
    });

    await step('4. update - fixing the validation error', () async {
      record.set('text', 'abc2');

      await app.save(record);

      final String raw = encodeJson(record.getRaw('file_many'));
      final String expectedRaw = encodeJson(<Object?>[f1.name, f3.name]);
      if (expectedRaw != raw) {
        fail('Expected file field value\n$expectedRaw\ngot\n$raw');
      }

      await checkRecordFiles(app, record, <String>[f1.name, f3.name]);
    });

    await step('5. update - second time update', () async {
      record.set('file_many-', f1.name);
      record.set('file_many+', f4);

      await app.save(record);

      final String raw = encodeJson(record.getRaw('file_many'));
      final String expectedRaw = encodeJson(<Object?>[f3.name, f4.name]);
      if (expectedRaw != raw) {
        fail('Expected file field value\n$expectedRaw\ngot\n$raw');
      }

      await checkRecordFiles(app, record, <String>[f3.name, f4.name]);
    });
  });

  test('FileFieldInterceptTx', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final Collection demo1 = app.findCollectionByNameOrId('demo1');
    // trigger validation error
    (demo1.fields.getByName('text')! as TextField).required = true;

    final File f1 = newFileFromBytes(utf8.encode('test'), 'new1.txt');

    final File f2 = newFileFromBytes(utf8.encode('test'), 'new2.txt');

    final File f3 = newFileFromBytes(utf8.encode('test'), 'new3.txt');

    final File f4 = newFileFromBytes(utf8.encode('test'), 'new4.txt');

    late Record record;

    Future<void> Function(App) tx(bool succeed) {
      Object? txErr;
      if (!succeed) {
        txErr = Exception('tx error');
      }

      return (App txApp) async {
        record = newRecord(demo1);
        await step(
          sprintf_('[tx_%v] create with validation error', succeed),
          () async {
            Object? err;
            record.set('text', '');
            record.set('file_many', <Object?>[f1, f2]);

            err = await errOf(() => txApp.save(record));
            testValidationErrors(err, <String>['text']);

            // no uploaded files
            await checkRecordFiles(txApp, record, <String>[]);
          },
        );

        // ---

        await step(
          sprintf_('[tx_%v] create with fixed validation error', succeed),
          () async {
            record.set('text', 'abc');

            await txApp.save(record);

            await checkRecordFiles(txApp, record, <String>[f1.name, f2.name]);
          },
        );

        // ---

        await step(
          sprintf_('[tx_%v] update with validation error', succeed),
          () async {
            Object? err;
            record.set('text', '');
            record.set('file_many+', f3);
            record.set('file_many-', f2.name);

            err = await errOf(() => txApp.save(record));
            testValidationErrors(err, <String>['text']);

            String raw = encodeJson(record.getRaw('file_many'));
            String expectedRaw = encodeJson(<Object?>[f1.name, f3]);
            if (expectedRaw != raw) {
              fail('Expected file field value\n$expectedRaw\ngot\n$raw');
            }

            // no file changes
            await checkRecordFiles(txApp, record, <String>[f1.name, f2.name]);
          },
        );

        // ---

        await step(
          sprintf_('[tx_%v] update with fixed validation error', succeed),
          () async {
            record.set('text', 'abc2');

            await txApp.save(record);

            final String raw = encodeJson(record.getRaw('file_many'));
            final String expectedRaw = encodeJson(<Object?>[f1.name, f3.name]);
            if (expectedRaw != raw) {
              fail('Expected file field value\n$expectedRaw\ngot\n$raw');
            }

            // f2 shouldn't be deleted yet
            await checkRecordFiles(txApp, record, <String>[
              f1.name,
              f3.name,
              f2.name,
            ]);
          },
        );

        // ---

        await step(sprintf_('[tx_%v] second time update', succeed), () async {
          record.set('file_many-', f1.name);
          record.set('file_many+', f4);

          await txApp.save(record);

          final String raw = encodeJson(record.getRaw('file_many'));
          final String expectedRaw = encodeJson(<Object?>[f3.name, f4.name]);
          if (expectedRaw != raw) {
            fail('Expected file field value\n$expectedRaw\ngot\n$raw');
          }

          // f1 and f2 shouldn't be deleted yet
          await checkRecordFiles(txApp, record, <String>[
            f3.name,
            f4.name,
            f1.name,
            f2.name,
          ]);
        });

        // ---

        if (txErr != null) {
          throw txErr;
        }
      };
    }

    // failed transaction
    Object? txErr = await errOf(() => app.runInTransaction(tx(false)));
    if (txErr == null) {
      fail('Expected transaction error');
    }
    // there shouldn't be any fails associated with the record id
    await checkRecordFiles(app, record, <String>[]);

    txErr = await errOf(() => app.runInTransaction(tx(true)));
    if (txErr != null) {
      fail('Expected transaction to succeed, got $txErr');
    }
    // only the last updated files should remain
    await checkRecordFiles(app, record, <String>[f3.name, f4.name]);
  });

  test('FileFieldCreateRecordWithManyFileFields', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final Collection demo1 = app.findCollectionByNameOrId('demo1');

    final File f1 = newFileFromBytes(utf8.encode('test'), 'new1.txt');

    final File f2 = newFileFromBytes(utf8.encode('test'), 'new2.txt');

    final File f3 = newFileFromBytes(utf8.encode('test'), 'new3.txt');

    final Record record = newRecord(demo1);
    record.set('file_one', f1);
    record.set('file_many', <Object?>[f2, f3]);

    await app.save(record);

    await checkRecordFiles(app, record, <String>[f1.name, f2.name, f3.name]);
  });
}

Future<void> checkRecordFiles(
  App testApp,
  Record record,
  List<String> expectedKeys,
) async {
  final filesystem.System fsys = testApp.newFilesystem();
  try {
    final List<ListObject> objects = await fsys.list(
      '${record.baseFilesPath()}/',
    );
    final List<String> objectKeys = <String>[];
    for (final ListObject obj in objects) {
      // exclude thumbs
      if (!obj.key.contains('/thumbs_')) {
        objectKeys.add(obj.key);
      }
    }

    if (objectKeys.length != expectedKeys.length) {
      fail('Expected files:\n$expectedKeys\ngot\n$objectKeys');
    }
    for (final String key in expectedKeys) {
      final String fullKey = '${record.baseFilesPath()}/$key';
      if (!objectKeys.contains(fullKey)) {
        fail('Missing expected file key\n$fullKey\nin\n$objectKeys');
      }
    }
  } finally {
    await fsys.close();
  }
}
