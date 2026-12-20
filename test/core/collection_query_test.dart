// Ported from: core/collection_query_test.go
//
// Left out: the counting of the executed SQL queries (the QueryLogFunc of the concurrent dbx.DB) in
// TestFindCachedCollectionByNameOrId and TestFindCachedCollectionReferences, because the Dart app has no hook for
// it. The cache use is checked instead: a cached collection is the very instance of the cache list, while without
// a cache the collection is a new instance read from the db.
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/field_relation.dart';
import 'package:pocketdox/src/tools/list/list.dart';
import 'package:test/test.dart';

import '../support/request.dart';
import '../support/sprintf.dart';
import '../support/test_app.dart';

typedef _FindAllCollections = ({List<String> collectionTypes, int expectTotal});
typedef _ByNameOrId = ({String nameOrId, bool expectError});
typedef _IsCollectionNameUnique = ({
  String name,
  String excludeId,
  bool expected,
});

const List<String> _expectedReferenceFields = <String>[
  'rel_one_no_cascade',
  'rel_one_no_cascade_required',
  'rel_one_cascade',
  'rel_one_unique',
  'rel_many_no_cascade',
  'rel_many_no_cascade_required',
  'rel_many_cascade',
  'rel_many_unique',
];

void main() {
  test('CollectionQuery', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    const String expected = 'SELECT {{_collections}}.* FROM `_collections`';

    final String sql = app.collectionQuery().toQuery().sql;
    if (sql != expected) {
      fail('Expected sql $expected, got $sql');
    }
  });

  test('ReloadCachedCollections', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    app.reloadCachedCollections();

    final CollectionsCache? cachedCollections = app.cachedCollections;
    if (cachedCollections == null) {
      fail('Expected the collections cache to be set');
    }

    final List<Collection> collections = app.findAllCollections();

    if (cachedCollections.list.length != collections.length) {
      fail(
        'Expected ${collections.length} collections, got ${cachedCollections.list.length}',
      );
    }

    for (final Collection c in collections) {
      final bool exists = cachedCollections.list.any(
        (Collection cc) => cc.id == c.id,
      );
      if (!exists) {
        fail('The collections cache is missing collection ${c.name}');
      }
    }
  });

  group('FindAllCollections', () {
    final List<_FindAllCollections> scenarios = <_FindAllCollections>[
      (collectionTypes: <String>[], expectTotal: 16),
      (collectionTypes: <String>[''], expectTotal: 16),
      (collectionTypes: <String>['unknown'], expectTotal: 0),
      (
        collectionTypes: <String>['unknown', collectionTypeAuth],
        expectTotal: 4,
      ),
      (
        collectionTypes: <String>[collectionTypeAuth, collectionTypeView],
        expectTotal: 7,
      ),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final _FindAllCollections s = scenarios[i];
      test(sprintf_('%d_%s', i, s.collectionTypes.join('_')), () async {
        final TestApp app = await newTestApp();
        addTearDown(app.cleanup);

        final List<Collection> collections = app.findAllCollections(
          s.collectionTypes,
        );

        if (collections.length != s.expectTotal) {
          fail(
            'Expected ${s.expectTotal} collections, got ${collections.length}',
          );
        }

        final List<String> expectedTypes = nonzeroUniques(s.collectionTypes);
        if (expectedTypes.isNotEmpty) {
          for (final Collection c in collections) {
            if (!expectedTypes.contains(c.type)) {
              fail('Unexpected collection type ${c.type}\n$c');
            }
          }
        }
      });
    }
  });

  group('FindCollectionByNameOrId', () {
    final List<_ByNameOrId> scenarios = <_ByNameOrId>[
      (nameOrId: '', expectError: true),
      (nameOrId: 'missing', expectError: true),
      (nameOrId: 'wsmn24bux7wo113', expectError: false),
      (nameOrId: 'demo1', expectError: false),
      (nameOrId: 'DEMO1', expectError: false), // case insensitive
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final _ByNameOrId s = scenarios[i];
      test(sprintf_('%d_%s', i, s.nameOrId), () async {
        final TestApp app = await newTestApp();
        addTearDown(app.cleanup);

        Collection? model;
        final Object? err = await errOf(() async {
          model = app.findCollectionByNameOrId(s.nameOrId);
        });

        final bool hasErr = err != null;
        if (hasErr != s.expectError) {
          fail('Expected hasErr to be ${s.expectError}, got $hasErr ($err)');
        }

        if (model != null &&
            model!.id != s.nameOrId &&
            model!.name.toLowerCase() != s.nameOrId.toLowerCase()) {
          fail('Expected model with identifier ${s.nameOrId}, got $model');
        }
      });
    }
  });

  group('FindCachedCollectionByNameOrId', () {
    final List<_ByNameOrId> scenarios = <_ByNameOrId>[
      (nameOrId: '', expectError: true),
      (nameOrId: 'missing', expectError: true),
      (nameOrId: 'wsmn24bux7wo113', expectError: false),
      (nameOrId: 'demo1', expectError: false),
      (nameOrId: 'DEMO1', expectError: false), // case insensitive
    ];

    for (final bool withCache in <bool>[true, false]) {
      for (int i = 0; i < scenarios.length; i++) {
        final _ByNameOrId s = scenarios[i];
        test(sprintf_('withCache_%s_%d_%s', withCache, i, s.nameOrId), () async {
          final TestApp app = await newTestApp();
          addTearDown(app.cleanup);

          if (withCache) {
            app.reloadCachedCollections();
          } else {
            app.cachedCollections = null; // Go: app.Store().Reset(nil)
          }

          Collection? model;
          final Object? err = await errOf(() async {
            model = app.findCachedCollectionByNameOrId(s.nameOrId);
          });

          final bool hasErr = err != null;
          if (hasErr != s.expectError) {
            fail('Expected hasErr to be ${s.expectError}, got $hasErr ($err)');
          }

          if (model != null &&
              model!.id != s.nameOrId &&
              model!.name.toLowerCase() != s.nameOrId.toLowerCase()) {
            fail('Expected model with identifier ${s.nameOrId}, got $model');
          }

          // replaces the query counter of Go (see the top of the file)
          if (model != null) {
            final bool fromCache =
                app.cachedCollections?.list.any(
                  (Collection c) => identical(c, model),
                ) ??
                false;
            if (fromCache != withCache) {
              fail(
                'Expected the collection from the cache to be $withCache, got $fromCache',
              );
            }
          }
        });
      }
    }
  });

  test('FindCollectionReferences', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final Collection collection = app.findCollectionByNameOrId('demo3');

    final Map<Collection, List<RelationField>> result = app
        .findCollectionReferences(collection, <String>[
          collection.id,
          // test whether "nonempty" exclude ids condition will be skipped
          '',
          '',
        ]);

    if (result.length != 1) {
      fail('Expected 1 collection, got ${result.length}: $result');
    }

    result.forEach((Collection col, List<RelationField> fields) {
      if (col.name != 'demo4') {
        fail('Expected collection demo4, got ${col.name}');
      }
      if (fields.length != _expectedReferenceFields.length) {
        fail('Expected fields $_expectedReferenceFields, got $fields');
      }
      for (int i = 0; i < fields.length; i++) {
        if (!_expectedReferenceFields.contains(fields[i].name)) {
          fail('[$i] Didn\'t expect field ${fields[i]}');
        }
      }
    });
  });

  group('FindCachedCollectionReferences', () {
    for (final bool withCache in <bool>[true, false]) {
      test('withCache_$withCache', () async {
        final TestApp app = await newTestApp();
        addTearDown(app.cleanup);

        final Collection collection = app.findCollectionByNameOrId('demo3');

        if (withCache) {
          app.reloadCachedCollections();
        } else {
          app.cachedCollections = null; // Go: app.Store().Reset(nil)
        }

        final Map<Collection, List<RelationField>> result = app
            .findCachedCollectionReferences(collection, <String>[
              collection.id,
              // test whether "nonempty" exclude ids condition will be skipped
              '',
              '',
            ]);

        if (result.length != 1) {
          fail('Expected 1 collection, got ${result.length}: $result');
        }

        result.forEach((Collection col, List<RelationField> fields) {
          if (col.name != 'demo4') {
            fail('Expected collection demo4, got ${col.name}');
          }
          if (fields.length != _expectedReferenceFields.length) {
            fail('Expected fields $_expectedReferenceFields, got $fields');
          }
          for (int i = 0; i < fields.length; i++) {
            if (!_expectedReferenceFields.contains(fields[i].name)) {
              fail('[$i] Didn\'t expect field ${fields[i]}');
            }
          }
        });
      });
    }
  });

  group('IsCollectionNameUnique', () {
    final List<_IsCollectionNameUnique> scenarios = <_IsCollectionNameUnique>[
      (name: '', excludeId: '', expected: false),
      (name: 'demo1', excludeId: '', expected: false),
      (name: 'Demo1', excludeId: '', expected: false),
      (name: 'new', excludeId: '', expected: true),
      (name: 'demo1', excludeId: 'wsmn24bux7wo113', expected: true),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final _IsCollectionNameUnique s = scenarios[i];
      test(sprintf_('%d_%s', i, s.name), () async {
        final TestApp app = await newTestApp();
        addTearDown(app.cleanup);

        final bool result = app.isCollectionNameUnique(s.name, <String>[
          s.excludeId,
        ]);
        if (result != s.expected) {
          fail('Expected ${s.expected}, got $result');
        }
      });
    }
  });

  group('FindCollectionTruncate', () {
    late final TestApp app;
    setUpAll(() async {
      app = await newTestApp();
    });
    tearDownAll(() => app.cleanup());

    int countFiles(String collectionId) =>
        Directory(p.join(app.dataDir(), 'storage', collectionId))
            .listSync()
            .length;

    test('truncate view', () async {
      final Collection view2 = app.findCollectionByNameOrId('view2');

      final Object? err = await errOf(() => app.truncateCollection(view2));
      if (err == null) {
        fail(
          'Expected truncate to fail because view collections can\'t be truncated',
        );
      }
    });

    test('truncate failure', () async {
      final Collection demo3 = app.findCollectionByNameOrId('demo3');

      final int originalTotalRecords = app.countRecords(demo3);

      final int originalTotalFiles = countFiles(demo3.id);

      final Object? err = await errOf(() => app.truncateCollection(demo3));
      if (err == null) {
        fail(
          'Expected truncate to fail due to cascade delete failed required constraint',
        );
      }

      // short delay to ensure that the file delete goroutine has been executed
      await Future<void>.delayed(const Duration(milliseconds: 100));

      final int totalRecords = app.countRecords(demo3);

      if (totalRecords != originalTotalRecords) {
        fail('Expected $originalTotalRecords records, got $totalRecords');
      }

      final int totalFiles = countFiles(demo3.id);
      if (totalFiles != originalTotalFiles) {
        fail('Expected $originalTotalFiles files, got $totalFiles');
      }
    });

    test('truncate success', () async {
      final Collection demo5 = app.findCollectionByNameOrId('demo5');

      await app.truncateCollection(demo5);

      // short delay to ensure that the file delete goroutine has been executed
      await Future<void>.delayed(const Duration(milliseconds: 100));

      final int total = app.countRecords(demo5);
      if (total != 0) {
        fail('Expected all records to be deleted, got $total');
      }

      final int totalFiles = countFiles(demo5.id);

      if (totalFiles != 0) {
        fail('Expected truncated record files to be deleted, got $totalFiles');
      }

      // try to truncate again (shouldn't return an error)
      await app.truncateCollection(demo5);
    });
  });
}
