// Ported from: core/collection_import_test.go

import 'package:pocketdox/src/core/collection_import.dart';
import 'package:pocketdox/src/core/field.dart';
import 'package:pocketdox/src/tools/dbx/dbx.dart' as dbx;
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/tools/types/types.dart';
import 'package:pocketdox/src/tools/dbx/executor.dart' show DbRow;
import 'package:test/test.dart';

import '../support/request.dart';
import '../support/test_app.dart';
import '../support/step.dart';

typedef _ImportCollections0 = ({
  String name,
  List<Map<String, Object?>> data,
  bool deleteMissing,
  bool expectError,
  int expectCollectionsCount,
  void Function(TestApp app, List<Collection> resultCollections)? afterTestFunc,
});
typedef _ImportCollectionsByMarshaledJSON0 = ({
  String name,
  String data,
  bool deleteMissing,
  bool expectError,
  int expectCollectionsCount,
  void Function(TestApp app, List<Collection> resultCollections)? afterTestFunc,
});
typedef _ImportCollectionsUpdateRules0 = ({
  String name,
  Map<String, Object?> data,
  bool deleteMissing,
});

List<Collection> _allCollections(TestApp app, [dbx.Expression? where]) {
  final dbx.SelectQuery q = app.collectionQuery();
  if (where != null) q.andWhere(where);
  return <Collection>[for (final DbRow row in q.all()) Collection.fromRow(row)];
}

void main() {
  test('ImportCollections', () async {
    final TestApp baseApp = await newTestApp();
    addTearDown(baseApp.cleanup);

    final List<Collection> regularCollections = _allCollections(
      baseApp,
      dbx.hashExp(<String, Object?>{'system': false}),
    );

    final List<Collection> systemCollections = _allCollections(
      baseApp,
      dbx.hashExp(<String, Object?>{'system': true}),
    );

    final int totalRegularCollections = regularCollections.length;
    final int totalSystemCollections = systemCollections.length;
    final int totalCollections =
        totalRegularCollections + totalSystemCollections;

    final List<_ImportCollections0> scenarios = <_ImportCollections0>[
      (
        name: 'empty collections',
        data: <Map<String, Object?>>[],
        deleteMissing: false,
        expectError: true,
        expectCollectionsCount: totalCollections,
        afterTestFunc: null,
      ),
      (
        name: 'minimal collection import (with missing system fields)',
        data: <Map<String, Object?>>[
          <String, Object?>{'name': 'import_test1', 'type': 'auth'},
          <String, Object?>{
            'name': 'import_test2',
            'fields': <Map<String, Object?>>[
              <String, Object?>{'name': 'test', 'type': 'text'},
            ],
          },
        ],
        deleteMissing: false,
        expectError: false,
        expectCollectionsCount: totalCollections + 2,
        afterTestFunc: null,
      ),
      (
        name:
            'minimal collection import (trigger collection model validations)',
        data: <Map<String, Object?>>[
          <String, Object?>{'name': ''},
          <String, Object?>{
            'name': 'import_test2',
            'fields': <Map<String, Object?>>[
              <String, Object?>{'name': 'test', 'type': 'text'},
            ],
          },
        ],
        deleteMissing: false,
        expectError: true,
        expectCollectionsCount: totalCollections,
        afterTestFunc: null,
      ),
      (
        name: 'minimal collection import (trigger field settings validation)',
        data: <Map<String, Object?>>[
          <String, Object?>{
            'name': 'import_test',
            'fields': <Map<String, Object?>>[
              <String, Object?>{'name': 'test', 'type': 'text', 'min': -1},
            ],
          },
        ],
        deleteMissing: false,
        expectError: true,
        expectCollectionsCount: totalCollections,
        afterTestFunc: null,
      ),
      (
        name: 'new + update + delete (system collections delete should be ignored)',
        data: <Map<String, Object?>>[
          <String, Object?>{
            'id': 'wsmn24bux7wo113',
            'name': 'demo',
            'fields': <Map<String, Object?>>[
              <String, Object?>{
                'id': '_2hlxbmp',
                'name': 'title',
                'type': 'text',
                'system': false,
                'required': true,
                'min': 3,
                'max': null,
                'pattern': '',
              },
            ],
            'indexes': <String>[],
          },
          <String, Object?>{
            'name': 'import1',
            'fields': <Map<String, Object?>>[
              <String, Object?>{'name': 'active', 'type': 'bool'},
            ],
          },
        ],
        deleteMissing: true,
        expectError: false,
        expectCollectionsCount: totalSystemCollections + 2,
        afterTestFunc: null,
      ),
      (
        name: 'test with deleteMissing: false',
        data: <Map<String, Object?>>[
          <String, Object?>{
            'name': 'demo1',
            'fields': <Map<String, Object?>>[
              <String, Object?>{
                'id': '_2hlxbmp',
                'name': 'title',
                'type': 'text',
                'system': false,
                'required': true,
                'min': 3,
                'max': null,
                'pattern': '',
              },
              <String, Object?>{
                'id': '_2hlxbmp',
                'name': 'field_with_duplicate_id',
                'type': 'text',
                'system': false,
                'required': true,
                'unique': false,
                'min': 4,
                'max': null,
                'pattern': '',
              },
              <String, Object?>{
                'id': 'abcd_import',
                'name': 'new_field',
                'type': 'text',
              },
            ],
          },
          <String, Object?>{
            'name': 'new_import',
            'fields': <Map<String, Object?>>[
              <String, Object?>{
                'id': 'abcd_import',
                'name': 'active',
                'type': 'bool',
              },
            ],
          },
        ],
        deleteMissing: false,
        expectError: false,
        expectCollectionsCount: totalCollections + 1,
        afterTestFunc: (TestApp app, List<Collection> resultCollections) {
          final Map<String, int> expectedCollectionFields = <String, int>{
            collectionNameAuthOrigins: 6,
            'nologin': 10,
            'demo1': 19,
            'demo2': 5,
            'demo3': 5,
            'demo4': 16,
            'demo5': 9,
            'new_import': 2,
          };
          for (final MapEntry<String, int> entry
              in expectedCollectionFields.entries) {
            final String name = entry.key;
            final int expectedCount = entry.value;
            final Collection collection = app.findCollectionByNameOrId(name);

            {
              final Object totalFields = collection.fields.length;
              if (totalFields != expectedCount) {
                fail(
                  'Expected $expectedCount ${collection.name} fields, got $totalFields',
                );
              }
            }
          }
        },
      ),
    ];

    for (final _ImportCollections0 s in scenarios) {
      await step(s.name, () async {
        final TestApp app = await newTestApp();
        addTearDown(app.cleanup);
        Object? err;

        err = await errOf(() => app.importCollections(s.data, s.deleteMissing));

        final bool hasErr = err != null;
        if (hasErr != s.expectError) {
          fail('Expected hasErr to be ${s.expectError}, got $hasErr ($err)');
        }

        // check collections count
        final List<Collection> collections = _allCollections(app);
        if (collections.length != s.expectCollectionsCount) {
          fail(
            'Expected ${s.expectCollectionsCount} collections, got ${collections.length}',
          );
        }

        if (s.afterTestFunc != null) {
          s.afterTestFunc!(app, collections);
        }
      });
    }
  });

  test('ImportCollectionsByMarshaledJSON', () async {
    final TestApp baseApp = await newTestApp();
    addTearDown(baseApp.cleanup);

    final List<Collection> regularCollections = _allCollections(
      baseApp,
      dbx.hashExp(<String, Object?>{'system': false}),
    );

    final List<Collection> systemCollections = _allCollections(
      baseApp,
      dbx.hashExp(<String, Object?>{'system': true}),
    );

    final int totalRegularCollections = regularCollections.length;
    final int totalSystemCollections = systemCollections.length;
    final int totalCollections =
        totalRegularCollections + totalSystemCollections;

    final List<_ImportCollectionsByMarshaledJSON0> scenarios =
        <_ImportCollectionsByMarshaledJSON0>[
          (
            name: 'invalid json array',
            data: '{"test":123}',
            deleteMissing: false,
            expectError: true,
            expectCollectionsCount: totalCollections,
            afterTestFunc: null,
          ),
          (
            name: 'new + update + delete (system collections delete should be ignored)',
            data: '[\n\t\t\t\t{\n\t\t\t\t\t"id":   "wsmn24bux7wo113",\n\t\t\t\t\t"name": "demo",\n\t\t\t\t\t"fields": [\n\t\t\t\t\t\t{\n\t\t\t\t\t\t\t"id":       "_2hlxbmp",\n\t\t\t\t\t\t\t"name":     "title",\n\t\t\t\t\t\t\t"type":     "text",\n\t\t\t\t\t\t\t"system":   false,\n\t\t\t\t\t\t\t"required": true,\n\t\t\t\t\t\t\t"min":      3,\n\t\t\t\t\t\t\t"max":      null,\n\t\t\t\t\t\t\t"pattern":  ""\n\t\t\t\t\t\t}\n\t\t\t\t\t],\n\t\t\t\t\t"indexes": []\n\t\t\t\t},\n\t\t\t\t{\n\t\t\t\t\t"name": "import1",\n\t\t\t\t\t"fields": [\n\t\t\t\t\t\t{\n\t\t\t\t\t\t\t"name": "active",\n\t\t\t\t\t\t\t"type": "bool"\n\t\t\t\t\t\t}\n\t\t\t\t\t]\n\t\t\t\t}\n\t\t\t]',
            deleteMissing: true,
            expectError: false,
            expectCollectionsCount: totalSystemCollections + 2,
            afterTestFunc: null,
          ),
        ];

    for (final _ImportCollectionsByMarshaledJSON0 s in scenarios) {
      await step(s.name, () async {
        final TestApp app = await newTestApp();
        addTearDown(app.cleanup);
        Object? err;

        err = await errOf(
          () => app.importCollectionsByMarshaledJSON(s.data, s.deleteMissing),
        );

        final bool hasErr = err != null;
        if (hasErr != s.expectError) {
          fail('Expected hasErr to be ${s.expectError}, got $hasErr ($err)');
        }

        // check collections count
        final List<Collection> collections = _allCollections(app);
        if (collections.length != s.expectCollectionsCount) {
          fail(
            'Expected ${s.expectCollectionsCount} collections, got ${collections.length}',
          );
        }

        if (s.afterTestFunc != null) {
          s.afterTestFunc!(app, collections);
        }
      });
    }
  });

  group('ImportCollectionsUpdateRules', () {
    final List<_ImportCollectionsUpdateRules0> scenarios =
        <_ImportCollectionsUpdateRules0>[
          (
            name: 'extend existing by name (without deleteMissing)',
            data: <String, Object?>{
              'name': 'clients',
              'authToken': <String, Object?>{'duration': 100},
              'fields': <Map<String, Object?>>[
                <String, Object?>{'name': 'test', 'type': 'text'},
              ],
            },
            deleteMissing: false,
          ),
          (
            name: 'extend existing by id (without deleteMissing)',
            data: <String, Object?>{
              'id': 'v851q4r790rhknl',
              'authToken': <String, Object?>{'duration': 100},
              'fields': <Map<String, Object?>>[
                <String, Object?>{'name': 'test', 'type': 'text'},
              ],
            },
            deleteMissing: false,
          ),
          (
            name: 'extend with delete missing',
            data: <String, Object?>{
              'id': 'v851q4r790rhknl',
              'authToken': <String, Object?>{'duration': 100},
              'fields': <Map<String, Object?>>[
                <String, Object?>{'name': 'test', 'type': 'text'},
              ],
              'passwordAuth': <String, Object?>{
                'identityFields': <String>['email'],
              },
              'indexes': <String>[
                'CREATE UNIQUE INDEX `_v851q4r790rhknl_email_idx` ON `clients` (email) WHERE email != \'\'',
                'CREATE UNIQUE INDEX `_v851q4r790rhknl_tokenKey_idx` ON `clients` (tokenKey)',
              ],
            },
            deleteMissing: true,
          ),
        ];

    for (final _ImportCollectionsUpdateRules0 s in scenarios) {
      test(s.name, () async {
        final TestApp app = await newTestApp();
        addTearDown(app.cleanup);

        final Collection beforeCollection = app.findCollectionByNameOrId(
          'clients',
        );

        await app.importCollections(<Map<String, Object?>>[
          s.data,
        ], s.deleteMissing);

        final Collection afterCollection = app.findCollectionByNameOrId(
          'clients',
        );

        if (afterCollection.authToken.duration != 100) {
          fail(
            'Expected AuthToken duration to be 100, got ${afterCollection.authToken.duration}',
          );
        }
        if (beforeCollection.authToken.secret !=
            afterCollection.authToken.secret) {
          fail(
            'Expected AuthToken secrets to remain the same, got\n${beforeCollection.authToken.secret}\nVS\n${afterCollection.authToken.secret}',
          );
        }
        if (beforeCollection.name != afterCollection.name) {
          fail(
            'Expected Name to remain the same, got\n${beforeCollection.name}\nVS\n${afterCollection.name}',
          );
        }
        if (beforeCollection.id != afterCollection.id) {
          fail(
            'Expected Id to remain the same, got\n${beforeCollection.id}\nVS\n${afterCollection.id}',
          );
        }

        if (!s.deleteMissing) {
          int totalExpectedFields = beforeCollection.fields.length + 1;
          {
            final Object v = afterCollection.fields.length;
            if (v != totalExpectedFields) {
              fail('Expected $totalExpectedFields total fields, got $v');
            }
          }

          if (afterCollection.fields.getByName('test') == null) {
            fail('Missing new field ${'test'}');
          }

          // ensure that the old fields still exist
          final List<String> oldFields = beforeCollection.fields.fieldNames();
          for (final String name in oldFields) {
            if (afterCollection.fields.getByName(name) == null) {
              fail('Missing expected old field $name');
            }
          }
        } else {
          int totalExpectedFields = 1;
          for (final Field f in beforeCollection.fields) {
            if (f.system) {
              totalExpectedFields++;
            }
          }

          {
            final Object v = afterCollection.fields.length;
            if (v != totalExpectedFields) {
              fail('Expected $totalExpectedFields total fields, got $v');
            }
          }

          if (afterCollection.fields.getByName('test') == null) {
            fail('Missing new field ${'test'}');
          }

          // ensure that the old system fields still exist
          for (final Field f in beforeCollection.fields) {
            if (f.system && afterCollection.fields.getByName(f.name) == null) {
              fail('Missing expected old field ${f.name}');
            }
          }
        }
      });
    }
  });

  test('ImportCollectionsCreateRules', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    await app.importCollections(<Map<String, Object?>>[
      <String, Object?>{
        'name': 'new_test',
        'type': 'auth',
        'authToken': <String, Object?>{'duration': 123},
        'fields': <Map<String, Object?>>[
          <String, Object?>{'name': 'test', 'type': 'text'},
        ],
      },
    ], false);

    final Collection collection = app.findCollectionByNameOrId('new_test');

    final String raw = encodeJson(collection);
    final String rawStr = raw;

    final List<String> expectedParts = <String>[
      '"name":"new_test"',
      '"fields":[',
      '"name":"id"',
      '"name":"email"',
      '"name":"tokenKey"',
      '"name":"password"',
      '"name":"test"',
      '"indexes":[',
      'CREATE UNIQUE INDEX',
      '"duration":123',
    ];

    for (final String part in expectedParts) {
      if (!rawStr.contains(part)) {
        fail('Missing $part in\n$rawStr');
      }
    }
  });
}
