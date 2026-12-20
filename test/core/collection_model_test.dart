// Ported from: core/collection_model_test.go
import 'dart:async';
import 'dart:convert';

import 'package:pocketdox/src/core/record_model_superusers.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/core/field_bool.dart';
import 'package:pocketdox/src/core/field_file.dart';
import 'package:pocketdox/src/core/field_relation.dart';
import 'package:pocketdox/src/core/field_text.dart';
import 'package:pocketdox/src/tools/dbutils/index.dart' show parseIndex, Index;
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/tools/types/types.dart';
import 'package:pocketdox/src/tools/dbx/executor.dart' show QueryRows;
import 'package:pocketdox/src/tools/hook/hook.dart';
import 'package:test/test.dart';

import '../support/request.dart';
import '../support/test_app.dart';
import '../support/sprintf.dart';
import '../support/step.dart';

typedef _NewCollection0 = ({String typ, String name, List<String> expected});
typedef _NewBaseCollection0 = ({String name, List<String> expected});
typedef _NewViewCollection0 = ({String name, List<String> expected});
typedef _NewAuthCollection0 = ({String name, List<String> expected});
typedef _CollectionIsBase0 = ({String typ, bool expected});
typedef _CollectionIsView0 = ({String typ, bool expected});
typedef _CollectionIsAuth0 = ({String typ, bool expected});
typedef _CollectionPostScan0 = ({
  String typ,
  String rawOptions,
  String expectedViewQuery,
  bool expectAuthRule,
});
typedef _CollectionUnmarshalJSON0 = ({
  String name,
  String raw,
  Collection Function() collection,
  List<String> expected,
  List<String> notExpected,
});
typedef _CollectionSerialize0 = ({
  String name,
  Collection Function() collection,
  List<String> expected,
  List<String> notExpected,
});
typedef _CollectionDBExport0 = ({String typ, String expected});
typedef _CollectionDelete0 = ({
  String name,
  String collection,
  bool disableIntegrityChecks,
  bool expectError,
});
typedef _CollectionSaveModel0 = ({
  String name,
  FutureOr<Collection> Function(App app) collection,
  bool expectError,
  List<String> expectColumns,
});
typedef _CollectionSaveViewWrapping0 = ({
  String name,
  String query,
  String expected,
});

void main() {
  group('NewCollection', () {
    final List<_NewCollection0> scenarios = <_NewCollection0>[
      (
        typ: '',
        name: '',
        expected: <String>[
          '"id":"pbc_',
          '"name":""',
          '"type":"base"',
          '"system":false',
          '"indexes":[]',
          '"fields":[{',
          '"name":"id"',
          '"type":"text"',
          '"listRule":null',
          '"viewRule":null',
          '"createRule":null',
          '"updateRule":null',
          '"deleteRule":null',
        ],
      ),
      (
        typ: 'unknown',
        name: 'test',
        expected: <String>[
          '"id":"pbc_',
          '"name":"test"',
          '"type":"base"',
          '"system":false',
          '"indexes":[]',
          '"fields":[{',
          '"name":"id"',
          '"type":"text"',
          '"listRule":null',
          '"viewRule":null',
          '"createRule":null',
          '"updateRule":null',
          '"deleteRule":null',
        ],
      ),
      (
        typ: 'base',
        name: 'test',
        expected: <String>[
          '"id":"pbc_',
          '"name":"test"',
          '"type":"base"',
          '"system":false',
          '"indexes":[]',
          '"fields":[{',
          '"name":"id"',
          '"type":"text"',
          '"listRule":null',
          '"viewRule":null',
          '"createRule":null',
          '"updateRule":null',
          '"deleteRule":null',
        ],
      ),
      (
        typ: 'view',
        name: 'test',
        expected: <String>[
          '"id":"pbc_',
          '"name":"test"',
          '"type":"view"',
          '"indexes":[]',
          '"fields":[]',
          '"system":false',
          '"listRule":null',
          '"viewRule":null',
          '"createRule":null',
          '"updateRule":null',
          '"deleteRule":null',
        ],
      ),
      (
        typ: 'auth',
        name: 'test',
        expected: <String>[
          '"id":"pbc_',
          '"name":"test"',
          '"type":"auth"',
          '"fields":[{',
          '"system":false',
          '"type":"text"',
          '"type":"email"',
          '"name":"id"',
          '"name":"email"',
          '"name":"password"',
          '"name":"tokenKey"',
          '"name":"emailVisibility"',
          '"name":"verified"',
          'idx_email',
          'idx_tokenKey',
          '"listRule":null',
          '"viewRule":null',
          '"createRule":null',
          '"updateRule":null',
          '"deleteRule":null',
          '"identityFields":["email"]',
        ],
      ),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final _NewCollection0 s = scenarios[i];
      test(sprintf_('%d_%s_%s', i, s.typ, s.name), () async {
        final String result = newCollection(s.typ, s.name).toString();

        for (final String part in s.expected) {
          if (!result.contains(part)) {
            fail('Missing part $part in\n$result');
          }
        }
      });
    }
  });

  group('NewBaseCollection', () {
    final List<_NewBaseCollection0> scenarios = <_NewBaseCollection0>[
      (
        name: '',
        expected: <String>[
          '"id":"pbc_',
          '"name":""',
          '"type":"base"',
          '"system":false',
          '"indexes":[]',
          '"fields":[{',
          '"name":"id"',
          '"type":"text"',
          '"listRule":null',
          '"viewRule":null',
          '"createRule":null',
          '"updateRule":null',
          '"deleteRule":null',
        ],
      ),
      (
        name: 'test',
        expected: <String>[
          '"id":"pbc_',
          '"name":"test"',
          '"type":"base"',
          '"system":false',
          '"indexes":[]',
          '"fields":[{',
          '"name":"id"',
          '"type":"text"',
          '"listRule":null',
          '"viewRule":null',
          '"createRule":null',
          '"updateRule":null',
          '"deleteRule":null',
        ],
      ),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final _NewBaseCollection0 s = scenarios[i];
      test(sprintf_('%d_%s', i, s.name), () async {
        final String result = newBaseCollection(s.name).toString();

        for (final String part in s.expected) {
          if (!result.contains(part)) {
            fail('Missing part $part in\n$result');
          }
        }
      });
    }
  });

  group('NewViewCollection', () {
    final List<_NewViewCollection0> scenarios = <_NewViewCollection0>[
      (
        name: '',
        expected: <String>[
          '"id":"pbc_',
          '"name":""',
          '"type":"view"',
          '"indexes":[]',
          '"fields":[]',
          '"system":false',
          '"listRule":null',
          '"viewRule":null',
          '"createRule":null',
          '"updateRule":null',
          '"deleteRule":null',
        ],
      ),
      (
        name: 'test',
        expected: <String>[
          '"id":"pbc_',
          '"name":"test"',
          '"type":"view"',
          '"indexes":[]',
          '"fields":[]',
          '"system":false',
          '"listRule":null',
          '"viewRule":null',
          '"createRule":null',
          '"updateRule":null',
          '"deleteRule":null',
        ],
      ),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final _NewViewCollection0 s = scenarios[i];
      test(sprintf_('%d_%s', i, s.name), () async {
        final String result = newViewCollection(s.name).toString();

        for (final String part in s.expected) {
          if (!result.contains(part)) {
            fail('Missing part $part in\n$result');
          }
        }
      });
    }
  });

  group('NewAuthCollection', () {
    final List<_NewAuthCollection0> scenarios = <_NewAuthCollection0>[
      (
        name: '',
        expected: <String>[
          '"id":""',
          '"name":""',
          '"type":"auth"',
          '"fields":[{',
          '"system":false',
          '"type":"text"',
          '"type":"email"',
          '"name":"id"',
          '"name":"email"',
          '"name":"password"',
          '"name":"tokenKey"',
          '"name":"emailVisibility"',
          '"name":"verified"',
          'idx_email',
          'idx_tokenKey',
          '"listRule":null',
          '"viewRule":null',
          '"createRule":null',
          '"updateRule":null',
          '"deleteRule":null',
          '"identityFields":["email"]',
        ],
      ),
      (
        name: 'test',
        expected: <String>[
          '"id":"pbc_',
          '"name":"test"',
          '"type":"auth"',
          '"fields":[{',
          '"system":false',
          '"type":"text"',
          '"type":"email"',
          '"name":"id"',
          '"name":"email"',
          '"name":"password"',
          '"name":"tokenKey"',
          '"name":"emailVisibility"',
          '"name":"verified"',
          'idx_email',
          'idx_tokenKey',
          '"listRule":null',
          '"viewRule":null',
          '"createRule":null',
          '"updateRule":null',
          '"deleteRule":null',
          '"identityFields":["email"]',
        ],
      ),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final _NewAuthCollection0 s = scenarios[i];
      test(sprintf_('%d_%s', i, s.name), () async {
        final String result = newAuthCollection(s.name).toString();

        for (final String part in s.expected) {
          if (!result.contains(part)) {
            fail('Missing part $part in\n$result');
          }
        }
      });
    }
  });

  test('CollectionTableName', () async {
    final Collection c = newBaseCollection('test');
    if (c.tableName() != '_collections') {
      fail('Expected tableName ${'_collections'}, got ${c.tableName()}');
    }
  });

  test('CollectionBaseFilesPath', () async {
    final Collection c = Collection();

    if (c.baseFilesPath() != '') {
      fail('Expected empty string, got ${c.baseFilesPath()}');
    }

    c.id = 'test';

    if (c.baseFilesPath() != c.id) {
      fail('Expected ${c.id}, got ${c.baseFilesPath()}');
    }
  });

  group('CollectionIsBase', () {
    final List<_CollectionIsBase0> scenarios = <_CollectionIsBase0>[
      (typ: 'unknown', expected: false),
      (typ: collectionTypeBase, expected: true),
      (typ: collectionTypeView, expected: false),
      (typ: collectionTypeAuth, expected: false),
    ];

    for (final _CollectionIsBase0 s in scenarios) {
      test(s.typ, () async {
        final Collection c = Collection();
        c.type = s.typ;

        {
          final Object v = c.isBase();
          if (v != s.expected) {
            fail('Expected ${s.expected}, got $v');
          }
        }
      });
    }
  });

  group('CollectionIsView', () {
    final List<_CollectionIsView0> scenarios = <_CollectionIsView0>[
      (typ: 'unknown', expected: false),
      (typ: collectionTypeBase, expected: false),
      (typ: collectionTypeView, expected: true),
      (typ: collectionTypeAuth, expected: false),
    ];

    for (final _CollectionIsView0 s in scenarios) {
      test(s.typ, () async {
        final Collection c = Collection();
        c.type = s.typ;

        {
          final Object v = c.isView();
          if (v != s.expected) {
            fail('Expected ${s.expected}, got $v');
          }
        }
      });
    }
  });

  group('CollectionIsAuth', () {
    final List<_CollectionIsAuth0> scenarios = <_CollectionIsAuth0>[
      (typ: 'unknown', expected: false),
      (typ: collectionTypeBase, expected: false),
      (typ: collectionTypeView, expected: false),
      (typ: collectionTypeAuth, expected: true),
    ];

    for (final _CollectionIsAuth0 s in scenarios) {
      test(s.typ, () async {
        final Collection c = Collection();
        c.type = s.typ;

        {
          final Object v = c.isAuth();
          if (v != s.expected) {
            fail('Expected ${s.expected}, got $v');
          }
        }
      });
    }
  });

  group('CollectionPostScan', () {
    // Go sets the RawOptions field and checks the "%#v" dump of the struct. Dart reads the raw options JSON of the db row
    // in Collection.fromRow (that ends with postScan), so the same parts are checked on the fields.
    const String rawOptions =
        '{\n\t\t"viewQuery":"select 1",\n\t\t"authRule":"1=2"\n\t}';

    final List<_CollectionPostScan0> scenarios = <_CollectionPostScan0>[
      (
        typ: collectionTypeBase,
        rawOptions: rawOptions,
        expectedViewQuery: '',
        expectAuthRule: false,
      ),
      (
        typ: collectionTypeView,
        rawOptions: rawOptions,
        expectedViewQuery: 'select 1',
        expectAuthRule: false,
      ),
      (
        typ: collectionTypeAuth,
        rawOptions: rawOptions,
        expectedViewQuery: '',
        expectAuthRule: true,
      ),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final _CollectionPostScan0 s = scenarios[i];
      test(sprintf_('%d_%s', i, s.typ), () async {
        final QueryRows rows = QueryRows(
          <String>['id', 'type', 'options'],
          <List<Object?>>[
            <Object?>['test', s.typ, s.rawOptions],
          ],
        );
        final Collection c = Collection.fromRow(rows[0]);

        if (c.isNew()) {
          fail('Expected the collection to be marked as not new');
        }

        if (c.lastSavedPK() != 'test') {
          fail('Missing part lastSavedPK:"test", got ${c.lastSavedPK()}');
        }

        if (c.viewQuery != s.expectedViewQuery) {
          fail(
            'Expected ViewQuery "${s.expectedViewQuery}", got "${c.viewQuery}"',
          );
        }

        if ((c.authRule != null) != s.expectAuthRule) {
          fail(
            'Expected AuthRule set to be ${s.expectAuthRule}, got ${c.authRule}',
          );
        }
      });
    }
  });

  test('CollectionUnmarshalJSON', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final List<_CollectionUnmarshalJSON0> scenarios =
        <_CollectionUnmarshalJSON0>[
          (
            name: 'base new empty',
            raw: '{"type":"base","name":"test","listRule":"1=2","authRule":"1=3","viewQuery":"abc"}',
            collection: () {
              return Collection();
            },
            expected: <String>[
              '"type":"base"',
              '"id":"pbc_',
              '"name":"test"',
              '"listRule":"1=2"',
              '"fields":[',
              '"name":"id"',
              '"indexes":[]',
            ],
            notExpected: <String>['"authRule":"1=3"', '"viewQuery":"abc"'],
          ),
          (
            name: 'view new empty',
            raw: '{"type":"view","name":"test","listRule":"1=2","authRule":"1=3","viewQuery":"abc"}',
            collection: () {
              return Collection();
            },
            expected: <String>[
              '"type":"view"',
              '"id":"pbc_',
              '"name":"test"',
              '"listRule":"1=2"',
              '"fields":[]',
              '"viewQuery":"abc"',
              '"indexes":[]',
            ],
            notExpected: <String>['"authRule":"1=3"'],
          ),
          (
            name: 'auth new empty',
            raw: '{"type":"auth","name":"test","listRule":"1=2","authRule":"1=3","viewQuery":"abc"}',
            collection: () {
              return Collection();
            },
            expected: <String>[
              '"type":"auth"',
              '"id":"pbc_',
              '"name":"test"',
              '"listRule":"1=2"',
              '"authRule":"1=3"',
              '"fields":[',
              '"name":"id"',
            ],
            notExpected: <String>['"indexes":[]', '"viewQuery":"abc"'],
          ),
          (
            name: 'new but with set type (no default fields load)',
            raw: '{"type":"base","name":"test","listRule":"1=2","authRule":"1=3","viewQuery":"abc"}',
            collection: () {
              final Collection c = Collection();
              c.type = collectionTypeBase;
              return c;
            },
            expected: <String>[
              '"type":"base"',
              '"id":""',
              '"name":"test"',
              '"listRule":"1=2"',
              '"fields":[]',
            ],
            notExpected: <String>['"authRule":"1=3"', '"viewQuery":"abc"'],
          ),
          (
            name: 'existing (no default fields load)',
            raw: '{"type":"auth","name":"test","listRule":"1=2","authRule":"1=3","viewQuery":"abc"}',
            collection: () {
              final Collection c = app.findCollectionByNameOrId('demo1');
              return c;
            },
            expected: <String>[
              '"type":"auth"',
              '"name":"test"',
              '"listRule":"1=2"',
              '"authRule":"1=3"',
              '"fields":[',
              '"name":"id"',
            ],
            notExpected: <String>['"name":"tokenKey"', '"viewQuery":"abc"'],
          ),
        ];

    for (final _CollectionUnmarshalJSON0 s in scenarios) {
      await step(s.name, () async {
        final Collection collection = s.collection();

        collection.load(jsonDecode(s.raw) as Map<String, Object?>);

        final String rawResultStr = jsonEncode(collection.toJson());

        for (final String part in s.expected) {
          if (!rawResultStr.contains(part)) {
            fail('Missing expected $part in\n$rawResultStr');
          }
        }

        for (final String part in s.notExpected) {
          if (rawResultStr.contains(part)) {
            fail('Didn\'t expected $part in\n$rawResultStr');
          }
        }
      });
    }
  });

  group('CollectionSerialize', () {
    final List<_CollectionSerialize0> scenarios = <_CollectionSerialize0>[
      (
        name: 'base',
        collection: () {
          final Collection c = newCollection(collectionTypeBase, 'test');
          c.viewQuery = '1=1';
          c.oauth2.providers = <OAuth2ProviderConfig>[
            (OAuth2ProviderConfig()
              ..name = 'test1'
              ..clientId = 'test_client_id1'
              ..clientSecret = 'test_client_secret1'),
            (OAuth2ProviderConfig()
              ..name = 'test2'
              ..clientId = 'test_client_id2'
              ..clientSecret = 'test_client_secret2'),
          ];

          return c;
        },
        expected: <String>['"id":"pbc_', '"name":"test"', '"type":"base"'],
        notExpected: <String>[
          'verificationTemplate',
          'manageRule',
          'authRule',
          'secret',
          'oauth2',
          'clientId',
          'clientSecret',
          'viewQuery',
        ],
      ),
      (
        name: 'view',
        collection: () {
          final Collection c = newCollection(collectionTypeView, 'test');
          c.viewQuery = '1=1';
          c.oauth2.providers = <OAuth2ProviderConfig>[
            (OAuth2ProviderConfig()
              ..name = 'test1'
              ..clientId = 'test_client_id1'
              ..clientSecret = 'test_client_secret1'),
            (OAuth2ProviderConfig()
              ..name = 'test2'
              ..clientId = 'test_client_id2'
              ..clientSecret = 'test_client_secret2'),
          ];

          return c;
        },
        expected: <String>[
          '"id":"pbc_',
          '"name":"test"',
          '"type":"view"',
          '"viewQuery":"1=1"',
        ],
        notExpected: <String>[
          'verificationTemplate',
          'manageRule',
          'authRule',
          'secret',
          'oauth2',
          'clientId',
          'clientSecret',
        ],
      ),
      (
        name: 'auth',
        collection: () {
          final Collection c = newCollection(collectionTypeAuth, 'test');
          c.viewQuery = '1=1';
          c.oauth2.providers = <OAuth2ProviderConfig>[
            (OAuth2ProviderConfig()
              ..name = 'test1'
              ..clientId = 'test_client_id1'
              ..clientSecret = 'test_client_secret1'),
            (OAuth2ProviderConfig()
              ..name = 'test2'
              ..clientId = 'test_client_id2'
              ..clientSecret = 'test_client_secret2'),
          ];

          return c;
        },
        expected: <String>[
          '"id":"pbc_',
          '"name":"test"',
          '"type":"auth"',
          '"oauth2":{',
          '"providers":[{',
          '"clientId":"test_client_id1"',
          '"clientId":"test_client_id2"',
        ],
        notExpected: <String>['viewQuery', 'secret', 'clientSecret'],
      ),
    ];

    for (final _CollectionSerialize0 s in scenarios) {
      test(s.name, () async {
        final Collection collection = s.collection();

        final String rawStr = jsonEncode(
          collection.toJson(),
        ); // Go json.Marshal keeps the struct field order

        if (rawStr != collection.toString()) {
          fail(
            'Expected the same serialization, got\n${collection.toString()}\nVS\n$rawStr',
          );
        }

        for (final String part in s.expected) {
          if (!rawStr.contains(part)) {
            fail('Missing part $part in\n$rawStr');
          }
        }

        for (final String part in s.notExpected) {
          if (rawStr.contains(part)) {
            fail('Didn\'t expect part $part in\n$rawStr');
          }
        }
      });
    }
  });

  test('CollectionSerializeNotModifyingCache', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final Collection c = app.findCachedCollectionByNameOrId('users');

    jsonEncode(c.toJson());

    final Map<String, String> redactedFields = <String, String>{
      'AuthToken.Secret': c.authToken.secret,
      'FileToken.Secret': c.fileToken.secret,
      'PasswordResetToken.Secret': c.passwordResetToken.secret,
      'EmailChangeToken.Secret': c.emailChangeToken.secret,
      'VerificationToken.Secret': c.verificationToken.secret,
    };

    if (c.oauth2.providers.isEmpty) {
      fail('Expected at least one users OAuth2 provider, got 0');
    }
    for (final OAuth2ProviderConfig p in c.oauth2.providers) {
      redactedFields['${p.name}.ClientSecret'] = p.clientSecret;
    }

    for (final MapEntry<String, String> entry in redactedFields.entries) {
      final String k = entry.key;
      final String v = entry.value;
      await step(k, () async {
        if (v == '') {
          fail(
            'Expected the redacted field $k to remain unmodified after serialization, got empty value',
          );
        }
      });
    }
  });

  group('CollectionDBExport', () {
    final DateTimeValue date = parseDateTime('2024-07-01 01:02:03.456Z');

    final List<_CollectionDBExport0> scenarios = <_CollectionDBExport0>[
      (
        typ: 'unknown',
        expected: '{"createRule":"1=3","created":"2024-07-01 01:02:03.456Z","deleteRule":"1=5","fields":[{"help":"","hidden":false,"id":"f1_id","name":"f1","presentable":false,"required":false,"system":true,"type":"bool"},{"help":"","hidden":false,"id":"f2_id","name":"f2","presentable":false,"required":true,"system":false,"type":"bool"}],"id":"test_id","indexes":["CREATE INDEX idx1 on test_name(id)","CREATE INDEX idx2 on test_name(id)"],"listRule":"1=1","name":"test_name","options":"{}","system":true,"type":"unknown","updateRule":"1=4","updated":"2024-07-01 01:02:03.456Z","viewRule":"1=7"}',
      ),
      (
        typ: collectionTypeBase,
        expected: '{"createRule":"1=3","created":"2024-07-01 01:02:03.456Z","deleteRule":"1=5","fields":[{"help":"","hidden":false,"id":"f1_id","name":"f1","presentable":false,"required":false,"system":true,"type":"bool"},{"help":"","hidden":false,"id":"f2_id","name":"f2","presentable":false,"required":true,"system":false,"type":"bool"}],"id":"test_id","indexes":["CREATE INDEX idx1 on test_name(id)","CREATE INDEX idx2 on test_name(id)"],"listRule":"1=1","name":"test_name","options":"{}","system":true,"type":"base","updateRule":"1=4","updated":"2024-07-01 01:02:03.456Z","viewRule":"1=7"}',
      ),
      (
        typ: collectionTypeView,
        expected: '{"createRule":"1=3","created":"2024-07-01 01:02:03.456Z","deleteRule":"1=5","fields":[{"help":"","hidden":false,"id":"f1_id","name":"f1","presentable":false,"required":false,"system":true,"type":"bool"},{"help":"","hidden":false,"id":"f2_id","name":"f2","presentable":false,"required":true,"system":false,"type":"bool"}],"id":"test_id","indexes":["CREATE INDEX idx1 on test_name(id)","CREATE INDEX idx2 on test_name(id)"],"listRule":"1=1","name":"test_name","options":{"viewQuery":"select 1"},"system":true,"type":"view","updateRule":"1=4","updated":"2024-07-01 01:02:03.456Z","viewRule":"1=7"}',
      ),
      (
        typ: collectionTypeAuth,
        expected: '{"createRule":"1=3","created":"2024-07-01 01:02:03.456Z","deleteRule":"1=5","fields":[{"help":"","hidden":false,"id":"f1_id","name":"f1","presentable":false,"required":false,"system":true,"type":"bool"},{"help":"","hidden":false,"id":"f2_id","name":"f2","presentable":false,"required":true,"system":false,"type":"bool"}],"id":"test_id","indexes":["CREATE INDEX idx1 on test_name(id)","CREATE INDEX idx2 on test_name(id)"],"listRule":"1=1","name":"test_name","options":{"authRule":null,"manageRule":"1=6","authAlert":{"enabled":false,"emailTemplate":{"subject":"","body":""}},"oauth2":{"providers":[],"mappedFields":{"id":"","name":"","username":"","avatarURL":""},"enabled":false},"passwordAuth":{"enabled":false,"identityFields":[]},"mfa":{"enabled":false,"duration":0,"rule":""},"otp":{"enabled":false,"duration":0,"length":0,"emailTemplate":{"subject":"","body":""}},"authToken":{"duration":0},"passwordResetToken":{"duration":0},"emailChangeToken":{"duration":0},"verificationToken":{"duration":0},"fileToken":{"duration":0},"verificationTemplate":{"subject":"","body":""},"resetPasswordTemplate":{"subject":"","body":""},"confirmEmailChangeTemplate":{"subject":"","body":""}},"system":true,"type":"auth","updateRule":"1=4","updated":"2024-07-01 01:02:03.456Z","viewRule":"1=7"}',
      ),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final _CollectionDBExport0 s = scenarios[i];
      test(sprintf_('%d_%s', i, s.typ), () async {
        final TestApp app = await newTestApp();
        addTearDown(app.cleanup);
        final Collection c = Collection();
        c.type = s.typ;
        c.id = 'test_id';
        c.name = 'test_name';
        c.system = true;
        c.listRule = ('1=1');
        c.viewRule = ('1=2');
        c.createRule = ('1=3');
        c.updateRule = ('1=4');
        c.deleteRule = ('1=5');
        c.manageRule = ('1=6');
        c.viewRule = ('1=7');
        c.created = date;
        c.updated = date;
        c.indexes = <String>[
          'CREATE INDEX idx1 on test_name(id)',
          'CREATE INDEX idx2 on test_name(id)',
        ];
        c.viewQuery = 'select 1';
        c.fields.add(
          (BoolField()
            ..id = 'f1_id'
            ..name = 'f1'
            ..system = true),
        );
        c.fields.add(
          (BoolField()
            ..id = 'f2_id'
            ..name = 'f2'
            ..required = true),
        );
        // Go sets RawOptions here ("should be ignored"); there is no raw options field in Dart (the options are in the typed fields).

        final Map<String, Object?> result = c.dbExport(app);

        // Dart: the driver values of fields, indexes and the options of a view/auth collection are the JSON text for
        // the db, in Go they are JSON types that are marshaled as arrays/objects (the options keep the order of the
        // struct fields and are not sorted like the keys of a map)
        const String optionsMark = '__OPTIONS__';
        final String optionsText = result['options']! as String;
        final bool rawOptions = optionsText != '{}';
        final String raw = encodeJson(<String, Object?>{
          ...result,
          'fields': jsonDecode(result['fields']! as String),
          'indexes': jsonDecode(result['indexes']! as String),
          if (rawOptions) 'options': optionsMark,
        }).replaceFirst('"$optionsMark"', optionsText);

        {
          final Object str = raw;
          if (str != s.expected) {
            fail('Expected\n${s.expected}\ngot\n$str');
          }
        }
      });
    }
  });

  test('CollectionIndexHelpers', () async {
    void checkIndexes(List<String> indexes, List<String> expectedIndexes) {
      if (indexes.length != expectedIndexes.length) {
        fail(
          'Expected ${expectedIndexes.length} indexes, got ${indexes.length}\n$indexes',
        );
      }

      for (final String idx in expectedIndexes) {
        if (!indexes.contains(idx)) {
          fail('Missing index\n$idx\nin\n$indexes');
        }
      }
    }

    final Collection c = newBaseCollection('test');
    checkIndexes(c.indexes, <String>[]);

    c.addIndex('idx1', false, 'colA,colB', 'colA != 1');
    c.addIndex('idx2', true, 'colA', '');
    c.addIndex('idx3', false, 'colA', '');
    // should overwrite the previous one
    c.addIndex('idx3', false, 'colB', '');

    final String idx1 =
        'CREATE INDEX `idx1` ON `test` (colA,colB) WHERE colA != 1';
    final String idx2 = 'CREATE UNIQUE INDEX `idx2` ON `test` (colA)';
    final String idx3 = 'CREATE INDEX `idx3` ON `test` (colB)';

    checkIndexes(c.indexes, <String>[idx1, idx2, idx3]);

    // case-insensitive
    c.removeIndex('iDx2');
    // noop
    c.removeIndex('missing');

    checkIndexes(c.indexes, <String>[idx1, idx3]);

    final Map<String, String> expectedIndexes = <String, String>{
      'missing': '',
      'idx1': idx1,
      // the name is case insensitive
      'iDX3': idx3,
    };
    for (final MapEntry<String, String> entry in expectedIndexes.entries) {
      final String key = entry.key;
      final String expectedIdx = entry.value;
      final String idx = c.getIndex(key);
      if (idx != expectedIdx) {
        fail('Expected index $key to be\n$expectedIdx\ngot\n$idx');
      }
    }
  });

  group('CollectionDelete', () {
    final List<_CollectionDelete0> scenarios = <_CollectionDelete0>[
      (
        name: 'unsaved',
        collection: '',
        disableIntegrityChecks: false,
        expectError: true,
      ),
      (
        name: 'system',
        collection: collectionNameSuperusers,
        disableIntegrityChecks: false,
        expectError: true,
      ),
      (
        name: 'base with references',
        collection: 'demo1',
        disableIntegrityChecks: false,
        expectError: true,
      ),
      (
        name: 'base with references with disabled integrity checks',
        collection: 'demo1',
        disableIntegrityChecks: true,
        expectError: false,
      ),
      (
        name: 'base without references',
        collection: 'demo1',
        disableIntegrityChecks: false,
        expectError: true,
      ),
      (
        name: 'view with reference',
        collection: 'view1',
        disableIntegrityChecks: false,
        expectError: true,
      ),
      (
        name: 'view with references with disabled integrity checks',
        collection: 'view1',
        disableIntegrityChecks: true,
        expectError: false,
      ),
      (
        name: 'view without references',
        collection: 'view2',
        disableIntegrityChecks: true,
        expectError: false,
      ),
    ];

    for (final _CollectionDelete0 s in scenarios) {
      test(s.name, () async {
        Object? err;
        final TestApp app = await newTestApp();
        addTearDown(app.cleanup);

        final Collection col;

        if (s.collection == '') {
          col = newBaseCollection('test');
        } else {
          col = app.findCollectionByNameOrId(s.collection);
        }

        if (s.disableIntegrityChecks) {
          col.integrityChecks(!s.disableIntegrityChecks);
        }

        err = await errOf(() => app.delete(col));

        final bool hasErr = err != null;
        if (hasErr != s.expectError) {
          fail('Expected hasErr ${s.expectError}, got $hasErr ($err)');
        }

        final bool exists = app.hasTable(col.name);

        if (!col.isNew() && exists != hasErr) {
          fail('Expected HasTable $hasErr, got $exists');
        }

        if (!hasErr) {
          final Object? cacheErr = await errOf(
            () => app.findCachedCollectionByNameOrId(col.id),
          );
          if (cacheErr == null) {
            fail('Expected the collection to be removed from the cache.');
          }
        }
      });
    }
  });

  test('CollectionModelEventSync', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final List<Collection> testCollections = <Collection>[];
    for (int i = 0; i < 4; i++) {
      final Collection c = newBaseCollection('sync_test_$i');
      await app.save(c);
      testCollections.add(c);
    }

    ModelEvent createModelEvent() => ModelEvent()
      ..app = app
      ..type = 'test_a'
      ..model = testCollections[0];

    ModelErrorEvent createModelErrorEvent() =>
        ModelErrorEvent.from(createModelEvent(), Exception('error_a'));

    void changeCollectionEventBefore(CollectionEvent e) {
      e.type = 'test_b';
      e.collection = testCollections[1];
    }

    void modelEventFinalizerChange(ModelEvent e) {
      e.type = 'test_c';
      e.model = testCollections[2];
    }

    void changeCollectionEventAfter(CollectionEvent e) {
      e.type = 'test_d';
      e.collection = testCollections[3];
    }

    void expectedBeforeModelEventHandlerChecks(ModelEvent e) {
      expect(
        e.type,
        'test_a',
        reason: 'Expected type "test_a", got "${e.type}"',
      );
      expect(
        e.model!.pk(),
        testCollections[0].id,
        reason:
            'Expected collection with id "${testCollections[0].id}", got "${e.model!.pk()}" (0)',
      );
    }

    void expectedAfterModelEventHandlerChecks(ModelEvent e) {
      expect(
        e.type,
        'test_d',
        reason: 'Expected type "test_d", got "${e.type}"',
      );

      expect(
        e.model!.pk(),
        testCollections[3].id,
        reason:
            'Expected collection with id "${testCollections[3].id}", got "${e.model!.pk()}" (3)',
      );
    }

    void expectedBeforeCollectionEventHandlerChecks(CollectionEvent e) {
      expect(
        e.type,
        'test_a',
        reason: 'Expected type "test_a", got "${e.type}"',
      );
      expect(
        e.collection!.id,
        testCollections[0].id,
        reason:
            'Expected collection with id "${testCollections[0].id}", got "${e.collection!.id}" (2)',
      );
    }

    void expectedAfterCollectionEventHandlerChecks(CollectionEvent e) {
      expect(
        e.type,
        'test_c',
        reason: 'Expected type "test_c", got "${e.type}"',
      );

      expect(
        e.collection!.id,
        testCollections[2].id,
        reason:
            'Expected collection with id "${testCollections[2].id}", got "${e.collection!.id}" (2)',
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

    final Handler<CollectionEvent> collectionEventHandler =
        Handler<CollectionEvent>(
          priority: -999,
          func: (CollectionEvent e) async {
            expectedBeforeCollectionEventHandlerChecks(e);

            changeCollectionEventBefore(e);

            await e.next();

            expectedAfterCollectionEventHandlerChecks(e);

            changeCollectionEventAfter(e);
          },
        );

    final Handler<CollectionErrorEvent> collectionErrorEventHandler =
        Handler<CollectionErrorEvent>(
          priority: -999,
          func: (CollectionErrorEvent e) async {
            expectedBeforeCollectionEventHandlerChecks(e);
            expect(
              errText(e.error),
              'error_a',
              reason: 'Expected error "error_a", got "${e.error}"',
            );

            changeCollectionEventBefore(e);
            e.error = Exception('error_b');

            await e.next();

            expectedAfterCollectionEventHandlerChecks(e);
            expect(
              errText(e.error),
              'error_c',
              reason: 'Expected error "error_c", got "${e.error}"',
            );

            changeCollectionEventAfter(e);
            e.error = Exception('error_d');
          },
        );

    // OnModelValidate
    app.onCollectionValidate().bind(collectionEventHandler);
    app.onModelValidate().bind(modelEventHandler);
    await app.onModelValidate().trigger(
      createModelEvent(),
      modelEventFinalizer,
    );

    // OnModelCreate
    app.onCollectionCreate().bind(collectionEventHandler);
    app.onModelCreate().bind(modelEventHandler);
    await app.onModelCreate().trigger(createModelEvent(), modelEventFinalizer);

    // OnModelCreateExecute
    app.onCollectionCreateExecute().bind(collectionEventHandler);
    app.onModelCreateExecute().bind(modelEventHandler);
    await app.onModelCreateExecute().trigger(
      createModelEvent(),
      modelEventFinalizer,
    );

    // OnModelAfterCreateSuccess
    app.onCollectionAfterCreateSuccess().bind(collectionEventHandler);
    app.onModelAfterCreateSuccess().bind(modelEventHandler);
    await app.onModelAfterCreateSuccess().trigger(
      createModelEvent(),
      modelEventFinalizer,
    );

    // OnModelAfterCreateError
    app.onCollectionAfterCreateError().bind(collectionErrorEventHandler);
    app.onModelAfterCreateError().bind(modelErrorEventHandler);
    await app.onModelAfterCreateError().trigger(
      createModelErrorEvent(),
      modelErrorEventFinalizer,
    );

    // OnModelUpdate
    app.onCollectionUpdate().bind(collectionEventHandler);
    app.onModelUpdate().bind(modelEventHandler);
    await app.onModelUpdate().trigger(createModelEvent(), modelEventFinalizer);

    // OnModelUpdateExecute
    app.onCollectionUpdateExecute().bind(collectionEventHandler);
    app.onModelUpdateExecute().bind(modelEventHandler);
    await app.onModelUpdateExecute().trigger(
      createModelEvent(),
      modelEventFinalizer,
    );

    // OnModelAfterUpdateSuccess
    app.onCollectionAfterUpdateSuccess().bind(collectionEventHandler);
    app.onModelAfterUpdateSuccess().bind(modelEventHandler);
    await app.onModelAfterUpdateSuccess().trigger(
      createModelEvent(),
      modelEventFinalizer,
    );

    // OnModelAfterUpdateError
    app.onCollectionAfterUpdateError().bind(collectionErrorEventHandler);
    app.onModelAfterUpdateError().bind(modelErrorEventHandler);
    await app.onModelAfterUpdateError().trigger(
      createModelErrorEvent(),
      modelErrorEventFinalizer,
    );

    // OnModelDelete
    app.onCollectionDelete().bind(collectionEventHandler);
    app.onModelDelete().bind(modelEventHandler);
    await app.onModelDelete().trigger(createModelEvent(), modelEventFinalizer);

    // OnModelDeleteExecute
    app.onCollectionDeleteExecute().bind(collectionEventHandler);
    app.onModelDeleteExecute().bind(modelEventHandler);
    await app.onModelDeleteExecute().trigger(
      createModelEvent(),
      modelEventFinalizer,
    );

    // OnModelAfterDeleteSuccess
    app.onCollectionAfterDeleteSuccess().bind(collectionEventHandler);
    app.onModelAfterDeleteSuccess().bind(modelEventHandler);
    await app.onModelAfterDeleteSuccess().trigger(
      createModelEvent(),
      modelEventFinalizer,
    );

    // OnModelAfterDeleteError
    app.onCollectionAfterDeleteError().bind(collectionErrorEventHandler);
    app.onModelAfterDeleteError().bind(modelErrorEventHandler);
    await app.onModelAfterDeleteError().trigger(
      createModelErrorEvent(),
      modelErrorEventFinalizer,
    );
  });

  test('CollectionSaveModel', () async {
    final List<_CollectionSaveModel0> scenarios = <_CollectionSaveModel0>[
      (
        name: 'create - trigger validators',
        collection: (App app) async {
          final Collection c = newBaseCollection('!invalid');
          c.fields.add((TextField()..name = 'example'));
          c.addIndex('test_save_idx', false, 'example', '');
          return c;
        },
        expectError: true,
        expectColumns: <String>[],
      ),
      (
        name: 'update - trigger validators',
        collection: (App app) async {
          final Collection c = app.findCollectionByNameOrId('demo5');
          c.name = 'demo1';
          c.fields.add((TextField()..name = 'example'));
          c.fields.removeByName('file');
          c.addIndex('test_save_idx', false, 'example', '');
          return c;
        },
        expectError: true,
        expectColumns: <String>[],
      ),
      (
        name: 'create base collection',
        collection: (App app) async {
          final Collection c = newBaseCollection('new');

          c.type = '';

          c.fields.removeByName('id');
          c.fields.add((TextField()..name = 'example'));
          c.addIndex('test_save_idx', false, 'example', '');
          return c;
        },
        expectError: false,
        expectColumns: <String>['id', 'example'],
      ),
      (
        name: 'create auth collection',
        collection: (App app) async {
          final Collection c = newAuthCollection('new');

          c.fields.removeByName('id');

          c.fields.removeByName('email');
          c.fields.add((TextField()..name = 'example'));
          c.addIndex('test_save_idx', false, 'example', '');
          return c;
        },
        expectError: false,
        expectColumns: <String>[
          'id',
          'email',
          'tokenKey',
          'password',
          'verified',
          'emailVisibility',
          'example',
        ],
      ),
      (
        name: 'create view collection',
        collection: (App app) async {
          final Collection c = newViewCollection('new');

          c.fields.add((TextField()..name = 'ignored'));
          c.viewQuery = 'select 1 as id, 2 as example';
          return c;
        },
        expectError: false,
        expectColumns: <String>['id', 'example'],
      ),
      (
        name: 'update base collection',
        collection: (App app) async {
          final Collection c = app.findCollectionByNameOrId('demo5');
          c.fields.add((TextField()..name = 'example'));
          c.fields.removeByName('file');
          c.fields.getByName('total')!.name = 'total_updated';
          c.addIndex('test_save_idx', false, 'example', '');
          return c;
        },
        expectError: false,
        expectColumns: <String>[
          'id',
          'select_one',
          'select_many',
          'rel_one',
          'rel_many',
          'total_updated',
          'created',
          'updated',
          'example',
        ],
      ),
      (
        name: 'update auth collection',
        collection: (App app) async {
          final Collection c = app.findCollectionByNameOrId('clients');
          c.fields.add((TextField()..name = 'example'));
          c.fields.removeByName('file');
          c.fields.getByName('name')!.name = 'name_updated';
          c.addIndex('test_save_idx', false, 'example', '');
          return c;
        },
        expectError: false,
        expectColumns: <String>[
          'id',
          'email',
          'emailVisibility',
          'password',
          'tokenKey',
          'verified',
          'username',
          'name_updated',
          'created',
          'updated',
          'example',
        ],
      ),
      (
        name: 'update view collection',
        collection: (App app) async {
          final Collection c = app.findCollectionByNameOrId('view2');

          c.fields.add((TextField()..name = 'example'));
          c.viewQuery = 'select 1 as id, 2 as example';
          return c;
        },
        expectError: false,
        expectColumns: <String>['id', 'example'],
      ),
      (
        name: 'unset missing oauth2 mapped fields',
        collection: (App app) async {
          final Collection c = newAuthCollection('new');
          c.oauth2.enabled = true;

          c.oauth2.mappedFields = (OAuth2KnownFields()
            ..id = 'missing'
            ..name = 'missing'
            ..username = 'missing'
            ..avatarURL = 'missing');
          return c;
        },
        expectError: false,
        expectColumns: <String>[
          'id',
          'email',
          'emailVisibility',
          'password',
          'tokenKey',
          'verified',
        ],
      ),
    ];

    for (final _CollectionSaveModel0 s in scenarios) {
      await step(s.name, () async {
        final TestApp app = await newTestApp();
        addTearDown(app.cleanup);

        final Collection collection = await s.collection(app);

        final Object? saveErr = await errOf(() => app.save(collection));

        final bool hasErr = saveErr != null;
        if (hasErr != s.expectError) {
          fail('Expected hasErr $hasErr, got ${s.expectError} ($saveErr)');
        }

        if (hasErr) {
          return;
        }

        // the collection should always have an id after successful Save
        if (collection.id == '') {
          fail('Expected collection id to be set');
        }

        // the timestamp fields should be non-empty after successful Save
        if (collection.created.toString() == '') {
          fail('Expected collection created to be set');
        }
        if (collection.updated.toString() == '') {
          fail('Expected collection updated to be set');
        }

        // check if the records table was synced
        final bool hasTable = app.hasTable(collection.name);
        if (!hasTable) {
          fail('Expected records table ${collection.name} to be created');
        }

        // check if the records table has the fields fields
        final List<String> columns = app.tableColumns(collection.name);
        if (columns.length != s.expectColumns.length) {
          fail('Expected columns\n${s.expectColumns}\ngot\n$columns');
        }
        for (int i = 0; i < columns.length; i++) {
          final String c = columns[i];
          if (!s.expectColumns.contains(c)) {
            fail('[$i] Didn\'t expect record column $c');
          }
        }

        // make sure that all collection indexes exists
        final Map<String, String> indexes = app.tableIndexes(collection.name);
        if (indexes.length != collection.indexes.length) {
          fail(
            'Expected ${collection.indexes.length} indexes, got ${indexes.length}',
          );
        }
        for (final String idx in collection.indexes) {
          final Index parsed = parseIndex(idx);
          if (!indexes.containsKey(parsed.indexName)) {
            fail('Missing index $idx in\n$indexes');
          }
        }
      });
    }
  });

  test('CollectionSaveIndirectViewsUpdate', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final Collection collection = app.findCollectionByNameOrId('demo1');

    // update MaxSelect fields
    {
      final RelationField relMany =
          collection.fields.getByName('rel_many') as RelationField;
      relMany.maxSelect = 1;

      final FileField fileOne =
          collection.fields.getByName('file_one') as FileField;
      fileOne.maxSelect = 10;

      await app.save(collection);
    }

    // check view1 fields
    {
      final Collection view1 = app.findCollectionByNameOrId('view1');

      final RelationField relMany =
          view1.fields.getByName('rel_many') as RelationField;
      if (relMany.maxSelect != 1) {
        fail(
          'Expected view1.rel_many MaxSelect to be 1, got ${relMany.maxSelect}',
        );
      }

      final FileField fileOne = view1.fields.getByName('file_one') as FileField;
      if (fileOne.maxSelect != 10) {
        fail(
          'Expected view1.file_one MaxSelect to be 10, got ${fileOne.maxSelect}',
        );
      }
    }

    // check view2 fields
    {
      final Collection view2 = app.findCollectionByNameOrId('view2');

      final RelationField relMany =
          view2.fields.getByName('rel_many') as RelationField;
      if (relMany.maxSelect != 1) {
        fail(
          'Expected view2.rel_many MaxSelect to be 1, got ${relMany.maxSelect}',
        );
      }
    }
  });

  group('CollectionSaveViewWrapping', () {
    final String viewName = 'test_wrapping';

    // note: some of the queries use "limit 0" because the tested field value could be empty
    // which will trigger the extra sample records validation that are not important for this test
    final List<_CollectionSaveViewWrapping0> scenarios =
        <_CollectionSaveViewWrapping0>[
          (
            name: 'no wrapping - id field',
            query: 'select id, bool from demo1',
            expected: 'CREATE VIEW `test_wrapping` AS SELECT * FROM (select id, bool from demo1)',
          ),
          (
            name: 'no wrapping - text field',
            query: 'select text as id, bool from demo1 limit 0',
            expected: 'CREATE VIEW `test_wrapping` AS SELECT * FROM (select text as id, bool from demo1 limit 0)',
          ),
          (
            name: 'no wrapping - relation field',
            query: 'select rel_one as id, bool from demo1 limit 0',
            expected: 'CREATE VIEW `test_wrapping` AS SELECT * FROM (select rel_one as id, bool from demo1 limit 0)',
          ),
          (
            name: 'no wrapping - select field',
            query: 'select select_many as id, bool from demo1 limit 0',
            expected: 'CREATE VIEW `test_wrapping` AS SELECT * FROM (select select_many as id, bool from demo1 limit 0)',
          ),
          (
            name: 'no wrapping - email field',
            query: 'select email as id, bool from demo1 limit 0',
            expected: 'CREATE VIEW `test_wrapping` AS SELECT * FROM (select email as id, bool from demo1 limit 0)',
          ),
          (
            name: 'no wrapping - datetime field',
            query: 'select datetime as id, bool from demo1 limit 0',
            expected: 'CREATE VIEW `test_wrapping` AS SELECT * FROM (select datetime as id, bool from demo1 limit 0)',
          ),
          (
            name: 'no wrapping - url field',
            query: 'select url as id, bool from demo1 limit 0',
            expected: 'CREATE VIEW `test_wrapping` AS SELECT * FROM (select url as id, bool from demo1 limit 0)',
          ),
          (
            name: 'wrapping - bool field',
            query: 'select bool as id, text as txt, url from demo1 limit 0',
            expected: 'CREATE VIEW `test_wrapping` AS SELECT * FROM (SELECT CAST(`id` as TEXT) `id`,`txt`,`url` FROM (select bool as id, text as txt, url from demo1 limit 0))',
          ),
          (
            name: 'wrapping - bool field (different order)',
            query: 'select text as txt, url, bool as id from demo1 limit 0',
            expected: 'CREATE VIEW `test_wrapping` AS SELECT * FROM (SELECT `txt`,`url`,CAST(`id` as TEXT) `id` FROM (select text as txt, url, bool as id from demo1 limit 0))',
          ),
          (
            name: 'wrapping - json field',
            query: 'select json as id, text, url from demo1 limit 0',
            expected: 'CREATE VIEW `test_wrapping` AS SELECT * FROM (SELECT CAST(`id` as TEXT) `id`,`text`,`url` FROM (select json as id, text, url from demo1 limit 0))',
          ),
          (
            name: 'wrapping - numeric id',
            query: 'select 1 as id',
            expected: 'CREATE VIEW `test_wrapping` AS SELECT * FROM (SELECT CAST(`id` as TEXT) `id` FROM (select 1 as id))',
          ),
          (
            name: 'wrapping - expresion',
            query: 'select (\'test\') as id',
            expected: 'CREATE VIEW `test_wrapping` AS SELECT * FROM (SELECT CAST(`id` as TEXT) `id` FROM (select (\'test\') as id))',
          ),
          (
            name: 'no wrapping - cast as text',
            query: 'select cast(\'test\' as text) as id',
            expected: 'CREATE VIEW `test_wrapping` AS SELECT * FROM (select cast(\'test\' as text) as id)',
          ),
        ];

    for (final _CollectionSaveViewWrapping0 s in scenarios) {
      test(s.name, () async {
        final TestApp app = await newTestApp();
        addTearDown(app.cleanup);

        final Collection collection = newViewCollection(viewName);
        collection.viewQuery = s.query;

        await app.save(collection);

        final QueryRows rows = app
            .concurrentDB()
            .newQuery(
              'SELECT sql FROM sqlite_master WHERE type=\'view\' AND name={:name}',
            )
            .bind(<String, Object?>{'name': viewName})
            .rows();
        if (rows.isEmpty) {
          fail('Failed to retrieve view sql: no rows');
        }
        final String sql = rows.rows.first.first! as String;

        if (sql != s.expected) {
          fail('Expected query \n${s.expected}, \ngot \n$sql');
        }
      });
    }
  });

  test('CollectionSaveIndexesTableNameNormalization', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    Collection dummyCollection = newBaseCollection('new_test');
    dummyCollection.fields.add((TextField()..name = 'test'));
    dummyCollection.indexes = <String>[
      'create index `new_test_idx1` on `` (`test`) where 1=1',
      'create index `new_test_idx2` on `test` (`test`) where 1=2',
      'create index `new_test_idx3` on `someting_else` (`test`) where 1=3',
    ];

    await app.save(dummyCollection);

    // refetch a clean state
    dummyCollection = app.findCollectionByNameOrId(dummyCollection.name);

    if (dummyCollection.indexes.length != 3) {
      fail('Expected 3 indexes, got ${dummyCollection.indexes}');
    }

    for (final String raw in dummyCollection.indexes) {
      final Index parsed = parseIndex(raw);
      if (parsed.tableName != dummyCollection.name) {
        fail(
          'Expected all indexes to have tableName ${dummyCollection.name}, found ${parsed.tableName}:\n$raw',
        );
      }
    }
  });
}
