// Partial port of: plugins/migratecmd/migratecmd_test.go (missing: the Go migration templates, "go" lang scenarios)
//
// Dox only generates JavaScript migrations (see lib/src/plugins/migratecmd/templates.dart), so only the
// TemplateLangJS scenarios are ported; the Go templates are intentionally not ported.
//
// Go triggers the collection request hooks with a hand-made core.RequestEvent. A RequestEvent of this port needs a
// real Dox request, so each scenario body runs inside a probe route (registered in beforeTestFunc), like in
// test/tools/router/event_test.dart.
import 'dart:io';

import 'package:dox_core/testing.dart' show TestResponse;
import 'package:path/path.dart' as p;
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/core/field_bool.dart';
import 'package:pocketdox/src/core/field_number.dart';
import 'package:pocketdox/src/core/field_text.dart';
import 'package:pocketdox/src/plugins/migratecmd/migratecmd.dart';
import 'package:test/test.dart';

import '../../support/api_scenario.dart';
import '../../support/test_app.dart';

typedef _Send = Future<TestResponse> Function(
  String method,
  String url, {
  Object? body,
  Map<String, String> headers,
});

/// Runs the body of a Go scenario (`setup`, plugin registration, `run` with a mock request event) and then checks
/// the generated migration file (or that there is none when [expectedTemplate] is null).
void _automigrateTest(
  String name, {
  Future<void> Function(TestApp app)? setup,
  required Future<void> Function(App app, RequestEvent e) run,
  String? expectedName,
  String? expectedTemplate,
}) {
  late String migrationsDir;
  Object? runError;

  ApiScenario(
    name: name,
    beforeTestFunc: (TestApp app, ServeEvent e) async {
      migrationsDir = p.join(app.dataDir(), '_test_migrations');

      await setup?.call(app);

      registerMigrateCmd(
        app,
        null,
        MigrateCmdConfig(automigrate: true, dir: migrationsDir),
      );

      e.router.get('/probe', (RequestEvent e) async {
        try {
          await run(e.app, e);
        } on Object catch (err) {
          runError = err;
        }
        return e.noContent(204);
      });
    },
    sequenceFunc: (TestApp app, _Send send) async {
      final TestResponse res = await send('GET', '/probe');
      expect(res.status, 204);
      expect(runError, isNull, reason: 'Failed to run the scenario: $runError');

      final Directory dir = Directory(migrationsDir);

      if (expectedTemplate == null) {
        final List<FileSystemEntity> files = dir.existsSync()
            ? dir.listSync()
            : <FileSystemEntity>[];
        expect(
          files,
          isEmpty,
          reason: 'Expected 0 files to be generated, got ${files.length}',
        );
        return;
      }

      expect(
        dir.existsSync(),
        isTrue,
        reason: 'Expected migrationsDir to be created',
      );

      final List<FileSystemEntity> files = dir.listSync();
      expect(
        files,
        hasLength(1),
        reason: 'Expected 1 file to be generated, got ${files.length}: $files',
      );

      expect(
        p.basename(files.first.path),
        contains(expectedName!),
        reason: 'Expected filename to contains "$expectedName"',
      );

      final String contentStr = (await File(
        files.first.path,
      ).readAsString()).trim();

      // replace @TEST_RANDOM placeholder with a regex pattern
      final RegExp expected = RegExp(
        '^${RegExp.escape(expectedTemplate.trim()).replaceAll('@TEST_RANDOM', r'\w+')}\$',
      );
      expect(
        expected.hasMatch(contentStr),
        isTrue,
        reason: 'Expected template \n$expectedTemplate \ngot \n$contentStr',
      );
    },
  ).test();
}

/// the request mock of the Go tests
CollectionRequestEvent _collectionEvent(
  RequestEvent e,
  Collection collection,
) => CollectionRequestEvent(e)..collection = collection;

void _ignoredConfigs(Collection collection, String secretChar) {
  //  should be ignored
  collection.oauth2.providers = <OAuth2ProviderConfig>[
    OAuth2ProviderConfig()
      ..name = 'gitlab'
      ..clientId = 'abc'
      ..clientSecret = '123',
  ];
  final String testSecret = secretChar * 30;
  collection.authToken.secret = testSecret;
  collection.fileToken.secret = testSecret;
  collection.emailChangeToken.secret = testSecret;
  collection.passwordResetToken.secret = testSecret;
  collection.verificationToken.secret = testSecret;
}

const String _createTemplateJS = r'''
/// <reference path="../pb_data/types.d.ts" />
migrate((app) => {
  const collection = new Collection({
    "authAlert": {
      "emailTemplate": {
        "body": "<p>Hello,</p>\n<p>We noticed a login to your {APP_NAME} account from a new location:</p>\n<p><em>{ALERT_INFO}</em></p>\n<p><strong>If this wasn't you, you should immediately change your {APP_NAME} account password to revoke access from all other locations.</strong></p>\n<p>If this was you, you may disregard this email.</p>\n<p>\n  Thanks,<br/>\n  {APP_NAME} team\n</p>",
        "subject": "Login from a new location"
      },
      "enabled": true
    },
    "authRule": "",
    "authToken": {
      "duration": 432000
    },
    "confirmEmailChangeTemplate": {
      "body": "<p>Hello,</p>\n<p>Click on the button below to confirm your new email address.</p>\n<p>\n  <a class=\"btn\" href=\"{APP_URL}/_/#/auth/confirm-email-change/{TOKEN}\" target=\"_blank\" rel=\"noopener\">Confirm new email</a>\n</p>\n<p><i>If you didn't ask to change your email address, please ignore this email.</i></p>\n<p>\n  Thanks,<br/>\n  {APP_NAME} team\n</p>",
      "subject": "Confirm your {APP_NAME} new email address"
    },
    "createRule": null,
    "deleteRule": null,
    "emailChangeToken": {
      "duration": 1800
    },
    "fields": [
      {
        "autogeneratePattern": "[a-z0-9]{15}",
        "help": "",
        "hidden": false,
        "id": "text@TEST_RANDOM",
        "max": 15,
        "min": 15,
        "name": "id",
        "pattern": "^[a-z0-9]+$",
        "presentable": false,
        "primaryKey": true,
        "required": true,
        "system": true,
        "type": "text"
      },
      {
        "cost": 0,
        "help": "",
        "hidden": true,
        "id": "password@TEST_RANDOM",
        "max": 0,
        "min": 8,
        "name": "password",
        "pattern": "",
        "presentable": false,
        "required": true,
        "system": true,
        "type": "password"
      },
      {
        "autogeneratePattern": "[a-zA-Z0-9]{50}",
        "help": "",
        "hidden": true,
        "id": "text@TEST_RANDOM",
        "max": 60,
        "min": 30,
        "name": "tokenKey",
        "pattern": "",
        "presentable": false,
        "primaryKey": false,
        "required": true,
        "system": true,
        "type": "text"
      },
      {
        "exceptDomains": [],
        "help": "",
        "hidden": false,
        "id": "email@TEST_RANDOM",
        "name": "email",
        "onlyDomains": [],
        "presentable": false,
        "required": true,
        "system": true,
        "type": "email"
      },
      {
        "help": "",
        "hidden": false,
        "id": "bool@TEST_RANDOM",
        "name": "emailVisibility",
        "presentable": false,
        "required": false,
        "system": true,
        "type": "bool"
      },
      {
        "help": "",
        "hidden": false,
        "id": "bool@TEST_RANDOM",
        "name": "verified",
        "presentable": false,
        "required": false,
        "system": true,
        "type": "bool"
      }
    ],
    "fileToken": {
      "duration": 180
    },
    "id": "@TEST_RANDOM",
    "indexes": [
      "create index test on new_name (id)",
      "CREATE UNIQUE INDEX `idx_tokenKey_@TEST_RANDOM` ON `new_name` (`tokenKey`)",
      "CREATE UNIQUE INDEX `idx_email_@TEST_RANDOM` ON `new_name` (`email`) WHERE `email` != ''"
    ],
    "listRule": "@request.auth.id != '' && 1 > 0 || 'backtick`test' = 0",
    "manageRule": "1 != 2",
    "mfa": {
      "duration": 600,
      "enabled": false,
      "rule": ""
    },
    "name": "new_name",
    "oauth2": {
      "enabled": false,
      "mappedFields": {
        "avatarURL": "",
        "id": "",
        "name": "",
        "username": ""
      }
    },
    "otp": {
      "duration": 180,
      "emailTemplate": {
        "body": "<p>Hello,</p>\n<p>Your one-time password is: <strong>{OTP}</strong></p>\n<p><i>If you didn't ask for the one-time password, you can ignore this email.</i></p>\n<p>\n  Thanks,<br/>\n  {APP_NAME} team\n</p>",
        "subject": "OTP for {APP_NAME}"
      },
      "enabled": false,
      "length": 8
    },
    "passwordAuth": {
      "enabled": true,
      "identityFields": [
        "email"
      ]
    },
    "passwordResetToken": {
      "duration": 1800
    },
    "resetPasswordTemplate": {
      "body": "<p>Hello,</p>\n<p>Click on the button below to reset your password.</p>\n<p>\n  <a class=\"btn\" href=\"{APP_URL}/_/#/auth/confirm-password-reset/{TOKEN}\" target=\"_blank\" rel=\"noopener\">Reset password</a>\n</p>\n<p><i>If you didn't ask to reset your password, please ignore this email.</i></p>\n<p>\n  Thanks,<br/>\n  {APP_NAME} team\n</p>",
      "subject": "Reset your {APP_NAME} password"
    },
    "system": true,
    "type": "auth",
    "updateRule": null,
    "verificationTemplate": {
      "body": "<p>Hello,</p>\n<p>Thank you for joining us at {APP_NAME}.</p>\n<p>Click on the button below to verify your email address.</p>\n<p>\n  <a class=\"btn\" href=\"{APP_URL}/_/#/auth/confirm-verification/{TOKEN}\" target=\"_blank\" rel=\"noopener\">Verify</a>\n</p>\n<p><i>If you didn't recently register, please ignore this email.</i></p>\n<p>\n  Thanks,<br/>\n  {APP_NAME} team\n</p>",
      "subject": "Verify your {APP_NAME} email"
    },
    "verificationToken": {
      "duration": 86400
    },
    "viewRule": "id = \"1\""
  });

  return app.save(collection);
}, (app) => {
  const collection = app.findCollectionByNameOrId("@TEST_RANDOM");

  return app.delete(collection);
})
''';
const String _deleteTemplateJS = r'''
/// <reference path="../pb_data/types.d.ts" />
migrate((app) => {
  const collection = app.findCollectionByNameOrId("@TEST_RANDOM");

  return app.delete(collection);
}, (app) => {
  const collection = new Collection({
    "authAlert": {
      "emailTemplate": {
        "body": "<p>Hello,</p>\n<p>We noticed a login to your {APP_NAME} account from a new location:</p>\n<p><em>{ALERT_INFO}</em></p>\n<p><strong>If this wasn't you, you should immediately change your {APP_NAME} account password to revoke access from all other locations.</strong></p>\n<p>If this was you, you may disregard this email.</p>\n<p>\n  Thanks,<br/>\n  {APP_NAME} team\n</p>",
        "subject": "Login from a new location"
      },
      "enabled": true
    },
    "authRule": "",
    "authToken": {
      "duration": 432000
    },
    "confirmEmailChangeTemplate": {
      "body": "<p>Hello,</p>\n<p>Click on the button below to confirm your new email address.</p>\n<p>\n  <a class=\"btn\" href=\"{APP_URL}/_/#/auth/confirm-email-change/{TOKEN}\" target=\"_blank\" rel=\"noopener\">Confirm new email</a>\n</p>\n<p><i>If you didn't ask to change your email address, please ignore this email.</i></p>\n<p>\n  Thanks,<br/>\n  {APP_NAME} team\n</p>",
      "subject": "Confirm your {APP_NAME} new email address"
    },
    "createRule": null,
    "deleteRule": null,
    "emailChangeToken": {
      "duration": 1800
    },
    "fields": [
      {
        "autogeneratePattern": "[a-z0-9]{15}",
        "help": "",
        "hidden": false,
        "id": "text@TEST_RANDOM",
        "max": 15,
        "min": 15,
        "name": "id",
        "pattern": "^[a-z0-9]+$",
        "presentable": false,
        "primaryKey": true,
        "required": true,
        "system": true,
        "type": "text"
      },
      {
        "cost": 0,
        "help": "",
        "hidden": true,
        "id": "password@TEST_RANDOM",
        "max": 0,
        "min": 8,
        "name": "password",
        "pattern": "",
        "presentable": false,
        "required": true,
        "system": true,
        "type": "password"
      },
      {
        "autogeneratePattern": "[a-zA-Z0-9]{50}",
        "help": "",
        "hidden": true,
        "id": "text@TEST_RANDOM",
        "max": 60,
        "min": 30,
        "name": "tokenKey",
        "pattern": "",
        "presentable": false,
        "primaryKey": false,
        "required": true,
        "system": true,
        "type": "text"
      },
      {
        "exceptDomains": [],
        "help": "",
        "hidden": false,
        "id": "email3885137012",
        "name": "email",
        "onlyDomains": [],
        "presentable": false,
        "required": true,
        "system": true,
        "type": "email"
      },
      {
        "help": "",
        "hidden": false,
        "id": "bool@TEST_RANDOM",
        "name": "emailVisibility",
        "presentable": false,
        "required": false,
        "system": true,
        "type": "bool"
      },
      {
        "help": "",
        "hidden": false,
        "id": "bool256245529",
        "name": "verified",
        "presentable": false,
        "required": false,
        "system": true,
        "type": "bool"
      }
    ],
    "fileToken": {
      "duration": 180
    },
    "id": "@TEST_RANDOM",
    "indexes": [
      "create index test on test123 (id)",
      "CREATE UNIQUE INDEX `idx_tokenKey_@TEST_RANDOM` ON `test123` (`tokenKey`)",
      "CREATE UNIQUE INDEX `idx_email_@TEST_RANDOM` ON `test123` (`email`) WHERE `email` != ''"
    ],
    "listRule": "@request.auth.id != '' && 1 > 0 || 'backtick`test' = 0",
    "manageRule": "1 != 2",
    "mfa": {
      "duration": 600,
      "enabled": false,
      "rule": ""
    },
    "name": "test123",
    "oauth2": {
      "enabled": false,
      "mappedFields": {
        "avatarURL": "",
        "id": "",
        "name": "",
        "username": ""
      }
    },
    "otp": {
      "duration": 180,
      "emailTemplate": {
        "body": "<p>Hello,</p>\n<p>Your one-time password is: <strong>{OTP}</strong></p>\n<p><i>If you didn't ask for the one-time password, you can ignore this email.</i></p>\n<p>\n  Thanks,<br/>\n  {APP_NAME} team\n</p>",
        "subject": "OTP for {APP_NAME}"
      },
      "enabled": false,
      "length": 8
    },
    "passwordAuth": {
      "enabled": true,
      "identityFields": [
        "email"
      ]
    },
    "passwordResetToken": {
      "duration": 1800
    },
    "resetPasswordTemplate": {
      "body": "<p>Hello,</p>\n<p>Click on the button below to reset your password.</p>\n<p>\n  <a class=\"btn\" href=\"{APP_URL}/_/#/auth/confirm-password-reset/{TOKEN}\" target=\"_blank\" rel=\"noopener\">Reset password</a>\n</p>\n<p><i>If you didn't ask to reset your password, please ignore this email.</i></p>\n<p>\n  Thanks,<br/>\n  {APP_NAME} team\n</p>",
      "subject": "Reset your {APP_NAME} password"
    },
    "system": false,
    "type": "auth",
    "updateRule": null,
    "verificationTemplate": {
      "body": "<p>Hello,</p>\n<p>Thank you for joining us at {APP_NAME}.</p>\n<p>Click on the button below to verify your email address.</p>\n<p>\n  <a class=\"btn\" href=\"{APP_URL}/_/#/auth/confirm-verification/{TOKEN}\" target=\"_blank\" rel=\"noopener\">Verify</a>\n</p>\n<p><i>If you didn't recently register, please ignore this email.</i></p>\n<p>\n  Thanks,<br/>\n  {APP_NAME} team\n</p>",
      "subject": "Verify your {APP_NAME} email"
    },
    "verificationToken": {
      "duration": 86400
    },
    "viewRule": "id = \"1\""
  });

  return app.save(collection);
})
''';
const String _updateTemplateJS = r'''
/// <reference path="../pb_data/types.d.ts" />
migrate((app) => {
  const collection = app.findCollectionByNameOrId("@TEST_RANDOM")

  // update collection data
  unmarshal({
    "createRule": "id = \"nil_update\"",
    "deleteRule": null,
    "fileToken": {
      "duration": 10
    },
    "indexes": [
      "create index test1 on test123_update (f1_name)",
      "CREATE UNIQUE INDEX `idx_tokenKey_@TEST_RANDOM` ON `test123_update` (`tokenKey`)",
      "CREATE UNIQUE INDEX `idx_email_@TEST_RANDOM` ON `test123_update` (`email`) WHERE `email` != ''"
    ],
    "listRule": "@request.auth.id != ''",
    "name": "test123_update",
    "oauth2": {
      "enabled": true
    },
    "updateRule": "id = \"2_update\""
  }, collection)

  // remove field
  collection.fields.removeById("f3_id")

  // add field
  collection.fields.addAt(8, new Field({
    "autogeneratePattern": "",
    "help": "",
    "hidden": false,
    "id": "f4_id",
    "max": 0,
    "min": 0,
    "name": "f4_name",
    "pattern": "`test backtick`123",
    "presentable": false,
    "primaryKey": false,
    "required": false,
    "system": false,
    "type": "text"
  }))

  // update field
  collection.fields.addAt(7, new Field({
    "help": "",
    "hidden": false,
    "id": "f2_id",
    "max": null,
    "min": 10,
    "name": "f2_name_new",
    "onlyInt": false,
    "presentable": false,
    "required": false,
    "system": false,
    "type": "number"
  }))

  return app.save(collection)
}, (app) => {
  const collection = app.findCollectionByNameOrId("@TEST_RANDOM")

  // update collection data
  unmarshal({
    "createRule": null,
    "deleteRule": "id = \"3\"",
    "fileToken": {
      "duration": 180
    },
    "indexes": [
      "create index test1 on test123 (f1_name)",
      "CREATE UNIQUE INDEX `idx_tokenKey_@TEST_RANDOM` ON `test123` (`tokenKey`)",
      "CREATE UNIQUE INDEX `idx_email_@TEST_RANDOM` ON `test123` (`email`) WHERE `email` != ''"
    ],
    "listRule": "@request.auth.id != '' && 1 != 2",
    "name": "test123",
    "oauth2": {
      "enabled": false
    },
    "updateRule": "id = \"2\""
  }, collection)

  // add field
  collection.fields.addAt(8, new Field({
    "help": "",
    "hidden": false,
    "id": "f3_id",
    "name": "f3_name",
    "presentable": false,
    "required": false,
    "system": false,
    "type": "bool"
  }))

  // remove field
  collection.fields.removeById("f4_id")

  // update field
  collection.fields.addAt(7, new Field({
    "help": "",
    "hidden": false,
    "id": "f2_id",
    "max": null,
    "min": 10,
    "name": "f2_name",
    "onlyInt": false,
    "presentable": false,
    "required": false,
    "system": false,
    "type": "number"
  }))

  return app.save(collection)
})
''';

void main() {
  group('AutomigrateCollectionCreate', () {
    _automigrateTest(
      'js',
      run: (App app, RequestEvent e) async {
        final Collection collection = newAuthCollection('new_name')
          ..system = true
          ..listRule = "@request.auth.id != '' && 1 > 0 || 'backtick`test' = 0"
          ..viewRule = 'id = "1"'
          ..indexes = <String>['create index test on new_name (id)'];
        collection.manageRule = '1 != 2';
        _ignoredConfigs(collection, 'a');

        // save the newly created dummy collection (with mock request event)
        await app.onCollectionCreateRequest().trigger(
          _collectionEvent(e, collection),
          (CollectionRequestEvent e) => e.app.save(e.collection!),
        );
      },
      expectedName: '_created_new_name.js',
      expectedTemplate: _createTemplateJS,
    );
  });

  group('AutomigrateCollectionDelete', () {
    late Collection collection;

    _automigrateTest(
      'js',
      setup: (TestApp app) async {
        // create dummy collection
        collection = newAuthCollection('test123')
          ..listRule = "@request.auth.id != '' && 1 > 0 || 'backtick`test' = 0"
          ..viewRule = 'id = "1"'
          ..indexes = <String>['create index test on test123 (id)'];
        collection.manageRule = '1 != 2';
        await app.save(collection);
      },
      run: (App app, RequestEvent e) async {
        // delete the newly created dummy collection (with mock request event)
        await app.onCollectionDeleteRequest().trigger(
          _collectionEvent(e, collection),
          (CollectionRequestEvent e) => e.app.delete(e.collection!),
        );
      },
      expectedName: '_deleted_test123.js',
      expectedTemplate: _deleteTemplateJS,
    );
  });

  group('AutomigrateCollectionUpdate', () {
    late Collection collection;

    _automigrateTest(
      'js',
      setup: (TestApp app) async {
        // create dummy collection
        collection = newAuthCollection('test123')
          ..listRule = "@request.auth.id != '' && 1 != 2"
          ..viewRule = 'id = "1"'
          ..updateRule = 'id = "2"'
          ..createRule = null
          ..deleteRule = 'id = "3"'
          ..indexes = <String>['create index test1 on test123 (f1_name)'];
        collection.manageRule = '1 != 2';
        collection.fields
          ..add(
            TextField()
              ..id = 'f1_id'
              ..name = 'f1_name'
              ..required = true,
          )
          ..add(
            NumberField()
              ..id = 'f2_id'
              ..name = 'f2_name'
              ..min = 10.0,
          )
          ..add(
            BoolField()
              ..id = 'f3_id'
              ..name = 'f3_name',
          );

        await app.save(collection);
      },
      run: (App app, RequestEvent e) async {
        // update the dummy collection
        collection
          ..name = 'test123_update'
          ..listRule = "@request.auth.id != ''"
          ..viewRule =
              'id = "1"' // no change
          ..updateRule = 'id = "2_update"'
          ..createRule = 'id = "nil_update"'
          ..deleteRule = null
          ..indexes = <String>[
            'create index test1 on test123_update (f1_name)',
          ];
        collection.fields.removeById('f3_id');
        collection.fields.add(
          TextField()
            ..id = 'f4_id'
            ..name = 'f4_name'
            ..pattern = '`test backtick`123',
        );
        collection.fields.getById('f2_id')!.name = 'f2_name_new';
        collection.oauth2.enabled = true;
        collection.fileToken.duration = 10;
        _ignoredConfigs(collection, 'b');

        // save the changes and trigger automigrate (with mock request event)
        await app.onCollectionUpdateRequest().trigger(
          _collectionEvent(e, collection),
          (CollectionRequestEvent e) => e.app.save(e.collection!),
        );
      },
      expectedName: '_updated_test123.js',
      expectedTemplate: _updateTemplateJS,
    );
  });

  group('AutomigrateCollectionNoChanges', () {
    late Collection collection;

    _automigrateTest(
      'js',
      setup: (TestApp app) async {
        // create dummy collection
        collection = newAuthCollection('test123');
        await app.save(collection);
      },
      run: (App app, RequestEvent e) async {
        _ignoredConfigs(collection, 'b');

        // resave without other changes and trigger automigrate (with mock request event)
        await app.onCollectionUpdateRequest().trigger(
          _collectionEvent(e, collection),
          (CollectionRequestEvent e) => e.app.save(e.collection!),
        );
      },
    );
  });
}
