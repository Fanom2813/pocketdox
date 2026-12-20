// Ported from: core/collection_validate_test.go
import 'dart:async';

import 'package:pocketdox/src/core/record_model_superusers.dart';
import 'package:pocketdox/src/core/field_bool.dart';
import 'package:pocketdox/src/core/field_email.dart';
import 'package:pocketdox/src/core/field_password.dart';
import 'package:pocketdox/src/core/field_text.dart';
import 'package:pocketdox/src/core/db_model.dart';
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/field.dart';
import 'package:test/test.dart';

import '../support/request.dart';
import '../support/test_app.dart';
import '../support/validation_errors.dart';
import '../support/step.dart';

typedef _CollectionValidate0 = ({
  String name,
  FutureOr<Collection> Function(App app) collection,
  List<String> expectedErrors,
});

void main() {
  test('CollectionValidate', () async {
    final List<_CollectionValidate0> scenarios = <_CollectionValidate0>[
      (
        name: 'empty collection',
        collection: (App app) async {
          return Collection();
        },
        expectedErrors: <String>['id', 'name', 'type', 'fields'],
      ),
      (
        name: 'unknown type with all invalid fields',
        collection: (App app) async {
          final Collection c = Collection();
          c.id = 'invalid_id ?!@#\$';
          c.name = 'invalid_name ?!@#\$';
          c.type = 'invalid_type';
          c.listRule = ('missing = \'123\'');
          c.viewRule = ('missing = \'123\'');
          c.createRule = ('missing = \'123\'');
          c.updateRule = ('missing = \'123\'');
          c.deleteRule = ('missing = \'123\'');
          c.indexes = <String>['create index \'\' on \'\' ()'];

          c.viewQuery = 'invalid';

          c.authRule = ('missing = \'123\'');

          return c;
        },
        expectedErrors: <String>[
          'id',
          'name',
          'type',
          'indexes',
          'listRule',
          'viewRule',
          'createRule',
          'updateRule',
          'deleteRule',

          'fields',
        ],
      ),
      (
        name: 'base with invalid fields',
        collection: (App app) async {
          final Collection c = newBaseCollection('invalid_name ?!@#\$');
          c.indexes = <String>['create index \'\' on \'\' ()'];

          c.viewQuery = 'invalid';

          c.authRule = ('missing = \'123\'');

          return c;
        },
        expectedErrors: <String>['name', 'indexes'],
      ),
      (
        name: 'view with invalid fields',
        collection: (App app) async {
          final Collection c = newViewCollection('invalid_name ?!@#\$');
          c.indexes = <String>['create index \'\' on \'\' ()'];

          c.viewQuery = 'invalid';

          c.authRule = ('missing = \'123\'');

          return c;
        },
        expectedErrors: <String>['indexes', 'name', 'fields', 'viewQuery'],
      ),
      (
        name: 'auth with invalid fields',
        collection: (App app) async {
          final Collection c = newAuthCollection('invalid_name ?!@#\$');
          c.indexes = <String>['create index \'\' on \'\' ()'];

          c.viewQuery = 'invalid';
          c.authRule = ('missing = \'123\'');

          return c;
        },
        expectedErrors: <String>['indexes', 'name', 'authRule'],
      ),
      (
        name: 'empty type',
        collection: (App app) async {
          final Collection c = newBaseCollection('test');
          c.type = '';
          return c;
        },
        expectedErrors: <String>['type'],
      ),
      (
        name: 'unknown type',
        collection: (App app) async {
          final Collection c = newBaseCollection('test');
          c.type = 'unknown';
          return c;
        },
        expectedErrors: <String>['type'],
      ),
      (
        name: 'base type',
        collection: (App app) async {
          final Collection c = newBaseCollection('test');
          return c;
        },
        expectedErrors: <String>[],
      ),
      (
        name: 'view type',
        collection: (App app) async {
          final Collection c = newViewCollection('test');
          c.viewQuery = 'select 1 as id';
          return c;
        },
        expectedErrors: <String>[],
      ),
      (
        name: 'auth type',
        collection: (App app) async {
          final Collection c = newAuthCollection('test');
          return c;
        },
        expectedErrors: <String>[],
      ),
      (
        name: 'changing type',
        collection: (App app) async {
          final Collection c = app.findCollectionByNameOrId('users');
          c.type = collectionTypeBase;
          return c;
        },
        expectedErrors: <String>['type'],
      ),
      (
        name: 'change from system to regular',
        collection: (App app) async {
          final Collection c = app.findCollectionByNameOrId(
            collectionNameSuperusers,
          );
          c.system = false;
          return c;
        },
        expectedErrors: <String>['system'],
      ),
      (
        name: 'change from regular to system',
        collection: (App app) async {
          final Collection c = app.findCollectionByNameOrId('demo1');
          c.system = true;
          return c;
        },
        expectedErrors: <String>['system'],
      ),
      (
        name: 'create system',
        collection: (App app) async {
          final Collection c = newBaseCollection('new_system');
          c.system = true;
          return c;
        },
        expectedErrors: <String>[],
      ),
      (
        name: 'empty id',
        collection: (App app) async {
          final Collection c = newBaseCollection('test');
          c.id = '';
          return c;
        },
        expectedErrors: <String>['id'],
      ),
      (
        name: 'invalid id',
        collection: (App app) async {
          final Collection c = newBaseCollection('test');
          c.id = '!invalid';
          return c;
        },
        expectedErrors: <String>['id'],
      ),
      (
        name: 'existing id',
        collection: (App app) async {
          final Collection c = newBaseCollection('test');
          c.id = '_pb_users_auth_';
          return c;
        },
        expectedErrors: <String>['id'],
      ),
      (
        name: 'changing id',
        collection: (App app) async {
          final Collection c = app.findCollectionByNameOrId('demo3');
          c.id = 'anything';
          return c;
        },
        expectedErrors: <String>['id'],
      ),
      (
        name: 'valid id',
        collection: (App app) async {
          final Collection c = newBaseCollection('test');
          c.id = 'anything';
          return c;
        },
        expectedErrors: <String>[],
      ),
      (
        name: 'empty name',
        collection: (App app) async {
          final Collection c = newBaseCollection('');
          c.id = 'test';
          return c;
        },
        expectedErrors: <String>['name'],
      ),
      (
        name: 'invalid name',
        collection: (App app) async {
          final Collection c = newBaseCollection('!invalid');
          return c;
        },
        expectedErrors: <String>['name'],
      ),
      (
        name: 'name with _via_',
        collection: (App app) async {
          final Collection c = newBaseCollection('a_via_b');
          return c;
        },
        expectedErrors: <String>['name'],
      ),
      (
        name: 'create with existing collection name',
        collection: (App app) async {
          final Collection c = newBaseCollection('demo1');
          return c;
        },
        expectedErrors: <String>['name'],
      ),
      (
        name: 'create with existing internal table name',
        collection: (App app) async {
          final Collection c = newBaseCollection('_collections');
          return c;
        },
        expectedErrors: <String>['name'],
      ),
      (
        name: 'update with existing collection name',
        collection: (App app) async {
          final Collection c = app.findCollectionByNameOrId('users');
          c.name = 'demo1';
          return c;
        },
        expectedErrors: <String>['name'],
      ),
      (
        name: 'update with existing internal table name',
        collection: (App app) async {
          final Collection c = app.findCollectionByNameOrId('users');
          c.name = '_collections';
          return c;
        },
        expectedErrors: <String>['name'],
      ),
      (
        name: 'system collection name change',
        collection: (App app) async {
          final Collection c = app.findCollectionByNameOrId(
            collectionNameSuperusers,
          );
          c.name = 'superusers_new';
          return c;
        },
        expectedErrors: <String>['name'],
      ),
      (
        name: 'create with valid name',
        collection: (App app) async {
          final Collection c = newBaseCollection('new_col');
          return c;
        },
        expectedErrors: <String>[],
      ),
      (
        name: 'update with valid name',
        collection: (App app) async {
          final Collection c = app.findCollectionByNameOrId('demo1');
          c.name = 'demo1_new';
          return c;
        },
        expectedErrors: <String>[],
      ),
      (
        name: 'invalid base rules',
        collection: (App app) async {
          final Collection c = newBaseCollection('new');
          c.listRule = ('!invalid');
          c.viewRule = ('missing = 123');
          c.createRule = ('id = 123 && missing = 456');
          c.updateRule = ('@request.body.missing:changed = false');
          c.deleteRule = ('(id=123');
          return c;
        },
        expectedErrors: <String>[
          'listRule',
          'viewRule',
          'createRule',
          'updateRule',
          'deleteRule',
        ],
      ),
      (
        name: 'valid base rules',
        collection: (App app) async {
          final Collection c = newBaseCollection('new');

          c.fields.add((TextField()..name = 'f1'));
          c.listRule = ('');
          c.viewRule = ('f1 = 123');
          c.createRule = ('id = 123 && f1 = 456');
          c.updateRule = ('(id = 123 && @request.body.f1:changed = false)');
          c.deleteRule = ('f1 = 123');
          return c;
        },
        expectedErrors: <String>[],
      ),
      (
        name: 'view with non-nil create/update/delete rules',
        collection: (App app) async {
          final Collection c = newViewCollection('new');
          c.viewQuery = 'select 1 as id, \'text\' as f1';
          c.listRule = ('id = 123');
          c.viewRule = ('f1 = 456');
          c.createRule = ('');
          c.updateRule = ('');
          c.deleteRule = ('');
          return c;
        },
        expectedErrors: <String>['createRule', 'updateRule', 'deleteRule'],
      ),
      (
        name: 'view with nil create/update/delete rules',
        collection: (App app) async {
          final Collection c = newViewCollection('new');
          c.viewQuery = 'select 1 as id, \'text\' as f1';
          c.listRule = ('id = 1');
          c.viewRule = ('f1 = 456');
          return c;
        },
        expectedErrors: <String>[],
      ),
      (
        name: 'changing api rules',
        collection: (App app) async {
          final Collection c = app.findCollectionByNameOrId('users');

          c.fields.add((TextField()..name = 'f1'));
          c.listRule = ('id = 1');
          c.viewRule = ('f1 = 456');
          c.createRule = ('id = 123 && f1 = 456');
          c.updateRule = ('(id = 123)');
          c.deleteRule = ('f1 = 123');
          return c;
        },
        expectedErrors: <String>[],
      ),
      (
        name: 'changing system collection api rules',
        collection: (App app) async {
          final Collection c = app.findCollectionByNameOrId(
            collectionNameSuperusers,
          );
          c.listRule = ('1 = 1');
          c.viewRule = ('1 = 1');
          c.createRule = ('1 = 1');
          c.updateRule = ('1 = 1');
          c.deleteRule = ('1 = 1');
          c.manageRule = ('1 = 1');
          c.authRule = ('1 = 1');
          return c;
        },
        expectedErrors: <String>[
          'listRule',
          'viewRule',
          'createRule',
          'updateRule',
          'deleteRule',
          'manageRule',
          'authRule',
        ],
      ),
      (
        name: 'invalid index expression',
        collection: (App app) async {
          final Collection c = app.findCollectionByNameOrId('demo1');
          c.indexes = <String>[
            'create index invalid',

            'create index idx_test_demo2 on anything (text)',
          ];
          return c;
        },
        expectedErrors: <String>['indexes'],
      ),
      (
        name: 'index name used in other table',
        collection: (App app) async {
          final Collection c = app.findCollectionByNameOrId('demo1');
          c.indexes = <String>[
            'create index `idx_test_demo1` on demo1 (id)',

            'create index `__pb_USERS_auth__username_idx` on anything (text)',
          ];
          return c;
        },
        expectedErrors: <String>['indexes'],
      ),
      (
        name: 'duplicated index names',
        collection: (App app) async {
          final Collection c = app.findCollectionByNameOrId('demo1');
          c.indexes = <String>[
            'create index idx_test_demo1 on demo1 (id)',
            'create index idx_test_demo1 on anything (text)',
          ];
          return c;
        },
        expectedErrors: <String>['indexes'],
      ),
      (
        name: 'duplicated index definitions',
        collection: (App app) async {
          final Collection c = app.findCollectionByNameOrId('demo1');
          c.indexes = <String>[
            'create index idx_test_demo1 on demo1 (id)',
            'create index idx_test_demo2 on demo1 (id)',
          ];
          return c;
        },
        expectedErrors: <String>['indexes'],
      ),
      (
        name: 'try to add index to a view collection',
        collection: (App app) async {
          final Collection c = app.findCollectionByNameOrId('view1');
          c.indexes = <String>['create index idx_test_view1 on view1 (id)'];
          return c;
        },
        expectedErrors: <String>['indexes'],
      ),
      (
        name: 'replace old with new indexes',
        collection: (App app) async {
          final Collection c = app.findCollectionByNameOrId('demo1');
          c.indexes = <String>[
            'create index idx_test_demo1 on demo1 (id)',

            'create index idx_test_demo2 on anything (text)',
          ];
          return c;
        },
        expectedErrors: <String>[],
      ),
      (
        name: 'old + new indexes',
        collection: (App app) async {
          final Collection c = app.findCollectionByNameOrId('demo1');
          c.indexes = <String>[
            'CREATE INDEX `_wsmn24bux7wo113_created_idx` ON `demo1` (`created`)',
            'create index idx_test_demo1 on anything (id)',
          ];
          return c;
        },
        expectedErrors: <String>[],
      ),
      (
        name: 'index for missing field',
        collection: (App app) async {
          final Collection c = app.findCollectionByNameOrId('demo1');
          c.indexes = <String>[
            'create index idx_test_demo1 on anything (missing)',
          ];
          return c;
        },
        expectedErrors: <String>[],
      ),
      (
        name: 'auth collection with missing required unique indexes',
        collection: (App app) async {
          final Collection c = newAuthCollection('new_auth');
          c.indexes = <String>[];
          return c;
        },
        expectedErrors: <String>['indexes', 'passwordAuth'],
      ),
      (
        name: 'auth collection with non-unique required indexes',
        collection: (App app) async {
          final Collection c = newAuthCollection('new_auth');
          c.indexes = <String>[
            'create index test_idx1 on new_auth (tokenKey)',
            'create index test_idx2 on new_auth (email)',
          ];
          return c;
        },
        expectedErrors: <String>['indexes', 'passwordAuth'],
      ),
      (
        name: 'auth collection with unique required indexes',
        collection: (App app) async {
          final Collection c = newAuthCollection('new_auth');
          c.indexes = <String>[
            'create unique index test_idx1 on new_auth (tokenKey)',
            'create unique index test_idx2 on new_auth (email)',
          ];
          return c;
        },
        expectedErrors: <String>[],
      ),
      (
        name: 'removing index on system field',
        collection: (App app) async {
          Collection demo2 = app.findCollectionByNameOrId('demo2');
          demo2.fields.getByName('title')!.system = true;
          await app.save(demo2);
          demo2 = app.findCollectionByNameOrId('demo2');
          demo2.removeIndex('idx_unique_demo2_title');

          return demo2;
        },
        expectedErrors: <String>['indexes'],
      ),
      (
        name: 'changing partial constraint of existing index on system field',
        collection: (App app) async {
          Collection demo2 = app.findCollectionByNameOrId('demo2');
          demo2.fields.getByName('title')!.system = true;
          await app.save(demo2);
          demo2 = app.findCollectionByNameOrId('demo2');
          demo2.removeIndex('idx_unique_demo2_title');
          demo2.addIndex('idx_new_demo2_title', true, 'title', '1 = 1');

          return demo2;
        },
        expectedErrors: <String>[],
      ),
      (
        name: 'changing column sort and collate of existing index on system field',
        collection: (App app) async {
          Collection demo2 = app.findCollectionByNameOrId('demo2');
          demo2.fields.getByName('title')!.system = true;
          await app.save(demo2);
          demo2 = app.findCollectionByNameOrId('demo2');
          demo2.removeIndex('idx_unique_demo2_title');
          demo2.addIndex(
            'idx_new_demo2_title',
            true,
            'title COLLATE test ASC',
            '',
          );

          return demo2;
        },
        expectedErrors: <String>[],
      ),
      (
        name: 'adding new column to index on system field',
        collection: (App app) async {
          Collection demo2 = app.findCollectionByNameOrId('demo2');
          demo2.fields.getByName('title')!.system = true;
          await app.save(demo2);
          demo2 = app.findCollectionByNameOrId('demo2');
          demo2.removeIndex('idx_unique_demo2_title');
          demo2.addIndex('idx_new_title', false, 'title, id', '');

          return demo2;
        },
        expectedErrors: <String>['indexes'],
      ),
      (
        name: 'changing index type on system field',
        collection: (App app) async {
          Collection demo2 = app.findCollectionByNameOrId('demo2');
          demo2.fields.getByName('title')!.system = true;
          await app.save(demo2);
          demo2 = app.findCollectionByNameOrId('demo2');
          demo2.removeIndex('idx_unique_demo2_title');
          demo2.addIndex('idx_new_title', false, 'title', '1=1');

          return demo2;
        },
        expectedErrors: <String>['indexes'],
      ),
      (
        name: 'changing index on non-system field',
        collection: (App app) async {
          Collection demo2 = app.findCollectionByNameOrId('demo2');
          demo2.removeIndex('idx_demo2_active');
          demo2.addIndex('idx_demo2_active', true, 'active', '1 = 1');

          return demo2;
        },
        expectedErrors: <String>[],
      ),
      (
        name: 'empty fields',
        collection: (App app) async {
          final Collection c = newBaseCollection('new_auth');

          c.fields = FieldsList(<Field>[]);
          return c;
        },
        expectedErrors: <String>['fields'],
      ),
      (
        name: 'no id primay key field',
        collection: (App app) async {
          final Collection c = newBaseCollection('new_auth');
          c.fields = FieldsList(<Field>[TextField()..name = 'id']);
          return c;
        },
        expectedErrors: <String>['fields'],
      ),
      (
        name: 'with id primay key field',
        collection: (App app) async {
          final Collection c = newBaseCollection('new_auth');
          c.fields = FieldsList(<Field>[
            (TextField()
              ..name = 'id'
              ..primaryKey = true
              ..required = true
              ..pattern = '\\w+'),
          ]);
          return c;
        },
        expectedErrors: <String>[],
      ),
      (
        name: 'duplicated field names',
        collection: (App app) async {
          final Collection c = newBaseCollection('new_auth');
          c.fields = FieldsList(<Field>[
            (TextField()
              ..name = 'id'
              ..primaryKey = true
              ..required = true
              ..pattern = '\\w+'),

            (TextField()
              ..id = 'f1'
              ..name = 'Test'),
            (BoolField()
              ..id = 'f2'
              ..name = 'test'),
          ]);
          return c;
        },
        expectedErrors: <String>['fields'],
      ),
      (
        name: 'changing field type',
        collection: (App app) async {
          final Collection c = app.findCollectionByNameOrId('demo1');
          final Field? f = c.fields.getByName('text');
          c.fields.add(
            (BoolField()
              ..id = f!.id
              ..name = f.name),
          );
          return c;
        },
        expectedErrors: <String>['fields'],
      ),
      (
        name: 'renaming system field',
        collection: (App app) async {
          final Collection c = app.findCollectionByNameOrId(
            collectionNameAuthOrigins,
          );
          final Field? f = c.fields.getByName('fingerprint');
          f!.name = 'fingerprint_new';
          return c;
        },
        expectedErrors: <String>['fields'],
      ),
      (
        name: 'deleting system field',
        collection: (App app) async {
          final Collection c = app.findCollectionByNameOrId(
            collectionNameAuthOrigins,
          );
          c.fields.removeByName('fingerprint');
          return c;
        },
        expectedErrors: <String>['fields'],
      ),
      (
        name: 'invalid field setting',
        collection: (App app) async {
          final Collection c = newBaseCollection('test_new');
          c.fields.add(
            (TextField()
              ..name = 'f1'
              ..min = -10),
          );
          return c;
        },
        expectedErrors: <String>['fields'],
      ),
      (
        name: 'valid field setting',
        collection: (App app) async {
          final Collection c = newBaseCollection('test_new');
          c.fields.add(
            (TextField()
              ..name = 'f1'
              ..min = 10),
          );
          return c;
        },
        expectedErrors: <String>[],
      ),
      (
        name: 'fields view changes should be ignored',
        collection: (App app) async {
          final Collection c = app.findCollectionByNameOrId('view1');
          c.fields = FieldsList(<Field>[]);
          return c;
        },
        expectedErrors: <String>[],
      ),
      (
        name: 'with reserved auth only field name (passwordConfirm)',
        collection: (App app) async {
          final Collection c = newAuthCollection('new_auth');
          c.fields.add((TextField()..name = 'passwordConfirm'));
          return c;
        },
        expectedErrors: <String>['fields'],
      ),
      (
        name: 'with reserved auth only field name (oldPassword)',
        collection: (App app) async {
          final Collection c = newAuthCollection('new_auth');
          c.fields.add((TextField()..name = 'oldPassword'));
          return c;
        },
        expectedErrors: <String>['fields'],
      ),
      (
        name: 'with invalid password auth field options (1)',
        collection: (App app) async {
          final Collection c = newAuthCollection('new_auth');
          c.fields.add(
            (TextField()
              ..name = 'password'
              ..system = true
              ..hidden = true),
          );
          return c;
        },
        expectedErrors: <String>['fields'],
      ),
      (
        name: 'with valid password auth field options (2)',
        collection: (App app) async {
          final Collection c = newAuthCollection('new_auth');
          c.fields.add(
            (PasswordField()
              ..name = 'password'
              ..system = true
              ..hidden = true),
          );
          return c;
        },
        expectedErrors: <String>[],
      ),
      (
        name: 'with invalid tokenKey auth field options (1)',
        collection: (App app) async {
          final Collection c = newAuthCollection('new_auth');
          c.fields.add(
            (TextField()
              ..name = 'tokenKey'
              ..system = true),
          );
          return c;
        },
        expectedErrors: <String>['fields'],
      ),
      (
        name: 'with valid tokenKey auth field options (2)',
        collection: (App app) async {
          final Collection c = newAuthCollection('new_auth');
          c.fields.add(
            (TextField()
              ..name = 'tokenKey'
              ..system = true
              ..hidden = true),
          );
          return c;
        },
        expectedErrors: <String>[],
      ),
      (
        name: 'with invalid email auth field options (1)',
        collection: (App app) async {
          final Collection c = newAuthCollection('new_auth');
          c.fields.add(
            (TextField()
              ..name = 'email'
              ..system = true),
          );
          return c;
        },
        expectedErrors: <String>['fields'],
      ),
      (
        name: 'with valid email auth field options (2)',
        collection: (App app) async {
          final Collection c = newAuthCollection('new_auth');
          c.fields.add(
            (EmailField()
              ..name = 'email'
              ..system = true),
          );
          return c;
        },
        expectedErrors: <String>[],
      ),
      (
        name: 'with invalid verified auth field options (1)',
        collection: (App app) async {
          final Collection c = newAuthCollection('new_auth');
          c.fields.add(
            (TextField()
              ..name = 'verified'
              ..system = true),
          );
          return c;
        },
        expectedErrors: <String>['fields'],
      ),
      (
        name: 'with valid verified auth field options (2)',
        collection: (App app) async {
          final Collection c = newAuthCollection('new_auth');
          c.fields.add(
            (BoolField()
              ..name = 'verified'
              ..system = true),
          );
          return c;
        },
        expectedErrors: <String>[],
      ),
    ];

    for (final _CollectionValidate0 s in scenarios) {
      await step(s.name, () async {
        final TestApp app = await newTestApp();
        addTearDown(app.cleanup);

        final Model collection = await s.collection(app);

        final Object? result = await errOf(() => app.validate(collection));

        testValidationErrors(result, s.expectedErrors);
      });
    }
  });
}
