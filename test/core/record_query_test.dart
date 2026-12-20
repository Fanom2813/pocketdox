// Partial port of: core/record_query_test.go (missing: the "record proxy" and "custom struct" scenarios of
// TestRecordQueryOne and TestRecordQueryAll)
//
// Dart has no reflection, so a record query always gives records (SelectQuery.records / .record); the Go scenarios
// that scan into proxy or custom structs have no counterpart.
//   - A nil filter / expression of a Go variadic list is a no-op filter here (the Dart lists are not nullable).
//   - recordQuery() throws for an unknown collection immediately (see the note of recordQuery in core/record_query.dart).
import 'dart:convert';

import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/core/record_model_superusers.dart';
import 'package:pocketdox/src/core/event_request.dart';
import 'package:pocketdox/src/core/field.dart';
import 'package:pocketdox/src/core/record_tokens.dart';
import 'package:pocketdox/src/tools/dbutils/index.dart';
import 'package:pocketdox/src/tools/dbx/dbx.dart';
import 'package:test/test.dart';

import '../support/deterministic_json.dart';
import '../support/request.dart';
import '../support/test_app.dart';

void _noop(SelectQuery q) {}

void main() {
  group('RecordQueryWithDifferentCollectionValues', () {
    late TestApp app;
    late Collection collection;
    setUpAll(() async {
      app = await newTestApp();
      collection = app.findCollectionByNameOrId('demo1');
    });
    tearDownAll(() => app.cleanup());

    final List<
      ({
        String name,
        Object? Function() collection,
        int expectedTotal,
        bool expectError,
      })
    >
    scenarios =
        <
          ({
            String name,
            Object? Function() collection,
            int expectedTotal,
            bool expectError,
          })
        >[
          (
            name: 'with nil value',
            collection: () => null,
            expectedTotal: 0,
            expectError: true,
          ),
          (
            name: 'with invalid or missing collection id/name',
            collection: () => 'missing',
            expectedTotal: 0,
            expectError: true,
          ),
          (
            name: 'with pointer model',
            collection: () => collection,
            expectedTotal: 3,
            expectError: false,
          ),
          // Go also passes the Collection by value, there is no such distinction here
          (
            name: 'with value model',
            collection: () => collection,
            expectedTotal: 3,
            expectError: false,
          ),
          (
            name: 'with name',
            collection: () => 'demo1',
            expectedTotal: 3,
            expectError: false,
          ),
          (
            name: 'with id',
            collection: () => 'wsmn24bux7wo113',
            expectedTotal: 3,
            expectError: false,
          ),
        ];

    for (final ({
          String name,
          Object? Function() collection,
          int expectedTotal,
          bool expectError,
        })
        s
        in scenarios) {
      test(s.name, () async {
        List<Record> records = <Record>[];
        final Object? err = await errOf(() {
          final Object? c = s.collection();
          records = app
              .recordQuery(c)
              .records(app.findCollectionByNameOrId('demo1'));
        });

        final bool hasErr = err != null;
        expect(
          hasErr,
          s.expectError,
          reason: 'Expected hasError ${s.expectError}, got $hasErr',
        );

        expect(
          records.length,
          s.expectedTotal,
          reason: 'Expected ${s.expectedTotal} records, got ${records.length}',
        );
      });
    }
  });

  group('RecordQueryOne', () {
    late TestApp app;
    setUpAll(() async => app = await newTestApp());
    tearDownAll(() => app.cleanup());

    test('record model', () {
      const String recordId = '84nmscqy84lsi1t';
      final Collection collection = app.findCollectionByNameOrId('demo1');

      final Record model = app
          .recordQuery(collection)
          .andWhere(hashExp(<String, Object?>{'id': recordId}))
          .record(collection);

      final String rawStr = deterministicJson(model);

      expect(
        rawStr,
        contains('"id":${jsonEncode(recordId)}'),
        reason: 'Missing id "$recordId" in\n$rawStr',
      );
    });
  });

  group('RecordQueryAll', () {
    late TestApp app;
    setUpAll(() async => app = await newTestApp());
    tearDownAll(() => app.cleanup());

    test('slice of Record models', () {
      const List<String> recordIds = <String>[
        '84nmscqy84lsi1t',
        'al1h9ijdeojtsjy',
      ];
      final Collection collection = app.findCollectionByNameOrId('demo1');

      final List<Record> result = app
          .recordQuery(collection)
          .andWhere(hashExp(<String, Object?>{'id': recordIds}))
          .records(collection);

      final String rawStr = deterministicJson(result);

      final List<Object?> sliceOfMaps = jsonDecode(rawStr) as List<Object?>;

      expect(
        sliceOfMaps.length,
        recordIds.length,
        reason: 'Expected ${recordIds.length} items, got ${sliceOfMaps.length}',
      );

      for (final String id in recordIds) {
        expect(
          rawStr,
          contains('"id":${jsonEncode(id)}'),
          reason: 'Missing id "$id" in\n$rawStr',
        );
      }
    });
  });

  group('FindRecordById', () {
    late TestApp app;
    setUpAll(() async => app = await newTestApp());
    tearDownAll(() => app.cleanup());

    final List<
      ({
        String collectionIdOrName,
        String id,
        List<QueryFilter> filters,
        bool expectError,
      })
    >
    scenarios =
        <
          ({
            String collectionIdOrName,
            String id,
            List<QueryFilter> filters,
            bool expectError,
          })
        >[
          (
            collectionIdOrName: 'demo2',
            id: 'missing',
            filters: <QueryFilter>[],
            expectError: true,
          ),
          (
            collectionIdOrName: 'missing',
            id: '0yxhwia2amd8gec',
            filters: <QueryFilter>[],
            expectError: true,
          ),
          (
            collectionIdOrName: 'demo2',
            id: '0yxhwia2amd8gec',
            filters: <QueryFilter>[],
            expectError: false,
          ),
          (
            collectionIdOrName: 'demo2',
            id: '0yxhwia2amd8gec',
            filters: <QueryFilter>[],
            expectError: false,
          ),
          // []func{nil, nil}
          (
            collectionIdOrName: 'demo2',
            id: '0yxhwia2amd8gec',
            filters: <QueryFilter>[_noop, _noop],
            expectError: false,
          ),
          (
            collectionIdOrName: 'demo2',
            id: '0yxhwia2amd8gec',
            filters: <QueryFilter>[_noop, (SelectQuery q) {}],
            expectError: false,
          ),
          (
            collectionIdOrName: 'demo2',
            id: '0yxhwia2amd8gec',
            filters: <QueryFilter>[
              (SelectQuery q) =>
                  q.andWhere(hashExp(<String, Object?>{'title': 'missing'})),
            ],
            expectError: true,
          ),
          (
            collectionIdOrName: 'demo2',
            id: '0yxhwia2amd8gec',
            filters: <QueryFilter>[
              (SelectQuery q) => throw Exception('test error'),
            ],
            expectError: true,
          ),
          (
            collectionIdOrName: 'demo2',
            id: '0yxhwia2amd8gec',
            filters: <QueryFilter>[
              (SelectQuery q) =>
                  q.andWhere(hashExp(<String, Object?>{'title': 'test3'})),
            ],
            expectError: false,
          ),
          (
            collectionIdOrName: 'demo2',
            id: '0yxhwia2amd8gec',
            filters: <QueryFilter>[
              (SelectQuery q) =>
                  q.andWhere(hashExp(<String, Object?>{'title': 'test3'})),
              _noop,
            ],
            expectError: false,
          ),
          (
            collectionIdOrName: 'demo2',
            id: '0yxhwia2amd8gec',
            filters: <QueryFilter>[
              (SelectQuery q) =>
                  q.andWhere(hashExp(<String, Object?>{'title': 'test3'})),
              (SelectQuery q) =>
                  q.andWhere(hashExp(<String, Object?>{'active': false})),
            ],
            expectError: true,
          ),
          (
            collectionIdOrName: 'sz5l5z67tg7gku0',
            id: '0yxhwia2amd8gec',
            filters: <QueryFilter>[
              (SelectQuery q) =>
                  q.andWhere(hashExp(<String, Object?>{'title': 'test3'})),
              (SelectQuery q) =>
                  q.andWhere(hashExp(<String, Object?>{'active': true})),
            ],
            expectError: false,
          ),
        ];

    for (int i = 0; i < scenarios.length; i++) {
      final ({
        String collectionIdOrName,
        String id,
        List<QueryFilter> filters,
        bool expectError,
      })
      s = scenarios[i];
      test(
        '${i}_${s.collectionIdOrName}_${s.id}_${s.filters.length}',
        () async {
          Record? record;
          final Object? err = await errOf(
            () => record = app.findRecordById(
              s.collectionIdOrName,
              s.id,
              s.filters,
            ),
          );

          final bool hasErr = err != null;
          expect(
            hasErr,
            s.expectError,
            reason:
                'Expected hasErr to be ${s.expectError}, got $hasErr ($err)',
          );

          if (record != null) {
            expect(
              record!.id,
              s.id,
              reason: 'Expected record with id ${s.id}, got ${record!.id}',
            );
          }
        },
      );
    }
  });

  group('FindRecordsByIds', () {
    late TestApp app;
    setUpAll(() async => app = await newTestApp());
    tearDownAll(() => app.cleanup());

    final List<
      ({
        String collectionIdOrName,
        List<String> ids,
        List<QueryFilter> filters,
        int expectTotal,
        bool expectError,
      })
    >
    scenarios =
        <
          ({
            String collectionIdOrName,
            List<String> ids,
            List<QueryFilter> filters,
            int expectTotal,
            bool expectError,
          })
        >[
          (
            collectionIdOrName: 'demo2',
            ids: <String>[],
            filters: <QueryFilter>[],
            expectTotal: 0,
            expectError: false,
          ),
          (
            collectionIdOrName: 'demo2',
            ids: <String>[''],
            filters: <QueryFilter>[],
            expectTotal: 0,
            expectError: false,
          ),
          (
            collectionIdOrName: 'demo2',
            ids: <String>['missing'],
            filters: <QueryFilter>[],
            expectTotal: 0,
            expectError: false,
          ),
          (
            collectionIdOrName: 'missing',
            ids: <String>['0yxhwia2amd8gec'],
            filters: <QueryFilter>[],
            expectTotal: 0,
            expectError: true,
          ),
          (
            collectionIdOrName: 'demo2',
            ids: <String>['0yxhwia2amd8gec'],
            filters: <QueryFilter>[],
            expectTotal: 1,
            expectError: false,
          ),
          (
            collectionIdOrName: 'sz5l5z67tg7gku0',
            ids: <String>['0yxhwia2amd8gec'],
            filters: <QueryFilter>[],
            expectTotal: 1,
            expectError: false,
          ),
          (
            collectionIdOrName: 'demo2',
            ids: <String>['0yxhwia2amd8gec', 'llvuca81nly1qls'],
            filters: <QueryFilter>[],
            expectTotal: 2,
            expectError: false,
          ),
          (
            collectionIdOrName: 'demo2',
            ids: <String>['0yxhwia2amd8gec', 'llvuca81nly1qls'],
            filters: <QueryFilter>[],
            expectTotal: 2,
            expectError: false,
          ),
          // []func{nil, nil}
          (
            collectionIdOrName: 'demo2',
            ids: <String>['0yxhwia2amd8gec', 'llvuca81nly1qls'],
            filters: <QueryFilter>[_noop, _noop],
            expectTotal: 2,
            expectError: false,
          ),
          (
            collectionIdOrName: 'demo2',
            ids: <String>['0yxhwia2amd8gec', 'llvuca81nly1qls'],
            filters: <QueryFilter>[_noop], // empty filter
            expectTotal: 2,
            expectError: false,
          ),
          (
            collectionIdOrName: 'demo2',
            ids: <String>['0yxhwia2amd8gec', 'llvuca81nly1qls'],
            filters: <QueryFilter>[
              _noop, // empty filter
              (SelectQuery q) => throw Exception('test error'),
            ],
            expectTotal: 0,
            expectError: true,
          ),
          (
            collectionIdOrName: 'demo2',
            ids: <String>['0yxhwia2amd8gec', 'llvuca81nly1qls'],
            filters: <QueryFilter>[
              (SelectQuery q) =>
                  q.andWhere(hashExp(<String, Object?>{'active': true})),
              _noop,
            ],
            expectTotal: 1,
            expectError: false,
          ),
          (
            collectionIdOrName: 'sz5l5z67tg7gku0',
            ids: <String>['0yxhwia2amd8gec', 'llvuca81nly1qls'],
            filters: <QueryFilter>[
              (SelectQuery q) =>
                  q.andWhere(hashExp(<String, Object?>{'active': true})),
              (SelectQuery q) =>
                  q.andWhere(not(hashExp(<String, Object?>{'title': ''}))),
            ],
            expectTotal: 1,
            expectError: false,
          ),
        ];

    for (int i = 0; i < scenarios.length; i++) {
      final ({
        String collectionIdOrName,
        List<String> ids,
        List<QueryFilter> filters,
        int expectTotal,
        bool expectError,
      })
      s = scenarios[i];
      test(
        '${i}_${s.collectionIdOrName}_${s.ids}_${s.filters.length}',
        () async {
          List<Record> records = <Record>[];
          final Object? err = await errOf(
            () => records = app.findRecordsByIds(
              s.collectionIdOrName,
              s.ids,
              s.filters,
            ),
          );

          final bool hasErr = err != null;
          expect(
            hasErr,
            s.expectError,
            reason:
                'Expected hasErr to be ${s.expectError}, got $hasErr ($err)',
          );

          expect(
            records.length,
            s.expectTotal,
            reason: 'Expected ${s.expectTotal} records, got ${records.length}',
          );

          for (final Record r in records) {
            expect(
              s.ids,
              contains(r.id),
              reason: "Couldn't find id ${r.id} in ${s.ids}",
            );
          }
        },
      );
    }
  });

  group('FindAllRecords', () {
    late TestApp app;
    setUpAll(() async => app = await newTestApp());
    tearDownAll(() => app.cleanup());

    final List<
      ({
        String collectionIdOrName,
        List<Expression?> expressions,
        List<String> expectIds,
        bool expectError,
      })
    >
    scenarios =
        <
          ({
            String collectionIdOrName,
            List<Expression?> expressions,
            List<String> expectIds,
            bool expectError,
          })
        >[
          (
            collectionIdOrName: 'missing',
            expressions: <Expression?>[],
            expectIds: <String>[],
            expectError: true,
          ),
          (
            collectionIdOrName: 'demo2',
            expressions: <Expression?>[],
            expectIds: <String>[
              'achvryl401bhse3',
              'llvuca81nly1qls',
              '0yxhwia2amd8gec',
            ],
            expectError: false,
          ),
          (
            collectionIdOrName: 'demo2',
            expressions: <Expression?>[
              null,
              hashExp(<String, Object?>{'id': '123'}),
            ],
            expectIds: <String>[],
            expectError: false,
          ),
          (
            collectionIdOrName: 'sz5l5z67tg7gku0',
            expressions: <Expression?>[
              like('title', <String>['test']).match(true, true),
              hashExp(<String, Object?>{'active': true}),
            ],
            expectIds: <String>['achvryl401bhse3', '0yxhwia2amd8gec'],
            expectError: false,
          ),
        ];

    for (int i = 0; i < scenarios.length; i++) {
      final ({
        String collectionIdOrName,
        List<Expression?> expressions,
        List<String> expectIds,
        bool expectError,
      })
      s = scenarios[i];
      test('${i}_${s.collectionIdOrName}', () async {
        List<Record> records = <Record>[];
        final Object? err = await errOf(
          () =>
              records = app.findAllRecords(s.collectionIdOrName, s.expressions),
        );

        final bool hasErr = err != null;
        expect(
          hasErr,
          s.expectError,
          reason: 'Expected hasErr to be ${s.expectError}, got $hasErr ($err)',
        );

        expect(
          records.length,
          s.expectIds.length,
          reason:
              'Expected ${s.expectIds.length} records, got ${records.length}',
        );

        for (final Record r in records) {
          expect(
            s.expectIds,
            contains(r.id),
            reason: "Couldn't find id ${r.id} in ${s.expectIds}",
          );
        }
      });
    }
  });

  group('FindFirstRecordByData', () {
    late TestApp app;
    setUpAll(() async => app = await newTestApp());
    tearDownAll(() => app.cleanup());

    final List<
      ({
        String collectionIdOrName,
        String key,
        Object? value,
        String expectId,
        bool expectError,
      })
    >
    scenarios =
        <
          ({
            String collectionIdOrName,
            String key,
            Object? value,
            String expectId,
            bool expectError,
          })
        >[
          (
            collectionIdOrName: 'missing',
            key: 'id',
            value: 'llvuca81nly1qls',
            expectId: 'llvuca81nly1qls',
            expectError: true,
          ),
          (
            collectionIdOrName: 'demo2',
            key: '',
            value: 'llvuca81nly1qls',
            expectId: '',
            expectError: true,
          ),
          (
            collectionIdOrName: 'demo2',
            key: 'invalid_or_missing',
            value: 'llvuca81nly1qls',
            expectId: '',
            expectError: true,
          ),
          (
            collectionIdOrName: 'demo2',
            key: 'id',
            value: 'invalid',
            expectId: '',
            expectError: true,
          ),
          (
            collectionIdOrName: 'demo2',
            key: 'id',
            value: 'llvuca81nly1qls',
            expectId: 'llvuca81nly1qls',
            expectError: false,
          ),
          (
            collectionIdOrName: 'sz5l5z67tg7gku0',
            key: 'title',
            value: 'test3',
            expectId: '0yxhwia2amd8gec',
            expectError: false,
          ),
        ];

    for (int i = 0; i < scenarios.length; i++) {
      final ({
        String collectionIdOrName,
        String key,
        Object? value,
        String expectId,
        bool expectError,
      })
      s = scenarios[i];
      test('${i}_${s.collectionIdOrName}_${s.key}_${s.value}', () async {
        Record? record;
        final Object? err = await errOf(
          () => record = app.findFirstRecordByData(
            s.collectionIdOrName,
            s.key,
            s.value,
          ),
        );

        final bool hasErr = err != null;
        expect(
          hasErr,
          s.expectError,
          reason: 'Expected hasErr to be ${s.expectError}, got $hasErr ($err)',
        );

        if (!s.expectError) {
          expect(
            record!.id,
            s.expectId,
            reason: 'Expected record with id ${s.expectId}, got ${record!.id}',
          );
        }
      });
    }
  });

  group('FindRecordsByFilter', () {
    late TestApp app;
    setUpAll(() async => app = await newTestApp());
    tearDownAll(() => app.cleanup());

    final List<
      ({
        String name,
        String collectionIdOrName,
        String filter,
        String sort,
        int limit,
        int offset,
        List<Params> params,
        bool expectError,
        List<String> expectRecordIds,
      })
    >
    scenarios =
        <
          ({
            String name,
            String collectionIdOrName,
            String filter,
            String sort,
            int limit,
            int offset,
            List<Params> params,
            bool expectError,
            List<String> expectRecordIds,
          })
        >[
          (
            name: 'missing collection',
            collectionIdOrName: 'missing',
            filter: "id != ''",
            sort: '',
            limit: 0,
            offset: 0,
            params: <Params>[],
            expectError: true,
            expectRecordIds: <String>[],
          ),
          (
            name: 'invalid filter',
            collectionIdOrName: 'demo2',
            filter: 'someMissingField > 1',
            sort: '',
            limit: 0,
            offset: 0,
            params: <Params>[],
            expectError: true,
            expectRecordIds: <String>[],
          ),
          (
            name: 'empty filter',
            collectionIdOrName: 'demo2',
            filter: '',
            sort: '',
            limit: 0,
            offset: 0,
            params: <Params>[],
            expectError: false,
            expectRecordIds: <String>[
              'llvuca81nly1qls',
              'achvryl401bhse3',
              '0yxhwia2amd8gec',
            ],
          ),
          (
            name: 'simple filter',
            collectionIdOrName: 'demo2',
            filter: "id != ''",
            sort: '',
            limit: 0,
            offset: 0,
            params: <Params>[],
            expectError: false,
            expectRecordIds: <String>[
              'llvuca81nly1qls',
              'achvryl401bhse3',
              '0yxhwia2amd8gec',
            ],
          ),
          (
            name: 'multi-condition filter with sort',
            collectionIdOrName: 'demo2',
            filter: "id != '' && active=true",
            sort: '-created,title',
            limit: -1, // should behave the same as 0
            offset: 0,
            params: <Params>[],
            expectError: false,
            expectRecordIds: <String>['0yxhwia2amd8gec', 'achvryl401bhse3'],
          ),
          (
            name: 'with limit and offset',
            collectionIdOrName: 'sz5l5z67tg7gku0',
            filter: "id != ''",
            sort: 'title',
            limit: 2,
            offset: 1,
            params: <Params>[],
            expectError: false,
            expectRecordIds: <String>['achvryl401bhse3', '0yxhwia2amd8gec'],
          ),
          (
            name: 'with placeholder params',
            collectionIdOrName: 'demo2',
            filter: 'active = {:active}',
            sort: '',
            limit: 10,
            offset: 0,
            params: <Params>[
              <String, Object?>{'active': false},
            ],
            expectError: false,
            expectRecordIds: <String>['llvuca81nly1qls'],
          ),
          (
            name: 'with json filter and sort',
            collectionIdOrName: 'demo4',
            filter: "json_object != null && json_object.a.b = 'test'",
            sort: '-json_object.a',
            limit: 10,
            offset: 0,
            params: <Params>[
              <String, Object?>{'active': false},
            ],
            expectError: false,
            expectRecordIds: <String>['i9naidtvr6qsgb4'],
          ),
        ];

    for (final ({
          String name,
          String collectionIdOrName,
          String filter,
          String sort,
          int limit,
          int offset,
          List<Params> params,
          bool expectError,
          List<String> expectRecordIds,
        })
        s
        in scenarios) {
      test(s.name, () async {
        List<Record> records = <Record>[];
        final Object? err = await errOf(
          () => records = app.findRecordsByFilter(
            s.collectionIdOrName,
            s.filter,
            s.sort,
            s.limit,
            s.offset,
            s.params,
          ),
        );

        final bool hasErr = err != null;
        expect(
          hasErr,
          s.expectError,
          reason: 'Expected hasErr to be ${s.expectError}, got $hasErr ($err)',
        );

        if (hasErr) return;

        expect(
          records.length,
          s.expectRecordIds.length,
          reason:
              'Expected ${s.expectRecordIds.length} records, got ${records.length}',
        );

        for (int i = 0; i < s.expectRecordIds.length; i++) {
          expect(
            records[i].id,
            s.expectRecordIds[i],
            reason:
                'Expected record with id "${s.expectRecordIds[i]}", got "${records[i].id}" at index $i',
          );
        }
      });
    }
  });

  group('FindFirstRecordByFilter', () {
    late TestApp app;
    setUpAll(() async => app = await newTestApp());
    tearDownAll(() => app.cleanup());

    final List<
      ({
        String name,
        String collectionIdOrName,
        String filter,
        List<Params> params,
        bool expectError,
        String expectRecordId,
      })
    >
    scenarios =
        <
          ({
            String name,
            String collectionIdOrName,
            String filter,
            List<Params> params,
            bool expectError,
            String expectRecordId,
          })
        >[
          (
            name: 'missing collection',
            collectionIdOrName: 'missing',
            filter: "id != ''",
            params: <Params>[],
            expectError: true,
            expectRecordId: '',
          ),
          (
            name: 'invalid filter',
            collectionIdOrName: 'demo2',
            filter: 'someMissingField > 1',
            params: <Params>[],
            expectError: true,
            expectRecordId: '',
          ),
          (
            name: 'empty filter',
            collectionIdOrName: 'demo2',
            filter: '',
            params: <Params>[],
            expectError: false,
            expectRecordId: 'llvuca81nly1qls',
          ),
          (
            name: 'valid filter but no matches',
            collectionIdOrName: 'demo2',
            filter: "id = 'test'",
            params: <Params>[],
            expectError: true,
            expectRecordId: '',
          ),
          (
            name: 'valid filter and multiple matches',
            collectionIdOrName: 'sz5l5z67tg7gku0',
            filter: "id != ''",
            params: <Params>[],
            expectError: false,
            expectRecordId: 'llvuca81nly1qls',
          ),
          (
            name: 'with placeholder params',
            collectionIdOrName: 'demo2',
            filter: 'active = {:active}',
            params: <Params>[
              <String, Object?>{'active': false},
            ],
            expectError: false,
            expectRecordId: 'llvuca81nly1qls',
          ),
        ];

    for (final ({
          String name,
          String collectionIdOrName,
          String filter,
          List<Params> params,
          bool expectError,
          String expectRecordId,
        })
        s
        in scenarios) {
      test(s.name, () async {
        Record? record;
        final Object? err = await errOf(
          () => record = app.findFirstRecordByFilter(
            s.collectionIdOrName,
            s.filter,
            s.params,
          ),
        );

        final bool hasErr = err != null;
        expect(
          hasErr,
          s.expectError,
          reason: 'Expected hasErr to be ${s.expectError}, got $hasErr ($err)',
        );

        if (hasErr) return;

        expect(
          record!.id,
          s.expectRecordId,
          reason:
              'Expected record with id "${s.expectRecordId}", got "${record!.id}"',
        );
      });
    }
  });

  group('CountRecords', () {
    late TestApp app;
    setUpAll(() async => app = await newTestApp());
    tearDownAll(() => app.cleanup());

    final List<
      ({
        String name,
        String collectionIdOrName,
        List<Expression?> expressions,
        int expectTotal,
        bool expectError,
      })
    >
    scenarios =
        <
          ({
            String name,
            String collectionIdOrName,
            List<Expression?> expressions,
            int expectTotal,
            bool expectError,
          })
        >[
          (
            name: 'missing collection',
            collectionIdOrName: 'missing',
            expressions: <Expression?>[],
            expectTotal: 0,
            expectError: true,
          ),
          (
            name: 'valid collection name',
            collectionIdOrName: 'demo2',
            expressions: <Expression?>[],
            expectTotal: 3,
            expectError: false,
          ),
          (
            name: 'valid collection id',
            collectionIdOrName: 'sz5l5z67tg7gku0',
            expressions: <Expression?>[],
            expectTotal: 3,
            expectError: false,
          ),
          (
            name: 'nil expression',
            collectionIdOrName: 'demo2',
            expressions: <Expression?>[null],
            expectTotal: 3,
            expectError: false,
          ),
          (
            name: 'no matches',
            collectionIdOrName: 'demo2',
            expressions: <Expression?>[
              null,
              like('title', <String>['missing']),
              hashExp(<String, Object?>{'active': true}),
            ],
            expectTotal: 0,
            expectError: false,
          ),
          (
            name: 'with matches',
            collectionIdOrName: 'demo2',
            expressions: <Expression?>[
              null,
              like('title', <String>['test']),
              hashExp(<String, Object?>{'active': true}),
            ],
            expectTotal: 2,
            expectError: false,
          ),
        ];

    for (final ({
          String name,
          String collectionIdOrName,
          List<Expression?> expressions,
          int expectTotal,
          bool expectError,
        })
        s
        in scenarios) {
      test(s.name, () async {
        int total = 0;
        final Object? err = await errOf(
          () => total = app.countRecords(s.collectionIdOrName, s.expressions),
        );

        final bool hasErr = err != null;
        expect(
          hasErr,
          s.expectError,
          reason: 'Expected hasErr to be ${s.expectError}, got $hasErr ($err)',
        );

        expect(
          total,
          s.expectTotal,
          reason: 'Expected total ${s.expectTotal}, got $total',
        );
      });
    }
  });

  group('FindAuthRecordByToken', () {
    late TestApp app;
    setUpAll(() async => app = await newTestApp());
    tearDownAll(() => app.cleanup());

    final List<
      ({String name, String token, List<String> types, String expectedId})
    >
    scenarios =
        <({String name, String token, List<String> types, String expectedId})>[
          (name: 'empty token', token: '', types: <String>[], expectedId: ''),
          (
            name: 'invalid token',
            token: 'invalid',
            types: <String>[],
            expectedId: '',
          ),
          (
            name: 'expired token',
            token: 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoxNjQwOTkxNjYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.2D3tmqPn3vc5LoqqCz8V-iCDVXo9soYiH0d32G7FQT4',
            types: <String>[],
            expectedId: '',
          ),
          (
            name: 'valid auth token',
            token: 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo',
            types: <String>[],
            expectedId: '4q1xlclmfloku33',
          ),
          (
            name: 'valid verification token',
            token: 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpZCI6ImRjNDlrNmpnZWpuNDBoMyIsImV4cCI6MjUyNDYwNDQ2MSwidHlwZSI6InZlcmlmaWNhdGlvbiIsImNvbGxlY3Rpb25JZCI6ImtwdjcwOXNrMmxxYnFrOCIsImVtYWlsIjoidGVzdEBleGFtcGxlLmNvbSJ9.5GmuZr4vmwk3Cb_3ZZWNxwbE75KZC-j71xxIPR9AsVw',
            types: <String>[],
            expectedId: 'dc49k6jgejn40h3',
          ),
          (
            name: 'auth token with file type only check',
            token: 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo',
            types: <String>[tokenTypeFile],
            expectedId: '',
          ),
          (
            name: 'auth token with file and auth type check',
            token: 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo',
            types: <String>[tokenTypeFile, tokenTypeAuth],
            expectedId: '4q1xlclmfloku33',
          ),
        ];

    for (final ({
          String name,
          String token,
          List<String> types,
          String expectedId,
        })
        s
        in scenarios) {
      test(s.name, () async {
        Record? record;
        final Object? err = await errOf(
          () => record = app.findAuthRecordByToken(s.token, s.types),
        );

        final bool hasErr = err != null;
        final bool expectErr = s.expectedId == '';
        expect(
          hasErr,
          expectErr,
          reason: 'Expected hasErr to be $expectErr, got $hasErr ($err)',
        );

        if (hasErr) return;

        expect(
          record!.id,
          s.expectedId,
          reason:
              'Expected record with id "${s.expectedId}", got "${record!.id}"',
        );
      });
    }
  });

  group('FindAuthRecordByEmail', () {
    final List<
      ({
        String collectionIdOrName,
        String email,
        bool nocaseIndex,
        bool expectError,
      })
    >
    scenarios =
        <
          ({
            String collectionIdOrName,
            String email,
            bool nocaseIndex,
            bool expectError,
          })
        >[
          (
            collectionIdOrName: 'missing',
            email: 'test@example.com',
            nocaseIndex: false,
            expectError: true,
          ),
          (
            collectionIdOrName: 'demo2',
            email: 'test@example.com',
            nocaseIndex: false,
            expectError: true,
          ),
          (
            collectionIdOrName: 'users',
            email: 'missing@example.com',
            nocaseIndex: false,
            expectError: true,
          ),
          (
            collectionIdOrName: 'users',
            email: 'test@example.com',
            nocaseIndex: false,
            expectError: false,
          ),
          (
            collectionIdOrName: 'clients',
            email: 'test2@example.com',
            nocaseIndex: false,
            expectError: false,
          ),
          // case-insensitive tests
          (
            collectionIdOrName: 'clients',
            email: 'TeSt2@example.com',
            nocaseIndex: false,
            expectError: true,
          ),
          (
            collectionIdOrName: 'clients',
            email: 'TeSt2@example.com',
            nocaseIndex: true,
            expectError: false,
          ),
        ];

    for (final ({
          String collectionIdOrName,
          String email,
          bool nocaseIndex,
          bool expectError,
        })
        s
        in scenarios) {
      test('${s.collectionIdOrName}_${s.email}', () async {
        final TestApp app = await newTestApp();
        addTearDown(app.cleanup);

        Collection? collection;
        try {
          collection = app.findCollectionByNameOrId(s.collectionIdOrName);
        } on Object {
          // ignored (like in Go)
        }
        if (collection != null) {
          final Index? emailIndex = findSingleColumnUniqueIndex(
            collection.indexes,
            fieldNameEmail,
          );
          if (emailIndex != null) {
            emailIndex.columns[0].collate = s.nocaseIndex ? 'nocase' : '';

            collection.removeIndex(emailIndex.indexName);
            collection.indexes.add(emailIndex.build());
            await app.save(collection);
          }
        }

        Record? record;
        final Object? err = await errOf(
          () =>
              record = app.findAuthRecordByEmail(s.collectionIdOrName, s.email),
        );

        final bool hasErr = err != null;
        expect(
          hasErr,
          s.expectError,
          reason: 'Expected hasErr to be ${s.expectError}, got $hasErr ($err)',
        );

        if (hasErr) return;

        expect(
          record!.email().toLowerCase(),
          s.email.toLowerCase(),
          reason:
              'Expected record with email ${s.email}, got ${record!.email()}',
        );
      });
    }
  });

  group('CanAccessRecord', () {
    late TestApp app;
    late Record superuser;
    late Record user;
    late Record record;
    setUpAll(() async {
      app = await newTestApp();
      superuser = app.findAuthRecordByEmail(
        collectionNameSuperusers,
        'test@example.com',
      );
      user = app.findAuthRecordByEmail('users', 'test@example.com');
      record = app.findRecordById('demo1', 'imy661ixudk5izi');
    });
    tearDownAll(() => app.cleanup());

    final List<
      ({
        String name,
        RequestInfo Function() requestInfo,
        String? rule,
        bool expected,
        bool expectError,
      })
    >
    scenarios =
        <
          ({
            String name,
            RequestInfo Function() requestInfo,
            String? rule,
            bool expected,
            bool expectError,
          })
        >[
          (
            name: 'as superuser with nil rule',
            requestInfo: () => RequestInfo(auth: superuser),
            rule: null,
            expected: true,
            expectError: false,
          ),
          (
            name: 'as superuser with non-empty rule',
            requestInfo: () => RequestInfo(auth: superuser),
            rule: "id = ''", // the filter rule should be ignored
            expected: true,
            expectError: false,
          ),
          (
            name: 'as superuser with invalid rule',
            requestInfo: () => RequestInfo(auth: superuser),
            rule: 'id ?!@ 1', // the filter rule should be ignored
            expected: true,
            expectError: false,
          ),
          (
            name: 'as guest with nil rule',
            requestInfo: () => RequestInfo(),
            rule: null,
            expected: false,
            expectError: false,
          ),
          (
            name: 'as guest with empty rule',
            requestInfo: () => RequestInfo(),
            rule: '',
            expected: true,
            expectError: false,
          ),
          (
            name: 'as guest with invalid rule',
            requestInfo: () => RequestInfo(),
            rule: 'id ?!@ 1',
            expected: false,
            expectError: true,
          ),
          (
            name: 'as guest with mismatched rule',
            requestInfo: () => RequestInfo(),
            rule: "@request.auth.id != ''",
            expected: false,
            expectError: false,
          ),
          (
            name: 'as guest with matched rule',
            requestInfo: () => RequestInfo(body: <String, Object?>{'test': 1}),
            rule: "@request.auth.id != '' || @request.body.test = 1",
            expected: true,
            expectError: false,
          ),
          (
            name: 'as auth record with nil rule',
            requestInfo: () => RequestInfo(auth: user),
            rule: null,
            expected: false,
            expectError: false,
          ),
          (
            name: 'as auth record with empty rule',
            requestInfo: () => RequestInfo(auth: user),
            rule: '',
            expected: true,
            expectError: false,
          ),
          (
            name: 'as auth record with invalid rule',
            requestInfo: () => RequestInfo(auth: user),
            rule: 'id ?!@ 1',
            expected: false,
            expectError: true,
          ),
          (
            name: 'as auth record with mismatched rule',
            requestInfo: () =>
                RequestInfo(auth: user, body: <String, Object?>{'test': 1}),
            rule: "@request.auth.id != '' && @request.body.test > 1",
            expected: false,
            expectError: false,
          ),
          (
            name: 'as auth record with matched rule',
            requestInfo: () =>
                RequestInfo(auth: user, body: <String, Object?>{'test': 2}),
            rule: "@request.auth.id != '' && @request.body.test > 1",
            expected: true,
            expectError: false,
          ),
        ];

    for (final ({
          String name,
          RequestInfo Function() requestInfo,
          String? rule,
          bool expected,
          bool expectError,
        })
        s
        in scenarios) {
      test(s.name, () async {
        bool result = false;
        final Object? err = await errOf(
          () => result = app.canAccessRecord(record, s.requestInfo(), s.rule),
        );

        expect(
          result,
          s.expected,
          reason: 'Expected ${s.expected}, got $result',
        );

        final bool hasErr = err != null;
        expect(
          hasErr,
          s.expectError,
          reason: 'Expected hasErr ${s.expectError}, got $hasErr ($err)',
        );
      });
    }
  });
}
