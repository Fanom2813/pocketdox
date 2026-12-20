// Ported from: migrations/1640988000_init.go
// Ported from: migrations/1640988000_aux_init.go
// Ported from: migrations/1717233557_v0.23_migrate2.go
// Ported from: migrations/1717233559_v0.23_migrate4.go
// Ported from: migrations/1763020353_update_default_auth_alert_templates.go
//
// The system migrations. The names are the ones of the Go files, so a pb_data directory works with both.
import 'dart:async';

import '../core/base.dart';
import '../core/errors.dart';
import '../core/field.dart';
import '../core/field_autodate.dart';
import '../core/field_email.dart';
import '../core/field_file.dart';
import '../core/field_password.dart';
import '../core/field_text.dart';
import '../core/migrations_list.dart';
import '../core/migrations_runner.dart';
import '../core/record_model_superusers.dart';
import '../tools/dbx/dbx.dart';
import 'normalize_indexes.dart';
import 'v023_migrate.dart';
import 'v023_migrate3.dart';

MigrationsList buildSystemMigrations() => MigrationsList()
  ..add(
    Migration(
      file: '1640988000_aux_init.go',
      up: (App txApp) => _exec(txApp.auxDB(), '''
				CREATE TABLE IF NOT EXISTS {{_logs}} (
					[[id]]      TEXT PRIMARY KEY DEFAULT ('r'||lower(hex(randomblob(7)))) NOT NULL,
					[[level]]   INTEGER DEFAULT 0 NOT NULL,
					[[message]] TEXT DEFAULT "" NOT NULL,
					[[data]]    JSON DEFAULT "{}" NOT NULL,
					[[created]] TEXT DEFAULT (strftime('%Y-%m-%d %H:%M:%fZ')) NOT NULL
				);

				CREATE INDEX IF NOT EXISTS idx_logs_level on {{_logs}} ([[level]]);
				CREATE INDEX IF NOT EXISTS idx_logs_message on {{_logs}} ([[message]]);
				CREATE INDEX IF NOT EXISTS idx_logs_created_hour on {{_logs}} (strftime('%Y-%m-%d %H:00:00', [[created]]));
			'''),
      down: (App txApp) => _exec(txApp.auxDB(), 'DROP TABLE {{_logs}}'),
      // reapply only if the _logs table doesn't exist
      reapplyCondition: (App txApp, MigrationsRunner runner, String fileName) => !txApp.auxHasTable('_logs'),
    ),
  )
  ..register(_initUp, _initDown, '1640988000_init.go')
  ..register(v023Migrate, null, '1717233556_v0.23_migrate.go')
  ..register(_v023Migrate2, null, '1717233557_v0.23_migrate2.go')
  ..register(v023Migrate3, null, '1717233558_v0.23_migrate3.go')
  ..register(_v023Migrate4, null, '1717233559_v0.23_migrate4.go')
  ..register(
    (App txApp) => _replaceAuthAlert(txApp, _oldAuthAlertTemplate, _newAuthAlertTemplate()),
    (App txApp) => _replaceAuthAlert(txApp, _newAuthAlertTemplate(), _oldAuthAlertTemplate),
    '1763020353_update_default_auth_alert_templates.go',
  )
  ..register(normalizeIndexes, null, '1778828400_normalize_indexes.go');

Future<void> _exec(Builder db, String sql) async {
  await db.newQuery(sql).execute();
}

Future<void> _initUp(App txApp) async {
  Future<void> step(String name, Future<void> Function() run) async {
    try {
      await run();
    } catch (e) {
      throw AppError('$name error: $e', e);
    }
  }

  await step('_params exec', () => createParamsTable(txApp));

  // -----------------------------------------------------------

  await step(
    '_collections exec',
    () => _exec(txApp.db(), '''
			CREATE TABLE {{_collections}} (
				[[id]]         TEXT PRIMARY KEY DEFAULT ('r'||lower(hex(randomblob(7)))) NOT NULL,
				[[system]]     BOOLEAN DEFAULT FALSE NOT NULL,
				[[type]]       TEXT DEFAULT "base" NOT NULL,
				[[name]]       TEXT UNIQUE NOT NULL,
				[[fields]]     JSON DEFAULT "[]" NOT NULL,
				[[indexes]]    JSON DEFAULT "[]" NOT NULL,
				[[listRule]]   TEXT DEFAULT NULL,
				[[viewRule]]   TEXT DEFAULT NULL,
				[[createRule]] TEXT DEFAULT NULL,
				[[updateRule]] TEXT DEFAULT NULL,
				[[deleteRule]] TEXT DEFAULT NULL,
				[[options]]    JSON DEFAULT "{}" NOT NULL,
				[[created]]    TEXT DEFAULT (strftime('%Y-%m-%d %H:%M:%fZ')) NOT NULL,
				[[updated]]    TEXT DEFAULT (strftime('%Y-%m-%d %H:%M:%fZ')) NOT NULL
			);

			CREATE INDEX IF NOT EXISTS idx__collections_type on {{_collections}} ([[type]]);
		'''),
  );

  await step('_mfas', () => createMFAsCollection(txApp));
  await step('_otps', () => createOTPsCollection(txApp));
  await step('_externalAuths', () => createExternalAuthsCollection(txApp));
  await step('_authOrigins', () => createAuthOriginsCollection(txApp));
  await step('_superusers', () => createSuperusersCollection(txApp));
  await step('users', () => _createUsersCollection(txApp));
}

Future<void> _initDown(App txApp) async {
  for (final String name in const <String>[
    'users',
    collectionNameSuperusers,
    collectionNameMFAs,
    collectionNameOTPs,
    collectionNameAuthOrigins,
    '_params',
    '_collections',
  ]) {
    await _exec(txApp.db(), 'DROP TABLE {{$name}}');
  }
}

Future<void> createParamsTable(App txApp) => _exec(txApp.db(), '''
		CREATE TABLE {{_params}} (
			[[id]]      TEXT PRIMARY KEY DEFAULT ('r'||lower(hex(randomblob(7)))) NOT NULL,
			[[value]]   JSON DEFAULT NULL,
			[[created]] TEXT DEFAULT (strftime('%Y-%m-%d %H:%M:%fZ')) NOT NULL,
			[[updated]] TEXT DEFAULT (strftime('%Y-%m-%d %H:%M:%fZ')) NOT NULL
		);
	''');

const String _ownerRule =
    "@request.auth.id != '' && recordRef = @request.auth.id && collectionRef = @request.auth.collectionId";

Field _text(String name, {bool required = true, bool hidden = false}) => TextField()
  ..name = name
  ..system = true
  ..hidden = hidden
  ..required = required;

List<Field> _dates({bool system = true}) => <Field>[
  AutodateField()
    ..name = 'created'
    ..system = system
    ..onCreate = true,
  AutodateField()
    ..name = 'updated'
    ..system = system
    ..onCreate = true
    ..onUpdate = true,
];

/// A system collection whose records belong to an auth record.
Collection _refCollection(String name, List<Field> fields, {bool canDelete = false}) => newBaseCollection(name)
  ..system = true
  ..listRule = _ownerRule
  ..viewRule = _ownerRule
  ..deleteRule = canDelete ? _ownerRule : null
  ..fields.addAll(<Field>[_text('collectionRef'), _text('recordRef'), ...fields, ..._dates()]);

Future<void> createMFAsCollection(App txApp) => txApp.save(
  _refCollection(collectionNameMFAs, <Field>[_text('method')])
    ..addIndex('idx_mfas_collectionRef_recordRef', false, 'collectionRef,recordRef', ''),
);

Future<void> createOTPsCollection(App txApp) => txApp.save(
  _refCollection(collectionNameOTPs, <Field>[
    PasswordField()
      ..name = 'password'
      ..system = true
      ..hidden = true
      ..required = true
      ..cost = 8, // low cost for better performance and because it is not critical
    _text('sentTo', required: false, hidden: true),
  ])..addIndex('idx_otps_collectionRef_recordRef', false, 'collectionRef, recordRef', ''),
);

Future<void> createAuthOriginsCollection(App txApp) => txApp.save(
  _refCollection(collectionNameAuthOrigins, <Field>[_text('fingerprint')], canDelete: true)
    ..addIndex('idx_authOrigins_unique_pairs', true, 'collectionRef, recordRef, fingerprint', ''),
);

Future<void> createExternalAuthsCollection(App txApp) => txApp.save(
  _refCollection(collectionNameExternalAuths, <Field>[_text('provider'), _text('providerId')], canDelete: true)
    ..addIndex('idx_externalAuths_record_provider', true, 'collectionRef, recordRef, provider', '')
    ..addIndex('idx_externalAuths_collection_provider', true, 'collectionRef, provider, providerId', ''),
);

Future<void> createSuperusersCollection(App txApp) => txApp.save(
  newAuthCollection(collectionNameSuperusers)
    ..system = true
    ..fields.addAll(<Field>[
      EmailField()
        ..name = 'email'
        ..system = true
        ..required = true,
      ..._dates(),
    ])
    ..authToken.duration = 86400, // 1 day
);

Future<void> _createUsersCollection(App txApp) {
  const String ownerRule = 'id = @request.auth.id';
  final Collection users = newAuthCollection('users', '_pb_users_auth_')
    ..listRule = ownerRule
    ..viewRule = ownerRule
    ..createRule = ''
    ..updateRule = ownerRule
    ..deleteRule = ownerRule
    ..fields.addAll(<Field>[
      TextField()
        ..name = 'name'
        ..max = 255,
      FileField()
        ..name = 'avatar'
        ..maxSelect = 1
        ..mimeTypes = <String>['image/jpeg', 'image/png', 'image/svg+xml', 'image/gif', 'image/webp'],
      ..._dates(system: false),
    ]);

  users.oauth2.mappedFields
    ..name = 'name'
    ..avatarURL = 'avatar';

  return txApp.save(users);
}

// -------------------------------------------------------------------

// note: this migration will be deleted in future version
Future<void> _v023Migrate2(App txApp) async {
  await _exec(txApp.db(), 'CREATE INDEX IF NOT EXISTS idx__collections_type on {{_collections}} ([[type]]);');

  // reset mfas and otps delete rule
  for (final String name in const <String>[collectionNameMFAs, collectionNameOTPs]) {
    final Collection col = txApp.findCollectionByNameOrId(name);
    if (col.deleteRule != null) {
      col.deleteRule = null;
      await txApp.saveNoValidate(col);
    }
  }
}

// note: this migration will be deleted in future version
//
// add new OTP sentTo text field (if not already)
Future<void> _v023Migrate4(App txApp) async {
  final Collection otps = txApp.findCollectionByNameOrId(collectionNameOTPs);
  if (otps.fields.getByName('sentTo') != null) return; // already exists
  otps.fields.add(_text('sentTo', required: false, hidden: true));
  await txApp.save(otps);
}

// -------------------------------------------------------------------

const String _oldAuthAlertTemplate = '''<p>Hello,</p>
<p>We noticed a login to your {APP_NAME} account from a new location.</p>
<p>If this was you, you may disregard this email.</p>
<p><strong>If this wasn't you, you should immediately change your {APP_NAME} account password to revoke access from all other locations.</strong></p>
<p>
  Thanks,<br/>
  {APP_NAME} team
</p>''';

String _newAuthAlertTemplate() => newAuthCollection('up').authAlert.emailTemplate.body;

Future<void> _replaceAuthAlert(App txApp, String from, String to) async {
  for (final Collection c in txApp.findAllCollections(const <String>[collectionTypeAuth])) {
    if (c.authAlert.emailTemplate.body != from) continue;
    c.authAlert.emailTemplate.body = to;
    await txApp.save(c);
  }
}
