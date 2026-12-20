// Ported from: core/db_table_test.go
//
// Dart: Go reads the executed SQL from `QueryLogFunc`/`ExecLogFunc` of the dbx.DB. The Dart builders have no such
// hook, so TestVacuum and TestAuxVacuum start the app in dev mode, where every executed statement is printed to
// stdout (`_printQuery` in core/base.dart), and capture that output with IOOverrides.
import 'dart:convert';
import 'dart:io';

import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/record_model_superusers.dart';
import 'package:test/test.dart';

import '../support/request.dart';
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

/// The executed statements as printed by the dev mode (without the color codes and the time prefix).
List<String> _calledQueries(String out) => <String>[
  for (final String line in const LineSplitter().convert(out))
    line
        .replaceAll(RegExp(r'\x1b\[\d+m'), '')
        .replaceFirst(RegExp(r'^\[[\d.]+ms\] '), ''),
];

/// The Go marshaling of the []TableInfoRow (the sql.NullString fields are objects).
String _marshalTableInfo(List<TableInfoRow> rows) => jsonEncode(
  rows.isEmpty
      ? null
      : <Map<String, Object?>>[
          for (final TableInfoRow r in rows)
            <String, Object?>{
              'PK': r.pk,
              'Index': r.index,
              'Name': r.name,
              'Type': r.type,
              'NotNull': r.notNull,
              'DefaultValue': <String, Object?>{
                'String': r.defaultValue ?? '',
                'Valid': r.defaultValue != null,
              },
            },
        ],
);

void main() {
  group('HasTable', () {
    late TestApp app;
    setUpAll(() async => app = await newTestApp());
    tearDownAll(() => app.cleanup());

    final List<({String tableName, bool expected})> scenarios =
        <({String tableName, bool expected})>[
          (tableName: '', expected: false),
          (tableName: 'test', expected: false),
          (tableName: collectionNameSuperusers, expected: true),
          (tableName: 'demo3', expected: true),
          (
            tableName: 'DEMO3',
            expected: true,
          ), // table names are case insensitives by default
          (tableName: 'view1', expected: true), // view
        ];

    for (final ({String tableName, bool expected}) s in scenarios) {
      test(s.tableName, () {
        expect(app.hasTable(s.tableName), s.expected);
      });
    }
  });

  group('AuxHasTable', () {
    late TestApp app;
    setUpAll(() async => app = await newTestApp());
    tearDownAll(() => app.cleanup());

    final List<({String tableName, bool expected})> scenarios =
        <({String tableName, bool expected})>[
          (tableName: '', expected: false),
          (tableName: 'test', expected: false),
          (
            tableName: '_lOGS',
            expected: true,
          ), // table names are case insensitives by default
        ];

    for (final ({String tableName, bool expected}) s in scenarios) {
      test(s.tableName, () {
        expect(app.auxHasTable(s.tableName), s.expected);
      });
    }
  });

  group('TableColumns', () {
    late TestApp app;
    setUpAll(() async => app = await newTestApp());
    tearDownAll(() => app.cleanup());

    final List<({String tableName, List<String> expected})> scenarios =
        <({String tableName, List<String> expected})>[
          (tableName: '', expected: <String>[]),
          (
            tableName: '_params',
            expected: <String>['id', 'value', 'created', 'updated'],
          ),
        ];

    for (int i = 0; i < scenarios.length; i++) {
      final ({String tableName, List<String> expected}) s = scenarios[i];
      test('${i}_${s.tableName}', () {
        final List<String> columns = app.tableColumns(s.tableName);

        expect(
          columns.length,
          s.expected.length,
          reason: 'Expected columns ${s.expected}, got $columns',
        );

        for (final String c in columns) {
          expect(s.expected, contains(c), reason: "Didn't expect column $c");
        }
      });
    }
  });

  group('TableInfo', () {
    late TestApp app;
    setUpAll(() async => app = await newTestApp());
    tearDownAll(() => app.cleanup());

    final List<({String tableName, String expected})> scenarios =
        <({String tableName, String expected})>[
          (tableName: '', expected: 'null'),
          (tableName: 'missing', expected: 'null'),
          (
            tableName: '_params',
            expected: r'''[{"PK":0,"Index":0,"Name":"created","Type":"TEXT","NotNull":true,"DefaultValue":{"String":"''","Valid":true}},{"PK":1,"Index":1,"Name":"id","Type":"TEXT","NotNull":true,"DefaultValue":{"String":"'r'||lower(hex(randomblob(7)))","Valid":true}},{"PK":0,"Index":2,"Name":"updated","Type":"TEXT","NotNull":true,"DefaultValue":{"String":"''","Valid":true}},{"PK":0,"Index":3,"Name":"value","Type":"JSON","NotNull":false,"DefaultValue":{"String":"NULL","Valid":true}}]''',
          ),
        ];

    for (int i = 0; i < scenarios.length; i++) {
      final ({String tableName, String expected}) s = scenarios[i];
      test('${i}_${s.tableName}', () {
        List<TableInfoRow> rows = <TableInfoRow>[];
        try {
          rows = app.tableInfo(s.tableName);
        } on Object {
          // the Go test ignores the error (the rows are nil)
        }

        expect(_marshalTableInfo(rows), s.expected);
      });
    }
  });

  group('TableIndexes', () {
    late TestApp app;
    setUpAll(() async => app = await newTestApp());
    tearDownAll(() => app.cleanup());

    final List<({String tableName, List<String> expected})> scenarios =
        <({String tableName, List<String> expected})>[
          (tableName: '', expected: <String>[]),
          (tableName: 'missing', expected: <String>[]),
          (
            tableName: collectionNameSuperusers,
            expected: <String>[
              'idx_email__pbc_3323866339',
              'idx_tokenKey__pbc_3323866339',
            ],
          ),
        ];

    for (int i = 0; i < scenarios.length; i++) {
      final ({String tableName, List<String> expected}) s = scenarios[i];
      test('${i}_${s.tableName}', () {
        final Map<String, String> indexes = app.tableIndexes(s.tableName);

        expect(
          indexes.length,
          s.expected.length,
          reason:
              'Expected ${s.expected.length} indexes, got ${indexes.length}\n$indexes',
        );

        for (final String name in s.expected) {
          final String? v = indexes[name];
          expect(
            v == null || v == '',
            isFalse,
            reason: 'Expected non-empty index "$name" in \n$indexes',
          );
        }
      });
    }
  });

  group('DeleteTable', () {
    late TestApp app;
    setUpAll(() async => app = await newTestApp());
    tearDownAll(() => app.cleanup());

    final List<({String tableName, bool expectError})> scenarios =
        <({String tableName, bool expectError})>[
          (tableName: '', expectError: true),
          (tableName: 'test', expectError: false), // missing tables are ignored
          (tableName: '_admins', expectError: false),
          (tableName: 'demo3', expectError: false),
        ];

    for (int i = 0; i < scenarios.length; i++) {
      final ({String tableName, bool expectError}) s = scenarios[i];
      test('${i}_${s.tableName}', () async {
        final Object? err = await errOf(() => app.deleteTable(s.tableName));

        expect(
          err != null,
          s.expectError,
          reason: 'Expected hasErr ${s.expectError}, got ${err != null}',
        );
      });
    }
  });

  test('Vacuum', () async {
    final TestApp app = await IOOverrides.runZoned(
      () => newTestAppWithConfig(const BaseAppConfig(dataDir: '', isDev: true)),
      stdout: _CapturedStdout.new,
    );
    addTearDown(app.cleanup);

    final _CapturedStdout out = _CapturedStdout();
    await IOOverrides.runZoned(() => app.vacuum(), stdout: () => out);

    final List<String> calledQueries = _calledQueries(out.buffer.toString());

    expect(
      calledQueries.length,
      1,
      reason: 'Expected 1 query, got ${calledQueries.length}',
    );
    expect(calledQueries[0], 'VACUUM');
  });

  test('AuxVacuum', () async {
    final TestApp app = await IOOverrides.runZoned(
      () => newTestAppWithConfig(const BaseAppConfig(dataDir: '', isDev: true)),
      stdout: _CapturedStdout.new,
    );
    addTearDown(app.cleanup);

    final _CapturedStdout out = _CapturedStdout();
    await IOOverrides.runZoned(() => app.auxVacuum(), stdout: () => out);

    final List<String> calledQueries = _calledQueries(out.buffer.toString());

    expect(
      calledQueries.length,
      1,
      reason: 'Expected 1 query, got ${calledQueries.length}',
    );
    expect(calledQueries[0], 'VACUUM');
  });
}
