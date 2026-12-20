// Ported from: core/record_query_expand_test.go
//
// Dart: Go reads the executed SQL from `QueryLogFunc`/`ExecLogFunc` of the dbx.DB. The Dart builders have no such
// hook, so TestExpandRecordsQuerySkipDuplicatedIds starts the app in dev mode, where every executed statement is
// printed to stdout (`_printQuery` in core/base.dart), and captures that output with IOOverrides.
// The scenarios name their fetchFunc ("app" - FindRecordsByIds, "error" - fails, null - the default one).
import 'dart:io';

import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/field.dart';
import 'package:pocketdox/src/core/field_relation.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:test/test.dart';

import '../support/deterministic_json.dart';
import '../support/test_app.dart';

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

ExpandFetchFunc? _fetchFunc(TestApp app, String kind) => switch (kind) {
  'app' => (RelationField relField, List<String> ids) => app.findRecordsByIds(
    relField.collectionId,
    ids,
  ),
  'error' => (RelationField relField, List<String> ids) => throw Exception(
    'test error',
  ),
  _ => null,
};

/// The number of the non-empty "expand" properties of the serialized [value].
int _nonemptyExpandProps(Object? value, String encodedStr) {
  final int totalExpandProps = '"$fieldNameExpand":'
      .allMatches(encodedStr)
      .length;
  final int totalEmptyExpands = '"$fieldNameExpand":{}'
      .allMatches(encodedStr)
      .length;
  return totalExpandProps - totalEmptyExpands;
}

void main() {
  group('ExpandRecords', () {
    late TestApp app;
    setUpAll(() async => app = await newTestApp());
    tearDownAll(() => app.cleanup());

    final List<
      ({
        String testName,
        String collectionIdOrName,
        List<String> recordIds,
        List<String> expands,
        String fetch,
        int expectNonemptyExpandProps,
        int expectExpandFailures,
      })
    >
    scenarios =
        <
          ({
            String testName,
            String collectionIdOrName,
            List<String> recordIds,
            List<String> expands,
            String fetch,
            int expectNonemptyExpandProps,
            int expectExpandFailures,
          })
        >[
          (
            testName: 'empty records',
            collectionIdOrName: '',
            recordIds: <String>[],
            expands: <String>['self_rel_one', 'self_rel_many.self_rel_one'],
            fetch: 'app',
            expectNonemptyExpandProps: 0,
            expectExpandFailures: 0,
          ),
          (
            testName: 'empty expand',
            collectionIdOrName: 'demo4',
            recordIds: <String>['i9naidtvr6qsgb4', 'qzaqccwrmva4o1n'],
            expands: <String>[],
            fetch: 'app',
            expectNonemptyExpandProps: 0,
            expectExpandFailures: 0,
          ),
          (
            testName: 'fetchFunc with error',
            collectionIdOrName: 'demo4',
            recordIds: <String>['i9naidtvr6qsgb4', 'qzaqccwrmva4o1n'],
            expands: <String>['self_rel_one', 'self_rel_many.self_rel_one'],
            fetch: 'error',
            expectNonemptyExpandProps: 0,
            expectExpandFailures: 2,
          ),
          (
            testName: 'missing relation field',
            collectionIdOrName: 'demo4',
            recordIds: <String>['i9naidtvr6qsgb4', 'qzaqccwrmva4o1n'],
            expands: <String>['missing'],
            fetch: 'app',
            expectNonemptyExpandProps: 0,
            expectExpandFailures: 1,
          ),
          (
            testName: 'existing, but non-relation type field',
            collectionIdOrName: 'demo4',
            recordIds: <String>['i9naidtvr6qsgb4', 'qzaqccwrmva4o1n'],
            expands: <String>['title'],
            fetch: 'app',
            expectNonemptyExpandProps: 0,
            expectExpandFailures: 1,
          ),
          (
            testName: 'invalid/missing second level expand',
            collectionIdOrName: 'demo4',
            recordIds: <String>['i9naidtvr6qsgb4', 'qzaqccwrmva4o1n'],
            expands: <String>['rel_one_no_cascade.title'],
            fetch: 'app',
            expectNonemptyExpandProps: 0,
            expectExpandFailures: 1,
          ),
          (
            testName: 'with nil fetchfunc',
            collectionIdOrName: 'users',
            recordIds: <String>[
              'bgs820n361vj1qd',
              '4q1xlclmfloku33',
              'oap640cot4yru2s',
            ],
            expands: <String>['rel'],
            fetch: 'null',
            expectNonemptyExpandProps: 2,
            expectExpandFailures: 0,
          ),
          (
            testName: 'expand normalizations',
            collectionIdOrName: 'demo4',
            recordIds: <String>['i9naidtvr6qsgb4', 'qzaqccwrmva4o1n'],
            expands: <String>[
              'self_rel_one',
              'self_rel_many.self_rel_many.rel_one_no_cascade',
              'self_rel_many.self_rel_one.self_rel_many.self_rel_one.rel_one_no_cascade',
              'self_rel_many',
              'self_rel_many.',
              '  self_rel_many  ',
              '',
            ],
            fetch: 'app',
            expectNonemptyExpandProps: 9,
            expectExpandFailures: 0,
          ),
          (
            testName: 'single expand',
            collectionIdOrName: 'users',
            recordIds: <String>[
              'bgs820n361vj1qd',
              '4q1xlclmfloku33',
              'oap640cot4yru2s',
            ],
            expands: <String>['rel'],
            fetch: 'app',
            expectNonemptyExpandProps: 2,
            expectExpandFailures: 0,
          ),
          (
            testName: 'with nil fetchfunc',
            collectionIdOrName: 'users',
            recordIds: <String>[
              'bgs820n361vj1qd',
              '4q1xlclmfloku33',
              'oap640cot4yru2s',
            ],
            expands: <String>['rel'],
            fetch: 'null',
            expectNonemptyExpandProps: 2,
            expectExpandFailures: 0,
          ),
          (
            testName: 'maxExpandDepth reached',
            collectionIdOrName: 'demo4',
            recordIds: <String>['qzaqccwrmva4o1n'],
            expands: <String>[
              'self_rel_many.self_rel_many.self_rel_many.self_rel_many.self_rel_many.self_rel_many.self_rel_many.self_rel_many.self_rel_many.self_rel_many.self_rel_many.self_rel_many',
            ],
            fetch: 'app',
            expectNonemptyExpandProps: 6,
            expectExpandFailures: 0,
          ),
          (
            testName:
                'simple back single relation field expand (deprecated syntax)',
            collectionIdOrName: 'demo3',
            recordIds: <String>['lcl9d87w22ml6jy'],
            expands: <String>['demo4(rel_one_no_cascade_required)'],
            fetch: 'app',
            expectNonemptyExpandProps: 1,
            expectExpandFailures: 0,
          ),
          (
            testName: 'simple back expand via single relation field',
            collectionIdOrName: 'demo3',
            recordIds: <String>['lcl9d87w22ml6jy'],
            expands: <String>['demo4_via_rel_one_no_cascade_required'],
            fetch: 'app',
            expectNonemptyExpandProps: 1,
            expectExpandFailures: 0,
          ),
          (
            testName: 'nested back expand via single relation field',
            collectionIdOrName: 'demo3',
            recordIds: <String>['lcl9d87w22ml6jy'],
            expands: <String>[
              'demo4_via_rel_one_no_cascade_required.self_rel_many.self_rel_many.self_rel_one',
            ],
            fetch: 'app',
            expectNonemptyExpandProps: 5,
            expectExpandFailures: 0,
          ),
          (
            testName: 'nested back expand via multiple relation field',
            collectionIdOrName: 'demo3',
            recordIds: <String>['lcl9d87w22ml6jy'],
            expands: <String>[
              'demo4_via_rel_many_no_cascade_required.self_rel_many.rel_many_no_cascade_required.demo4_via_rel_many_no_cascade_required',
            ],
            fetch: 'app',
            expectNonemptyExpandProps: 7,
            expectExpandFailures: 0,
          ),
          (
            testName: 'expand multiple relations sharing a common path',
            collectionIdOrName: 'demo4',
            recordIds: <String>['qzaqccwrmva4o1n'],
            expands: <String>[
              'rel_one_no_cascade',
              'rel_many_no_cascade',
              'self_rel_many.self_rel_one.rel_many_cascade',
              'self_rel_many.self_rel_one.rel_many_no_cascade_required',
            ],
            fetch: 'app',
            expectNonemptyExpandProps: 5,
            expectExpandFailures: 0,
          ),
        ];

    for (final ({
          String testName,
          String collectionIdOrName,
          List<String> recordIds,
          List<String> expands,
          String fetch,
          int expectNonemptyExpandProps,
          int expectExpandFailures,
        })
        s
        in scenarios) {
      test(s.testName, () async {
        final List<String> ids = s.recordIds.toSet().toList();
        List<Record> records = <Record>[];
        try {
          records = app.findRecordsByIds(s.collectionIdOrName, ids);
        } on Object {
          // ignored (like in Go)
        }
        final Map<String, Object> failed = await app.expandRecords(
          records,
          s.expands,
          _fetchFunc(app, s.fetch),
        );

        expect(
          failed.length,
          s.expectExpandFailures,
          reason:
              'Expected ${s.expectExpandFailures} failures, got ${failed.length}\n$failed',
        );

        final String encodedStr = deterministicJson(records);
        final int totalNonemptyExpands = _nonemptyExpandProps(
          records,
          encodedStr,
        );

        expect(
          totalNonemptyExpands,
          s.expectNonemptyExpandProps,
          reason:
              'Expected ${s.expectNonemptyExpandProps} expand props, got $totalNonemptyExpands\n$encodedStr',
        );
      });
    }
  });

  group('ExpandRecord', () {
    late TestApp app;
    setUpAll(() async => app = await newTestApp());
    tearDownAll(() => app.cleanup());

    final List<
      ({
        String testName,
        String collectionIdOrName,
        String recordId,
        List<String> expands,
        String fetch,
        int expectNonemptyExpandProps,
        int expectExpandFailures,
      })
    >
    scenarios =
        <
          ({
            String testName,
            String collectionIdOrName,
            String recordId,
            List<String> expands,
            String fetch,
            int expectNonemptyExpandProps,
            int expectExpandFailures,
          })
        >[
          (
            testName: 'empty expand',
            collectionIdOrName: 'demo4',
            recordId: 'i9naidtvr6qsgb4',
            expands: <String>[],
            fetch: 'app',
            expectNonemptyExpandProps: 0,
            expectExpandFailures: 0,
          ),
          (
            testName: 'fetchFunc with error',
            collectionIdOrName: 'demo4',
            recordId: 'i9naidtvr6qsgb4',
            expands: <String>['self_rel_one', 'self_rel_many.self_rel_one'],
            fetch: 'error',
            expectNonemptyExpandProps: 0,
            expectExpandFailures: 2,
          ),
          (
            testName: 'missing relation field',
            collectionIdOrName: 'demo4',
            recordId: 'i9naidtvr6qsgb4',
            expands: <String>['missing'],
            fetch: 'app',
            expectNonemptyExpandProps: 0,
            expectExpandFailures: 1,
          ),
          (
            testName: 'existing, but non-relation type field',
            collectionIdOrName: 'demo4',
            recordId: 'i9naidtvr6qsgb4',
            expands: <String>['title'],
            fetch: 'app',
            expectNonemptyExpandProps: 0,
            expectExpandFailures: 1,
          ),
          (
            testName: 'invalid/missing second level expand',
            collectionIdOrName: 'demo4',
            recordId: 'qzaqccwrmva4o1n',
            expands: <String>['rel_one_no_cascade.title'],
            fetch: 'app',
            expectNonemptyExpandProps: 0,
            expectExpandFailures: 1,
          ),
          (
            testName: 'expand normalizations',
            collectionIdOrName: 'demo4',
            recordId: 'qzaqccwrmva4o1n',
            expands: <String>[
              'self_rel_one',
              'self_rel_many.self_rel_many.rel_one_no_cascade',
              'self_rel_many.self_rel_one.self_rel_many.self_rel_one.rel_one_no_cascade',
              'self_rel_many',
              'self_rel_many.',
              '  self_rel_many  ',
              '',
            ],
            fetch: 'app',
            expectNonemptyExpandProps: 8,
            expectExpandFailures: 0,
          ),
          (
            testName: 'no rels to expand',
            collectionIdOrName: 'users',
            recordId: 'oap640cot4yru2s',
            expands: <String>['rel'],
            fetch: 'app',
            expectNonemptyExpandProps: 0,
            expectExpandFailures: 0,
          ),
          (
            testName: 'maxExpandDepth reached',
            collectionIdOrName: 'demo4',
            recordId: 'qzaqccwrmva4o1n',
            expands: <String>[
              'self_rel_many.self_rel_many.self_rel_many.self_rel_many.self_rel_many.self_rel_many.self_rel_many.self_rel_many.self_rel_many.self_rel_many.self_rel_many.self_rel_many',
            ],
            fetch: 'app',
            expectNonemptyExpandProps: 6,
            expectExpandFailures: 0,
          ),
          (
            testName: 'simple indirect expand via single relation field (deprecated syntax)',
            collectionIdOrName: 'demo3',
            recordId: 'lcl9d87w22ml6jy',
            expands: <String>['demo4(rel_one_no_cascade_required)'],
            fetch: 'app',
            expectNonemptyExpandProps: 1,
            expectExpandFailures: 0,
          ),
          (
            testName: 'simple indirect expand via single relation field',
            collectionIdOrName: 'demo3',
            recordId: 'lcl9d87w22ml6jy',
            expands: <String>['demo4_via_rel_one_no_cascade_required'],
            fetch: 'app',
            expectNonemptyExpandProps: 1,
            expectExpandFailures: 0,
          ),
          (
            testName: 'nested indirect expand via single relation field',
            collectionIdOrName: 'demo3',
            recordId: 'lcl9d87w22ml6jy',
            expands: <String>[
              'demo4(rel_one_no_cascade_required).self_rel_many.self_rel_many.self_rel_one',
            ],
            fetch: 'app',
            expectNonemptyExpandProps: 5,
            expectExpandFailures: 0,
          ),
          (
            testName: 'nested indirect expand via single relation field',
            collectionIdOrName: 'demo3',
            recordId: 'lcl9d87w22ml6jy',
            expands: <String>[
              'demo4_via_rel_many_no_cascade_required.self_rel_many.rel_many_no_cascade_required.demo4_via_rel_many_no_cascade_required',
            ],
            fetch: 'app',
            expectNonemptyExpandProps: 7,
            expectExpandFailures: 0,
          ),
        ];

    for (final ({
          String testName,
          String collectionIdOrName,
          String recordId,
          List<String> expands,
          String fetch,
          int expectNonemptyExpandProps,
          int expectExpandFailures,
        })
        s
        in scenarios) {
      test(s.testName, () async {
        final Record record = app.findRecordById(
          s.collectionIdOrName,
          s.recordId,
        );
        final Map<String, Object> failed = await app.expandRecord(
          record,
          s.expands,
          _fetchFunc(app, s.fetch),
        );

        expect(
          failed.length,
          s.expectExpandFailures,
          reason:
              'Expected ${s.expectExpandFailures} failures, got ${failed.length}\n$failed',
        );

        final String encodedStr = deterministicJson(record);
        final int totalNonemptyExpands = _nonemptyExpandProps(
          record,
          encodedStr,
        );

        expect(
          totalNonemptyExpands,
          s.expectNonemptyExpandProps,
          reason:
              'Expected ${s.expectNonemptyExpandProps} expand props, got $totalNonemptyExpands\n$encodedStr',
        );
      });
    }
  });

  test('BackRelationExpandSingeVsArrayResult', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final Record record = app.findRecordById('demo3', '7nwo8tuiatetxdm');

    // non-unique indirect expand
    {
      final Map<String, Object> errs = await app.expandRecord(record, <String>[
        'demo4_via_rel_one_cascade',
      ]);
      expect(errs, isEmpty, reason: '$errs');

      final Object? expand = record.expand()['demo4_via_rel_one_cascade'];
      expect(
        expand,
        isA<List<Record>>(),
        reason: 'Expected the expanded result to be a slice, got $expand',
      );
    }

    // unique indirect expand
    {
      // mock a unique constraint for the rel_one_cascade field
      // ---
      final Collection demo4 = app.findCollectionByNameOrId('demo4');

      demo4.indexes.add(
        'create unique index idx_unique_expand on demo4 (rel_one_cascade)',
      );

      await app.save(demo4);
      // ---

      final Map<String, Object> errs = await app.expandRecord(record, <String>[
        'demo4_via_rel_one_cascade',
      ]);
      expect(errs, isEmpty, reason: '$errs');

      final Object? expand = record.expand()['demo4_via_rel_one_cascade'];
      expect(
        expand,
        isA<Record>(),
        reason:
            'Expected the expanded result to be a single model, got $expand',
      );
    }
  });

  test('ExpandRecordsQuerySkipDuplicatedIds', () async {
    final TestApp app = await IOOverrides.runZoned(
      () => newTestAppWithConfig(const BaseAppConfig(dataDir: '', isDev: true)),
      stdout: _CapturedStdout.new,
    );
    addTearDown(app.cleanup);

    // fetch records that are known to have at least 1 common relation between them
    final List<Record> records = app.findRecordsByIds('demo1', <String>[
      '84nmscqy84lsi1t',
      'al1h9ijdeojtsjy',
    ]);

    // log selects (the dev mode prints the executed statements)
    final _CapturedStdout out = _CapturedStdout();

    // expand
    final Map<String, Object> failed = await IOOverrides.runZoned(
      () async => app.expandRecords(records, <String>['rel_many']),
      stdout: () => out,
    );
    expect(failed, isEmpty, reason: 'Expected no expand errors, got $failed');

    final List<String> concurrentQueries = <String>[
      for (final String line in out.buffer.toString().split('\n'))
        if (line.isNotEmpty)
          line
              .replaceAll(RegExp(r'\x1b\[\d+m'), '')
              .replaceFirst(RegExp(r'^\[[\d.]+ms\] '), ''),
    ];

    expect(
      concurrentQueries.length,
      1,
      reason:
          'Expected exactly 1 expand query, got ${concurrentQueries.length}:\n$concurrentQueries',
    );

    // "oap640cot4yru2s" is used in both relations but must exists only once
    const String expected =
        "SELECT `users`.* FROM `users` WHERE `users`.`id` IN ('oap640cot4yru2s', 'bgs820n361vj1qd', '4q1xlclmfloku33')";
    expect(concurrentQueries[0], expected);
  });
}
