// Ported from: migrations/1717233556_v0.23_migrate.go
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../core/base.dart';
import '../core/collection_model_auth_options.dart';
import '../core/errors.dart';
import '../core/record_model_superusers.dart';
import '../core/settings_model.dart';
import '../tools/cast.dart';
import '../tools/dbx/dbx.dart';
import '../tools/osutils/env.dart';
import '../tools/security/security.dart';
import '../tools/types/types.dart';
import 'migrations.dart';
import 'v023_migrate3.dart';

typedef _Json = Map<String, Object?>;

/// note: this migration will be deleted in future version
Future<void> v023Migrate(App txApp) async {
  // note: mfas and authOrigins tables are available only with v0.23
  if (txApp.hasTable(collectionNameMFAs) && txApp.hasTable(collectionNameAuthOrigins)) return;

  Future<void> step(String name, Future<void> Function() run) async {
    try {
      await run();
    } catch (e) {
      throw AppError('failed to $name: $e', e);
    }
  }

  late final _Json oldSettings;
  await step('fetch old settings', () async => oldSettings = _loadOldSettings(txApp));
  await _migrateOldCollections(txApp, oldSettings);
  await step('migrate admins->superusers', () => _migrateSuperusers(txApp, oldSettings));
  await step('migrate settings', () => _migrateSettings(txApp, oldSettings));
  await step('migrate externalAuths', () => _migrateExternalAuths(txApp));
  await step('create mfas collection', () => createMFAsCollection(txApp));
  await step('create otps collection', () => createOTPsCollection(txApp));
  await step('create authOrigins collection', () => createAuthOriginsCollection(txApp));

  final File logs = File(p.join(txApp.dataDir(), 'logs.db'));
  try {
    if (await logs.exists()) await logs.delete();
  } on FileSystemException catch (err) {
    txApp.logger().warn('Failed to delete old logs.db file', <Object?>['error', err]);
  }
}

Future<void> _exec(App txApp, String sql) async {
  await txApp.db().newQuery(sql).execute();
}

// -------------------------------------------------------------------

Future<void> _migrateSuperusers(App txApp, _Json oldSettings) async {
  // create new superusers collection and table
  await createSuperusersCollection(txApp);

  // update with the token options from the old settings
  final Collection superusers = txApp.findCollectionByNameOrId(collectionNameSuperusers);
  void token(TokenConfig config, String key) {
    config
      ..secret = _orString(_get(oldSettings, key, 'secret'), config.secret)
      ..duration = _orInt(_get(oldSettings, key, 'duration'), config.duration);
  }

  token(superusers.authToken, 'adminAuthToken');
  token(superusers.passwordResetToken, 'adminPasswordResetToken');
  token(superusers.fileToken, 'adminFileToken');

  try {
    await txApp.save(superusers);
  } catch (e) {
    throw AppError('failed to migrate token configs: $e', e);
  }

  // copy old admins records into the new one
  await _exec(txApp, '''
		INSERT INTO {{$collectionNameSuperusers}} ([[id]], [[verified]], [[email]], [[password]], [[tokenKey]],  [[created]], [[updated]])
		SELECT [[id]], true, [[email]], [[passwordHash]], [[tokenKey]], [[created]], [[updated]] FROM {{_admins}};
	''');

  // remove old admins table
  await _exec(txApp, 'DROP TABLE {{_admins}}');
}

// -------------------------------------------------------------------

_Json _loadOldSettings(App txApp) {
  final Object? raw = txApp
      .db()
      .select(<String>['value'])
      .from(<String>['_params'])
      .where(hashExp(<String, Object?>{'key': 'settings'}))
      .one()['value'];
  final String value = raw is List<int> ? utf8.decode(raw) : toStringValue(raw);

  try {
    // try without decrypt
    return jsonDecode(value) as _Json;
  } on FormatException {
    // failed, try to decrypt
    final String encryptionKey = getenv(txApp.encryptionEnv());
    // load without decryption has failed and there is no encryption key to use for decrypt
    if (encryptionKey == '') {
      throw AppError('invalid settings db data or missing encryption key "${txApp.encryptionEnv()}"');
    }
    return jsonDecode(utf8.decode(decrypt(value, encryptionKey))) as _Json;
  }
}

Future<void> _migrateSettings(App txApp, _Json old) async {
  // renamed old params collection
  await _exec(txApp, 'ALTER TABLE {{_params}} RENAME TO {{_params_old}}');

  // create new params table
  await createParamsTable(txApp);

  String str(String a, String b) => toStringValue(_get(old, a, b));
  bool flag(String a, String b) => toBool(_get(old, a, b));
  int number(String a, String b) => toInt(_get(old, a, b));
  S3Config s3(Object? v) {
    final _Json m = v is _Json ? v : const <String, Object?>{};
    return S3Config()
      ..enabled = toBool(m['enabled'])
      ..bucket = toStringValue(m['bucket'])
      ..region = toStringValue(m['region'])
      ..endpoint = toStringValue(m['endpoint'])
      ..accessKey = toStringValue(m['accessKey'])
      ..secret = toStringValue(m['secret'])
      ..forcePathStyle = toBool(m['forcePathStyle']);
  }

  final Settings settings = txApp.settings();
  settings.meta
    ..appName = str('meta', 'appName')
    ..appURL = str('meta', 'appUrl').replaceFirst(RegExp(r'/$'), '')
    ..hideControls = flag('meta', 'hideControls')
    ..senderName = str('meta', 'senderName')
    ..senderAddress = str('meta', 'senderAddress');
  settings.logs
    ..maxDays = number('logs', 'maxDays')
    ..minLevel = number('logs', 'minLevel')
    ..logIP = flag('logs', 'logIp');
  settings.smtp
    ..enabled = flag('smtp', 'enabled')
    ..port = number('smtp', 'port')
    ..host = str('smtp', 'host')
    ..username = str('smtp', 'username')
    ..password = str('smtp', 'password')
    ..authMethod = str('smtp', 'authMethod')
    ..tls = flag('smtp', 'tls')
    ..localName = str('smtp', 'localName');
  settings.backups
    ..cron = str('backups', 'cron')
    ..cronMaxKeep = number('backups', 'cronMaxKeep')
    ..s3 = s3(_get(old, 'backups', 's3'));
  settings.s3 = s3(old['s3']);

  await txApp.save(settings);

  // remove old params table
  await _exec(txApp, 'DROP TABLE {{_params_old}}');
}

// -------------------------------------------------------------------

Future<void> _migrateExternalAuths(App txApp) async {
  // renamed old externalAuths table
  await _exec(txApp, 'ALTER TABLE {{_externalAuths}} RENAME TO {{_externalAuths_old}}');

  // create new externalAuths collection and table
  await createExternalAuthsCollection(txApp);

  // copy old externalAuths records into the new one
  await _exec(txApp, '''
		INSERT INTO {{$collectionNameExternalAuths}} ([[id]], [[collectionRef]], [[recordRef]], [[provider]], [[providerId]], [[created]], [[updated]])
		SELECT [[id]], [[collectionId]], [[recordId]], [[provider]], [[providerId]], [[created]], [[updated]] FROM {{_externalAuths_old}};
	''');

  // remove old externalAuths table
  await _exec(txApp, 'DROP TABLE {{_externalAuths_old}}');
}

// -------------------------------------------------------------------

Future<void> _migrateOldCollections(App txApp, _Json oldSettings) async {
  final QueryRows rows = txApp.db().select().from(<String>['_collections']).rows();

  for (int i = 0; i < rows.length; i++) {
    final _Json c = rows[i];
    final String id = toStringValue(c['id']), name = toStringValue(c['name']), type = toStringValue(c['type']);
    final _Json options = _jsonMap(c['options']);

    List<_Json> fields = <_Json>[
      for (final Object? f in _jsonList(c['schema']))
        if (f is _Json) _migrateField(f),
    ];
    List<Object?> indexes = _jsonList(c['indexes']);
    _Json newOptions = <String, Object?>{};

    // type specific changes
    switch (type) {
      case 'auth':
        newOptions = _authOptions(options, oldSettings);

        // add system field indexes
        indexes = <Object?>[
          'CREATE UNIQUE INDEX `_${id}_username_idx` ON `$name` (username COLLATE NOCASE)',
          "CREATE UNIQUE INDEX `_${id}_email_idx` ON `$name` (`email`) WHERE `email` != ''",
          'CREATE UNIQUE INDEX `_${id}_tokenKey_idx` ON `$name` (`tokenKey`)',
          ...indexes,
        ];

        // prepend the auth system fields
        fields = <_Json>[..._authFields(options), ...fields];

        // rename passwordHash records rable column to password
        await _exec(txApp, 'ALTER TABLE {{$name}} RENAME COLUMN [[passwordHash]] TO [[password]]');

        // delete unnecessary auth columns
        for (final String drop in const <String>['lastResetSentAt', 'lastVerificationSentAt', 'lastLoginAlertSentAt']) {
          try {
            await _exec(txApp, 'ALTER TABLE {{$name}} DROP COLUMN [[$drop]]');
          } catch (_) {
            // ignore errors in case the columns don't exist
          }
        }
      case 'view':
        newOptions['viewQuery'] = toStringValue(options['query']);
    }

    bool addCreated = true, addUpdated = true;
    if (type == 'view') {
      // manually check if the view has created/updated columns
      final Set<String> columns = <String>{for (final String col in txApp.tableColumns(name)) col.toLowerCase()};
      addCreated = columns.contains('created');
      addUpdated = columns.contains('updated');
    }

    fields = <_Json>[
      // prepend the id field
      <String, Object?>{
        'id': fieldIdChecksum('text', 'id'),
        'type': 'text',
        'name': 'id',
        'system': true,
        'required': true,
        'presentable': false,
        'hidden': false,
        'primaryKey': true,
        'min': 15,
        'max': 15,
        'pattern': r'^[a-z0-9]+$',
        'autogeneratePattern': '[a-z0-9]{15}',
      },
      ...fields,
      if (addCreated) _autodate('created', onUpdate: false),
      if (addUpdated) _autodate('updated', onUpdate: true),
    ];

    await txApp
        .db()
        .update('_collections', <String, Object?>{
          'schema': encodeJson(fields),
          'indexes': encodeJson(indexes),
          'options': encodeJson(newOptions),
          for (final String rule in const <String>['listRule', 'viewRule', 'createRule', 'updateRule', 'deleteRule'])
            rule: _migrateRule(c[rule] as String?),
        }, hashExp(<String, Object?>{'id': id}))
        .execute();
  }

  await _exec(txApp, 'ALTER TABLE {{_collections}} RENAME COLUMN [[schema]] TO [[fields]]');

  // run collection validations
  final List<Collection> collections;
  try {
    collections = txApp.findAllCollections();
  } catch (e) {
    throw AppError('failed to retrieve all collections: $e', e);
  }
  for (final Collection c in collections) {
    try {
      await txApp.validate(c);
    } catch (e) {
      throw AppError('migrated collection "${c.name}" validation failure: $e', e);
    }
  }
}

_Json _authOptions(_Json options, _Json old) {
  final Collection dummy = newAuthCollection('test');

  _Json token(String key, TokenConfig fallback) => <String, Object?>{
    'secret': _orString(_get(old, key, 'secret'), fallback.secret),
    'duration': _orInt(_get(old, key, 'duration'), fallback.duration),
  };

  _Json template(String key, EmailTemplate fallback) {
    final Object? t = _get(old, 'meta', key);
    final _Json m = t is _Json ? t : const <String, Object?>{};
    return <String, Object?>{
      'subject': _orString(m['subject'], fallback.subject),
      'body': _orString(
        toStringValue(m['body']).replaceAll('{ACTION_URL}', toStringValue(m['actionUrl'])),
        fallback.body,
      ),
    };
  }

  final String manageRule = toStringValue(options['manageRule']);

  final List<String> identityFields = <String>[
    if (toBool(options['allowEmailAuth'])) 'email',
    if (toBool(options['allowUsernameAuth'])) 'username',
  ];

  final List<_Json> oauth2Providers = <_Json>[
    for (final String name in const <String>[
      'google',
      'facebook',
      'github',
      'gitlab',
      'discord',
      'twitter',
      'microsoft',
      'spotify',
      'kakao',
      'twitch',
      'strava',
      'gitee',
      'livechat',
      'gitea',
      'oidc',
      'oidc2',
      'oidc3',
      'apple',
      'instagram',
      'vk',
      'yandex',
      'patreon',
      'mailcow',
      'bitbucket',
      'planningcenter',
    ])
      if (toBool(_get(old, '${name}Auth', 'enabled')))
        <String, Object?>{
          'name': name,
          'clientId': toStringValue(_get(old, '${name}Auth', 'clientId')),
          'clientSecret': toStringValue(_get(old, '${name}Auth', 'clientSecret')),
          'authURL': toStringValue(_get(old, '${name}Auth', 'authUrl')),
          'tokenURL': toStringValue(_get(old, '${name}Auth', 'tokenUrl')),
          'userInfoURL': toStringValue(_get(old, '${name}Auth', 'userApiUrl')),
          'displayName': toStringValue(_get(old, '${name}Auth', 'displayName')),
          'pkce': _get(old, '${name}Auth', 'pkce'),
        },
  ];

  return <String, Object?>{
    // token configs
    'authToken': token('recordAuthToken', dummy.authToken),
    'passwordResetToken': token('recordPasswordResetToken', dummy.passwordResetToken),
    'emailChangeToken': token('recordEmailChangeToken', dummy.emailChangeToken),
    'verificationToken': token('recordVerificationToken', dummy.verificationToken),
    'fileToken': token('recordFileToken', dummy.fileToken),

    'authRule': toBool(options['onlyVerified']) ? 'verified=true' : '',
    'manageRule': manageRule == '' ? null : _migrateRule(manageRule),

    'passwordAuth': <String, Object?>{'enabled': identityFields.isNotEmpty, 'identityFields': identityFields},

    'oauth2': <String, Object?>{
      'enabled': toBool(options['allowOAuth2Auth']) && oauth2Providers.isNotEmpty,
      'providers': oauth2Providers,
      'mappedFields': <String, Object?>{'username': 'username'},
    },

    // default email templates
    'verificationTemplate': template('verificationTemplate', dummy.verificationTemplate),
    'resetPasswordTemplate': template('resetPasswordTemplate', dummy.resetPasswordTemplate),
    'confirmEmailChangeTemplate': template('confirmEmailChangeTemplate', dummy.confirmEmailChangeTemplate),

    'mfa': dummy.mfa.toJson(),
    'otp': dummy.otp.toJson(),
    'authAlert': dummy.authAlert.toJson(),
  };
}

List<_Json> _authFields(_Json options) {
  _Json flag(String name) => <String, Object?>{
    'id': fieldIdChecksum('bool', name),
    'type': 'bool',
    'name': name,
    'system': true,
    'hidden': false,
    'presentable': false,
    'required': false,
  };

  return <_Json>[
    <String, Object?>{
      'id': fieldIdChecksum('password', 'password'),
      'type': 'password',
      'name': 'password',
      'presentable': false,
      'system': true,
      'hidden': true,
      'required': true,
      'pattern': '',
      'min': toInt(options['minPasswordLength']),
      'cost': 10, // new default
    },
    <String, Object?>{
      'id': fieldIdChecksum('text', 'tokenKey'),
      'type': 'text',
      'name': 'tokenKey',
      'system': true,
      'hidden': true,
      'required': true,
      'presentable': false,
      'primaryKey': false,
      'min': 30,
      'max': 60,
      'pattern': '',
      'autogeneratePattern': '[a-zA-Z0-9_]{50}',
    },
    <String, Object?>{
      'id': fieldIdChecksum('email', 'email'),
      'type': 'email',
      'name': 'email',
      'system': true,
      'hidden': false,
      'presentable': false,
      'required': toBool(options['requireEmail']),
      'exceptDomains': toStringList(options['exceptEmailDomains']),
      'onlyDomains': toStringList(options['onlyEmailDomains']),
    },
    flag('emailVisibility'),
    flag('verified'),
    <String, Object?>{
      'id': fieldIdChecksum('text', 'username'),
      'type': 'text',
      'name': 'username',
      'system': false,
      'hidden': false,
      'required': true,
      'presentable': false,
      'primaryKey': false,
      'min': 3,
      'max': 150,
      'pattern': r'^[\w][\w\.\-]*$',
      'autogeneratePattern': 'users[0-9]{6}',
    },
  ];
}

_Json _autodate(String name, {required bool onUpdate}) => <String, Object?>{
  'id': fieldIdChecksum('autodate', name),
  'type': 'autodate',
  'name': name,
  'system': false,
  'presentable': false,
  'hidden': false,
  'onCreate': true,
  'onUpdate': onUpdate,
};

String? _migrateRule(String? rule) => rule?.replaceAll('@request.data', '@request.body');

/// The new definition of a field: the options are on the field itself, and some have another name.
_Json _migrateField(_Json data) {
  final String type = toStringValue(data['type']);
  Object? opt(String key) => _get(data, 'options', key);
  String str(String key) => toStringValue(opt(key));
  int number(String key) => toInt(opt(key));
  bool flag(String key) => toBool(opt(key));
  List<String> strings(String key) => toStringList(opt(key));

  final _Json? extra = switch (type) {
    'bool' => <String, Object?>{},
    'number' => <String, Object?>{'onlyInt': flag('noDecimal'), 'min': opt('min'), 'max': opt('max')},
    'text' => <String, Object?>{
      'primaryKey': toBool(data['primaryKey']),
      'hidden': toBool(data['hidden']),
      'min': number('min'),
      'max': number('max'),
      'pattern': str('pattern'),
      'autogeneratePattern': str('autogeneratePattern'),
    },
    'email' || 'url' => <String, Object?>{
      'exceptDomains': strings('exceptDomains'),
      'onlyDomains': strings('onlyDomains'),
    },
    'editor' => <String, Object?>{'convertURLs': flag('convertUrls')},
    'date' => <String, Object?>{'min': str('min'), 'max': str('max')},
    'json' => <String, Object?>{'maxSize': number('maxSize')},
    'select' => <String, Object?>{'values': strings('values'), 'maxSelect': number('maxSelect')},
    'relation' => <String, Object?>{
      'collectionId': str('collectionId'),
      'cascadeDelete': flag('cascadeDelete'),
      'minSelect': number('minSelect'),
      'maxSelect': number('maxSelect') <= 0 ? 2147483647 : number('maxSelect'),
    },
    'file' => <String, Object?>{
      'maxSelect': number('maxSelect'),
      'maxSize': number('maxSize'),
      'thumbs': strings('thumbs'),
      'mimeTypes': strings('mimeTypes'),
      'protected': flag('protected'),
    },
    _ => null,
  };
  if (extra == null) return data;

  return <String, Object?>{
    'type': type,
    'id': toStringValue(data['id']),
    'name': toStringValue(data['name']),
    'system': toBool(data['system']),
    'required': toBool(data['required']),
    'presentable': toBool(data['presentable']),
    'hidden': false,
    ...extra,
  };
}

// -------------------------------------------------------------------

Object? _get(_Json m, String a, String b) {
  final Object? v = m[a];
  return v is _Json ? v[b] : null;
}

String _orString(Object? v, String fallback) {
  final String s = toStringValue(v);
  return s == '' ? fallback : s;
}

int _orInt(Object? v, int fallback) {
  final int n = toInt(v);
  return n == 0 ? fallback : n;
}

_Json _jsonMap(Object? raw) {
  final Object? v = raw == null || raw == '' ? null : jsonDecode('$raw');
  return v is _Json ? v : <String, Object?>{};
}

List<Object?> _jsonList(Object? raw) {
  final Object? v = raw == null || raw == '' ? null : jsonDecode('$raw');
  return v is List<Object?> ? v : <Object?>[];
}
