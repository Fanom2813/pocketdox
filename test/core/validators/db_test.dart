// Ported from: core/validators/db_test.go
import 'package:pocketdox/src/core/validators/db.dart';
import 'package:pocketdox/src/tools/errors.dart';
import 'package:pocketdox/src/tools/validation/validation.dart';
import 'package:test/test.dart';

import '../../support/test_app.dart';
import '../../support/validation_errors.dart';

void main() {
  group('UniqueId', () {
    final List<(String, String, bool)> scenarios = <(String, String, bool)>[
      ('', '', false),
      ('test', '', true),
      ('wsmn24bux7wo113', '_collections', true),
      ('test_unique_id', 'unknown_table', true),
      ('test_unique_id', '_collections', false),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (String id, String tableName, bool expectError) = scenarios[i];
      test('${i}_${id}_$tableName', () async {
        final TestApp app = await newTestApp();
        addTearDown(app.cleanup);

        bool hasErr = false;
        try {
          await uniqueId(app.db(), tableName)(id);
        } on Object {
          hasErr = true;
        }

        expect(hasErr, expectError);
      });
    }
  });

  group('NormalizeUniqueIndexError', () {
    final List<(String, Object?, String, List<String>, List<String>)> scenarios = <(String, Object?, String, List<String>, List<String>)>[
      ('nil error (no changes)', null, 'test', <String>['a', 'b'], <String>[]),
      ('non-unique index error (no changes)', const MessageException('abc'), 'test', <String>['a', 'b'], <String>[]),
      (
        'validation error (no changes)',
        ValidationErrors(<String, Object?>{'c': const MessageException('abc')}),
        'test',
        <String>['a', 'b'],
        <String>['c'],
      ),
      (
        'unique index error but mismatched table name',
        const MessageException('UNIQUE constraint failed for fields test.a,test.b'),
        'example',
        <String>['a', 'b'],
        <String>[],
      ),
      (
        'unique index error with table name suffix matching the specified one',
        const MessageException('UNIQUE constraint failed for fields test_suffix.a,test_suffix.b'),
        'suffix',
        <String>['a', 'b', 'c'],
        <String>[],
      ),
      (
        'unique index error but mismatched fields',
        const MessageException('UNIQUE constraint failed for fields test.a,test.b'),
        'test',
        <String>['c', 'd'],
        <String>[],
      ),
      (
        'unique index error with matching table name and fields',
        const MessageException('UNIQUE constraint failed for fields test.a,test.b'),
        'test',
        <String>['a', 'b', 'c'],
        <String>['a', 'b'],
      ),
      (
        'unique index error with matching table name and field starting with the name of another non-unique field',
        const MessageException('UNIQUE constraint failed for fields test.a_2,test.c'),
        'test',
        <String>['a', 'a_2', 'c'],
        <String>['a_2', 'c'],
      ),
    ];

    for (final (String name, Object? err, String table, List<String> names, List<String> expectedKeys) in scenarios) {
      test(name, () {
        final Object? result = normalizeUniqueIndexError(err, table, names);

        if (expectedKeys.isEmpty) {
          expect(identical(result, err), isTrue, reason: 'Expected no error change, got $result');
          return;
        }

        testValidationErrors(result, expectedKeys);
      });
    }
  });
}
