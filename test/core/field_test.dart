// Ported from: core/field_test.go
//
// Holds the shared helpers of the field_*_test.dart files (Go has them in the same file as package level
// functions). It has no tests of its own.
import 'dart:async';

import 'package:pocketdox/src/core/collection_model.dart';
import 'package:pocketdox/src/core/field.dart';
import 'package:pocketdox/src/tools/validation/validation.dart'
    show ValidationErrors;
import 'package:test/test.dart';

import '../support/test_app.dart';

void main() {}

/// Runs the validateSettings of [f] and returns the field errors (empty if there are none).
Future<ValidationErrors> settingsErrors(
  TestApp app,
  Field f,
  Collection collection,
) async {
  try {
    await f.validateSettings(app, collection);
  } on ValidationErrors catch (errs) {
    return errs;
  }
  return ValidationErrors();
}

void testFieldBaseMethods(String fieldType) {
  final Field Function()? factory = fields[fieldType];
  if (factory == null) {
    fail('Missing "$fieldType" field factory');
  }

  final Field f = factory();

  test('type', () {
    expect(f.type(), fieldType);
  });

  test('id', () {
    for (final String expected in <String>['new_id', '']) {
      f.id = expected;
      expect(f.id, expected);
    }
  });

  test('name', () {
    for (final String expected in <String>['new_name', '']) {
      f.name = expected;
      expect(f.name, expected);
    }
  });

  test('system', () {
    for (final bool expected in <bool>[false, true]) {
      f.system = expected;
      expect(f.system, expected);
    }
  });

  test('hidden', () {
    for (final bool expected in <bool>[false, true]) {
      f.hidden = expected;
      expect(f.hidden, expected);
    }
  });
}

void testDefaultFieldIdValidation(String fieldType) {
  final List<(String, Field Function(), bool)> scenarios =
      <(String, Field Function(), bool)>[
        ('empty value', () => fields[fieldType]!(), true),
        ('invalid length', () => fields[fieldType]!()..id = 'a' * 101, true),
        ('valid length', () => fields[fieldType]!()..id = 'a' * 100, false),
      ];

  for (final (String name, Field Function() field, bool expectError)
      in scenarios) {
    test('[id] $name', () async {
      final TestApp app = await newTestApp();
      addTearDown(app.cleanup);
      final Collection collection = newBaseCollection('test_collection');

      final ValidationErrors errs = await settingsErrors(
        app,
        field(),
        collection,
      );

      final bool hasErr = errs['id'] != null;
      expect(
        hasErr,
        expectError,
        reason: 'Expected hasErr $expectError, got $hasErr ($errs)',
      );
    });
  }
}

void testDefaultFieldNameValidation(String fieldType) {
  Field Function() named(String n) =>
      () => fields[fieldType]!()..name = n;

  final List<(String, Field Function(), bool)> scenarios =
      <(String, Field Function(), bool)>[
        ('empty value', () => fields[fieldType]!(), true),
        ('invalid length', named('a' * 101), true),
        ('valid length', named('a' * 100), false),
        ('invalid regex', named('test('), true),
        ('valid regex', named('test_123'), false),
        ('_via_', named('a_via_b'), true),
        ('system reserved - null', named('null'), true),
        ('system reserved - false', named('false'), true),
        ('system reserved - true', named('true'), true),
        ('system reserved - _rowid_', named('_rowid_'), true),
        ('system reserved - expand', named('expand'), true),
        ('system reserved - collectionId', named('collectionId'), true),
        ('system reserved - collectionName', named('collectionName'), true),
      ];

  for (final (String name, Field Function() field, bool expectError)
      in scenarios) {
    test('[name] $name', () async {
      final TestApp app = await newTestApp();
      addTearDown(app.cleanup);
      final Collection collection = newBaseCollection('test_collection');

      final ValidationErrors errs = await settingsErrors(
        app,
        field(),
        collection,
      );

      final bool hasErr = errs['name'] != null;
      expect(
        hasErr,
        expectError,
        reason: 'Expected hasErr $expectError, got $hasErr ($errs)',
      );
    });
  }
}

/// Go: testDefaultFieldHelpValidation[T]; here the field is created from its [fieldType].
void testDefaultFieldHelpValidation(String fieldType) {
  final List<(String, Map<String, Object?>, bool)> scenarios =
      <(String, Map<String, Object?>, bool)>[
        ('empty value', <String, Object?>{}, false),
        ('< max limit', <String, Object?>{'help': 'abc'}, false),
        ('= max limit', <String, Object?>{'help': 'a' * 300}, false),
        ('> max limit', <String, Object?>{'help': 'a' * 301}, true),
      ];

  for (final (String name, Map<String, Object?> json, bool expectError)
      in scenarios) {
    test('[help] $name', () async {
      final TestApp app = await newTestApp();
      addTearDown(app.cleanup);
      final Collection collection = newBaseCollection('test_collection');

      final Field field = fields[fieldType]!()..fromJson(json);

      final ValidationErrors errs = await settingsErrors(
        app,
        field,
        collection,
      );

      final bool hasErr = errs['help'] != null;
      expect(
        hasErr,
        expectError,
        reason: 'Expected hasErr $expectError, got $hasErr ($errs)',
      );
    });
  }
}
