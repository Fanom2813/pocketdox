// Ported from: core/settings_model.go
import 'dart:async';
import 'dart:convert';

import '../tools/cron/cron.dart';
import '../tools/hook/hook.dart';
import '../tools/mailer/mailer.dart' show smtpAuthLogin, smtpAuthPlain;
import '../tools/osutils/env.dart';
import '../tools/security/security.dart';
import '../tools/types/types.dart';
import '../tools/validation/is.dart' as is_;
import '../tools/validation/validation.dart' as validation;
import 'base.dart';
import 'db.dart';
import 'db_model.dart';
import 'errors.dart';
import 'events.dart';
import 'field.dart' show maxSafeJSONInt;
import 'json_load.dart';
import 'settings_query.dart';
import 'validators/validators.dart' as validators;

const String paramsTable = '_params';

const String paramsKeySettings = 'settings';

const String systemHookIdSettings = '__pbSettingsSystemHook__';

void registerSettingsHooks(BaseApp app) {
  Future<void> saveFunc(ModelEvent me) async {
    await me.next();
    if (me.model!.pk() == paramsKeySettings) {
      // auto reload the app settings because we don't know whether
      // the Settings model is the app one or a different one
      me.app.settings().postScan();
      // (the other isolates need the result of the hooks, so they reload after this one)
      try {
        await me.app.loadSettings();
      } finally {
        me.app.settingsVersion.bump();
      }
    }
  }

  const List<String> tags = <String>[paramsTable];
  app.onModelAfterCreateSuccess(tags).bind(
    Handler<ModelEvent>(id: systemHookIdSettings, func: saveFunc, priority: -999),
  );
  app.onModelAfterUpdateSuccess(tags).bind(
    Handler<ModelEvent>(id: systemHookIdSettings, func: saveFunc, priority: -999),
  );
  app.onModelDelete(tags).bind(
    Handler<ModelEvent>(
      id: systemHookIdSettings,
      func: (ModelEvent me) {
        if (me.model!.pk() == paramsKeySettings) {
          throw const AppError('the app params settings cannot be deleted');
        }
        return me.next();
      },
      priority: -999,
    ),
  );

  app.onCollectionUpdate().bind(
    Handler<CollectionEvent>(
      id: systemHookIdSettings,
      func: (CollectionEvent e) async {
        final String oldName;
        try {
          oldName = e.app.findCachedCollectionByNameOrId(e.collection!.id).name;
        } catch (err) {
          throw AppError('failed to retrieve old cached collection: $err', err);
        }

        await e.next();

        // update existing rate limit rules on collection rename
        final String newName = e.collection!.name;
        if (oldName == newName) return;
        bool hasChange = false;
        for (final RateLimitRule rule in e.app.settings().rateLimits.rules) {
          if (rule.label.startsWith('$oldName:')) {
            rule.label = rule.label.replaceFirst('$oldName:', '$newName:');
            hasChange = true;
          }
        }
        if (hasChange) await e.app.save(e.app.settings());
      },
      priority: 99,
    ),
  );
}

/// Settings defines the PocketBase app settings.
class Settings implements Model, PostValidator, DBExporter {
  Settings();

  /// The settings of a new installation.
  factory Settings.defaults() => Settings()
    ..meta = (MetaConfig()
      ..accentColor = '#1055c9'
      ..appName = 'Acme'
      ..appURL = 'http://localhost:8090'
      ..senderName = 'Support'
      ..senderAddress = 'support@example.com')
    ..logs = (LogsConfig()
      ..maxDays = 5
      ..logIP = true)
    ..smtp = (SMTPConfig()
      ..host = 'smtp.example.com'
      ..port = 587)
    ..backups = (BackupsConfig()..cronMaxKeep = 3)
    ..batch = (BatchConfig()
      ..maxRequests = 50
      ..timeout = 3)
    ..rateLimits = (RateLimitsConfig()
      // @todo once tested enough enable by default for new installations
      ..rules = <RateLimitRule>[
        RateLimitRule(label: '*:auth', maxRequests: 2, duration: 3),
        RateLimitRule(label: '*:create', maxRequests: 20, duration: 5),
        RateLimitRule(label: '/api/batch', maxRequests: 3, duration: 1),
        RateLimitRule(label: '/api/', maxRequests: 300, duration: 10),
      ]);

  /// SuperuserIPs defines an optional list of the superuser allowed
  /// individual IPs and subnets (in CIDR notation).
  List<String> superuserIPs = <String>[];

  SMTPConfig smtp = SMTPConfig();
  BackupsConfig backups = BackupsConfig();
  S3Config s3 = S3Config();
  MetaConfig meta = MetaConfig();
  RateLimitsConfig rateLimits = RateLimitsConfig();
  TrustedProxyConfig trustedProxy = TrustedProxyConfig();
  BatchConfig batch = BatchConfig();
  LogsConfig logs = LogsConfig();

  bool _isNew = true;

  @override
  String tableName() => paramsTable;

  @override
  Object? lastSavedPK() => paramsKeySettings;

  @override
  Object? pk() => paramsKeySettings;

  @override
  bool isNew() => _isNew;

  @override
  void markAsNew() => _isNew = true;

  @override
  void markAsNotNew() => _isNew = false;

  void postScan() => markAsNotNew();

  /// The serialized settings, without the sensitive fields.
  @override
  String toString() => encodeJsonStruct(toJson());

  /// The serialized settings with the sensitive fields.
  String encode() => encodeJsonStruct(_toJson(secrets: true));

  /// DBExport prepares and exports the current settings for db persistence.
  @override
  Map<String, Object?> dbExport(App app) {
    final DateTimeValue now = nowDateTime();
    final String encoded = encode();
    final String encryptionKey = getenv(app.encryptionEnv());
    return <String, Object?>{
      'id': paramsKeySettings,
      if (_isNew) 'created': now,
      'updated': now,
      'value': encryptionKey == '' ? encoded : encrypt(utf8.encode(encoded), encryptionKey),
    };
  }

  /// PostValidate implements the [PostValidator] interface and defines
  /// the Settings model validations.
  @override
  FutureOr<void> postValidate(App app) => validation.validateAll(<validation.Field>[
    validation.Field('superuserIPs', superuserIPs, _ipsOrSubnets),
    validation.Field('meta', meta),
    validation.Field('logs', logs),
    validation.Field('smtp', smtp),
    validation.Field('s3', s3),
    validation.Field('backups', backups),
    validation.Field('batch', batch),
    validation.Field('rateLimits', rateLimits),
    validation.Field('trustedProxy', trustedProxy),
  ]);

  /// Merge merges the "other" settings into the current one.
  void merge(Settings other) => load(jsonDecode(other.encode()) as Map<String, Object?>);

  /// Clone creates a new deep copy of the current settings.
  Settings clone() => Settings()
    ..merge(this)
    .._isNew = _isNew;

  /// Loads the keys of a decoded JSON object; the missing ones stay as they are.
  void load(Map<String, Object?> data) {
    final JsonObject o = JsonObject(data);
    superuserIPs = o.strings('superuserIPs', superuserIPs);
    smtp = _section(o, 'smtp', smtp, SMTPConfig.new);
    backups = _section(o, 'backups', backups, BackupsConfig.new);
    s3 = _section(o, 's3', s3, S3Config.new);
    meta = _section(o, 'meta', meta, MetaConfig.new);
    rateLimits = _section(o, 'rateLimits', rateLimits, RateLimitsConfig.new);
    trustedProxy = _section(o, 'trustedProxy', trustedProxy, TrustedProxyConfig.new);
    batch = _section(o, 'batch', batch, BatchConfig.new);
    logs = _section(o, 'logs', logs, LogsConfig.new);
  }

  /// Note that sensitive fields (S3 secret, SMTP password, etc.) are excluded.
  Map<String, Object?> toJson() => _toJson(secrets: false);

  Map<String, Object?> _toJson({required bool secrets}) => <String, Object?>{
    'superuserIPs': superuserIPs,
    'smtp': smtp.toJson(secrets: secrets),
    'backups': backups.toJson(secrets: secrets),
    's3': s3.toJson(secrets: secrets),
    'meta': meta.toJson(),
    'rateLimits': rateLimits.toJson(),
    'trustedProxy': trustedProxy.toJson(),
    'batch': batch.toJson(),
    'logs': logs.toJson(),
  };
}

const List<validation.Rule> _ipsOrSubnets = <validation.Rule>[
  validation.Each(<validation.Rule>[validation.required, validation.By(validators.ipOrSubnet)]),
];

// -------------------------------------------------------------------

abstract class _Config implements validation.Validatable {
  void load(JsonObject o);
}

/// Null gives an empty section, a missing key keeps the current one.
T _section<T extends _Config>(JsonObject o, String key, T current, T Function() make) {
  if (!o.map.containsKey(key)) return current;
  final JsonObject? data = o.object(key);
  return data == null ? make() : (current..load(data));
}

class SMTPConfig extends _Config {
  bool enabled = false;
  int port = 0;
  String host = '';
  String username = '';
  String password = '';

  /// SMTP AUTH - PLAIN (default) or LOGIN
  String authMethod = '';

  /// Whether to enforce TLS encryption for the mail server connection.
  ///
  /// When set to false StartTLS command is send, leaving the server
  /// to decide whether to upgrade the connection or not.
  bool tls = false;

  /// LocalName is optional domain name or IP address used for the
  /// EHLO/HELO exchange (if not explicitly set, defaults to "localhost").
  ///
  /// This is required only by some SMTP servers, such as Gmail SMTP-relay.
  String localName = '';

  @override
  void load(JsonObject o) {
    enabled = o.boolean('enabled', enabled);
    port = o.integer('port', port);
    host = o.string('host', host);
    username = o.string('username', username);
    password = o.string('password', password);
    authMethod = o.string('authMethod', authMethod);
    tls = o.boolean('tls', tls);
    localName = o.string('localName', localName);
  }

  Map<String, Object?> toJson({bool secrets = true}) => <String, Object?>{
    'enabled': enabled,
    'port': port,
    'host': host,
    'username': username,
    if (secrets) 'password': password,
    'authMethod': authMethod,
    'tls': tls,
    'localName': localName,
  };

  /// Validate makes SMTPConfig validatable by implementing [validation.Validatable] interface.
  @override
  FutureOr<void> validate() => validation.validateAll(<validation.Field>[
    validation.Field('host', host, <validation.Rule>[_requiredWhen(enabled), is_.host]),
    validation.Field('port', port, <validation.Rule>[_requiredWhen(enabled), const validation.Min(0)]),
    // don't require it for backward compatibility
    // (fallback internally to PLAIN)
    validation.Field('authMethod', authMethod, const <validation.Rule>[
      validation.In(<Object?>[smtpAuthLogin, smtpAuthPlain]),
    ]),
    validation.Field('localName', localName, const <validation.Rule>[is_.host]),
  ]);
}

validation.Rule _requiredWhen(bool condition) =>
    validation.When(condition, const <validation.Rule>[validation.required]);

// -------------------------------------------------------------------

class S3Config extends _Config {
  bool enabled = false;
  String bucket = '';
  String region = '';
  String endpoint = '';
  String accessKey = '';
  String secret = '';
  bool forcePathStyle = false;

  @override
  void load(JsonObject o) {
    enabled = o.boolean('enabled', enabled);
    bucket = o.string('bucket', bucket);
    region = o.string('region', region);
    endpoint = o.string('endpoint', endpoint);
    accessKey = o.string('accessKey', accessKey);
    secret = o.string('secret', secret);
    forcePathStyle = o.boolean('forcePathStyle', forcePathStyle);
  }

  Map<String, Object?> toJson({bool secrets = true}) => <String, Object?>{
    'enabled': enabled,
    'bucket': bucket,
    'region': region,
    'endpoint': endpoint,
    'accessKey': accessKey,
    if (secrets && secret != '') 'secret': secret,
    'forcePathStyle': forcePathStyle,
  };

  /// Validate makes S3Config validatable by implementing [validation.Validatable] interface.
  @override
  FutureOr<void> validate() {
    final validation.Rule required = _requiredWhen(enabled);
    return validation.validateAll(<validation.Field>[
      validation.Field('endpoint', endpoint, <validation.Rule>[is_.url, required]),
      validation.Field('bucket', bucket, <validation.Rule>[required]),
      validation.Field('region', region, <validation.Rule>[required]),
      validation.Field('accessKey', accessKey, <validation.Rule>[required]),
      validation.Field('secret', secret, <validation.Rule>[required]),
    ]);
  }
}

// -------------------------------------------------------------------

class BatchConfig extends _Config {
  bool enabled = false;

  /// MaxRequests is the maximum allowed batch request to execute.
  int maxRequests = 0;

  /// Timeout is the max duration in seconds to wait before cancelling the batch transaction.
  int timeout = 0;

  /// MaxBodySize is the maximum allowed batch request body size in bytes.
  ///
  /// If not set, fallbacks to max ~128MB.
  int maxBodySize = 0;

  @override
  void load(JsonObject o) {
    enabled = o.boolean('enabled', enabled);
    maxRequests = o.integer('maxRequests', maxRequests);
    timeout = o.integer('timeout', timeout);
    maxBodySize = o.integer('maxBodySize', maxBodySize);
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'enabled': enabled,
    'maxRequests': maxRequests,
    'timeout': timeout,
    'maxBodySize': maxBodySize,
  };

  /// Validate makes BatchConfig validatable by implementing [validation.Validatable] interface.
  @override
  FutureOr<void> validate() => validation.validateAll(<validation.Field>[
    validation.Field('maxRequests', maxRequests, <validation.Rule>[_requiredWhen(enabled), const validation.Min(0)]),
    validation.Field('timeout', timeout, <validation.Rule>[_requiredWhen(enabled), const validation.Min(0)]),
    validation.Field('maxBodySize', maxBodySize, const <validation.Rule>[validation.Min(0)]),
  ]);
}

// -------------------------------------------------------------------

class BackupsConfig extends _Config {
  /// Cron is a cron expression to schedule auto backups, eg. "* * * * *".
  ///
  /// Leave it empty to disable the auto backups functionality.
  String cron = '';

  /// CronMaxKeep is the max number of cron generated backups to
  /// keep before removing older entries.
  ///
  /// This field works only when the cron config has valid cron expression.
  int cronMaxKeep = 0;

  /// S3 is an optional S3 storage config specifying where to store the app backups.
  S3Config s3 = S3Config();

  @override
  void load(JsonObject o) {
    cron = o.string('cron', cron);
    cronMaxKeep = o.integer('cronMaxKeep', cronMaxKeep);
    s3 = _section(o, 's3', s3, S3Config.new);
  }

  Map<String, Object?> toJson({bool secrets = true}) => <String, Object?>{
    'cron': cron,
    'cronMaxKeep': cronMaxKeep,
    's3': s3.toJson(secrets: secrets),
  };

  /// Validate makes BackupsConfig validatable by implementing [validation.Validatable] interface.
  @override
  FutureOr<void> validate() => validation.validateAll(<validation.Field>[
    validation.Field('s3', s3),
    validation.Field('cron', cron, const <validation.Rule>[validation.By(_checkCronExpression)]),
    validation.Field('cronMaxKeep', cronMaxKeep, <validation.Rule>[_requiredWhen(cron != ''), const validation.Min(1)]),
  ]);
}

void _checkCronExpression(Object? value) {
  if (value is! String || value == '') return; // nothing to check
  try {
    Schedule(value);
  } on AppError catch (e) {
    throw validation.ValidationError('validation_invalid_cron', e.toString());
  }
}

// -------------------------------------------------------------------

class MetaConfig extends _Config {
  /// @todo experimental
  ///
  /// AccentColor specify the UI "accent" color (HEX).
  String accentColor = '';

  String appName = '';
  String appURL = '';
  String senderName = '';
  String senderAddress = '';
  bool hideControls = false;

  @override
  void load(JsonObject o) {
    accentColor = o.string('accentColor', accentColor);
    appName = o.string('appName', appName);
    appURL = o.string('appURL', appURL);
    senderName = o.string('senderName', senderName);
    senderAddress = o.string('senderAddress', senderAddress);
    hideControls = o.boolean('hideControls', hideControls);
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'accentColor': accentColor,
    'appName': appName,
    'appURL': appURL,
    'senderName': senderName,
    'senderAddress': senderAddress,
    'hideControls': hideControls,
  };

  /// Validate makes MetaConfig validatable by implementing [validation.Validatable] interface.
  @override
  FutureOr<void> validate() {
    const List<validation.Rule> name = <validation.Rule>[validation.required, validation.Length(1, 255)];
    return validation.validateAll(<validation.Field>[
      validation.Field('accentColor', accentColor, const <validation.Rule>[validation.Length(7, 7), is_.hexColor]),
      validation.Field('appName', appName, name),
      // @todo when replacing the URL validator we may need a system migration to normalize values without protocol
      validation.Field('appURL', appURL, const <validation.Rule>[validation.required, is_.url]),
      validation.Field('senderName', senderName, name),
      validation.Field('senderAddress', senderAddress, const <validation.Rule>[is_.emailFormat, validation.required]),
    ]);
  }
}

// -------------------------------------------------------------------

class LogsConfig extends _Config {
  /// MaxDataSize specifies the maximum allowed serialized log data
  /// size before it gets truncated (see [Log.dbExport]).
  ///
  /// If zero, fallbacks to ~16kb by default.
  int maxDataSize = 0;

  int maxDays = 0;
  int minLevel = 0;
  bool logIP = false;
  bool logAuthId = false;

  @override
  void load(JsonObject o) {
    maxDataSize = o.integer('maxDataSize', maxDataSize);
    maxDays = o.integer('maxDays', maxDays);
    minLevel = o.integer('minLevel', minLevel);
    logIP = o.boolean('logIP', logIP);
    logAuthId = o.boolean('logAuthId', logAuthId);
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'maxDataSize': maxDataSize,
    'maxDays': maxDays,
    'minLevel': minLevel,
    'logIP': logIP,
    'logAuthId': logAuthId,
  };

  /// Validate makes LogsConfig validatable by implementing [validation.Validatable] interface.
  @override
  FutureOr<void> validate() {
    const List<validation.Rule> size = <validation.Rule>[validation.Min(0), validation.Max(maxSafeJSONInt)];
    return validation.validateAll(<validation.Field>[
      validation.Field('maxDataSize', maxDataSize, size),
      validation.Field('maxDays', maxDays, size),
      validation.Field('minLevel', minLevel, const <validation.Rule>[validation.Max(maxSafeJSONInt)]),
    ]);
  }
}

// -------------------------------------------------------------------

class TrustedProxyConfig extends _Config {
  /// Headers is a list of explicit trusted header(s) to check.
  List<String> headers = <String>[];

  /// UseLeftmostIP specifies to use the left-mostish IP from the trusted headers.
  ///
  /// Note that this could be insecure when used with X-Forwarded-For header
  /// because some proxies like AWS ELB allow users to prepend their own header value
  /// before appending the trusted ones.
  bool useLeftmostIP = false;

  @override
  void load(JsonObject o) {
    headers = o.strings('headers', headers);
    useLeftmostIP = o.boolean('useLeftmostIP', useLeftmostIP);
  }

  Map<String, Object?> toJson() => <String, Object?>{'headers': headers, 'useLeftmostIP': useLeftmostIP};

  @override
  void validate() {}
}

// -------------------------------------------------------------------

class RateLimitsConfig extends _Config {
  List<RateLimitRule> rules = <RateLimitRule>[];
  List<String> excludedIPs = <String>[];
  bool enabled = false;

  @override
  void load(JsonObject o) {
    if (o.map.containsKey('rules')) {
      rules = <RateLimitRule>[for (final JsonObject r in o.objects('rules') ?? const <JsonObject>[]) RateLimitRule()..load(r)];
    }
    excludedIPs = o.strings('excludedIPs', excludedIPs);
    enabled = o.boolean('enabled', enabled);
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'rules': <Object?>[for (final RateLimitRule r in rules) r.toJson()],
    'excludedIPs': excludedIPs,
    'enabled': enabled,
  };

  /// FindRateLimitRule returns the first matching rule based on the provided labels.
  ///
  /// Optionally you can further specify a list of valid RateLimitRule.Audience values to further filter the matching rule
  /// (aka. the rule Audience will have to exist in one of the specified options).
  RateLimitRule? findRateLimitRule(List<String> searchLabels, [List<String> optOnlyAudience = const <String>[]]) {
    bool audience(RateLimitRule r) => optOnlyAudience.isEmpty || optOnlyAudience.contains(r.audience);

    for (final String label in searchLabels) {
      // check for direct match
      for (final RateLimitRule r in rules) {
        if (label == r.label && audience(r)) return r;
      }
      // check for prefix match
      for (final RateLimitRule r in rules) {
        if (r.label.endsWith('/') && '$label/'.startsWith(r.label) && audience(r)) return r;
      }
    }
    return null;
  }

  /// Validate makes RateLimitsConfig validatable by implementing [validation.Validatable] interface.
  @override
  FutureOr<void> validate() => validation.validateAll(<validation.Field>[
    validation.Field('rules', rules, <validation.Rule>[_requiredWhen(enabled), const validation.By(_checkUniqueRuleLabel)]),
    validation.Field('excludedIPs', excludedIPs, _ipsOrSubnets),
  ]);
}

void _checkUniqueRuleLabel(Object? value) {
  if (value is! List<RateLimitRule>) throw validators.errUnsupportedValueType;

  final List<String> existing = <String>[];
  for (int i = 0; i < value.length; i++) {
    final RateLimitRule rule = value[i];
    final String fullKey = '${rule.label}@@${rule.audience}';
    if (existing.any((String key) => key.startsWith(fullKey) || fullKey.startsWith(key))) {
      throw validation.ValidationErrors(<String, Object>{
        '$i': validation.ValidationErrors(<String, Object>{
          'label': validation.ValidationError(
            'validation_conflicting_rate_limit_rule',
            'Rate limit rule configuration with label {{.label}} already exists or conflicts with another rule.',
            params: <String, Object?>{'label': rule.label},
          ),
        }),
      });
    }
    existing.add(fullKey);
  }
}

final RegExp _rateLimitRuleLabelRegex = RegExp(r'^(\w+\ \/[\w\/-]*|\/[\w\/-]*|^\w+\:\w+|\*\:\w+|\w+)$');

/// The allowed RateLimitRule.Audience values
const String rateLimitRuleAudienceAll = '';
const String rateLimitRuleAudienceGuest = '@guest';
const String rateLimitRuleAudienceAuth = '@auth';

class RateLimitRule extends _Config {
  RateLimitRule({this.label = '', this.audience = '', this.duration = 0, this.maxRequests = 0});

  /// Label is the identifier of the current rule.
  ///
  /// It could be a tag, complete path or path prerefix (when ends with `/`).
  ///
  /// Example supported labels:
  ///   - test_a (plain text "tag")
  ///   - users:create
  ///   - *:create
  ///   - /
  ///   - /api
  ///   - POST /api/collections/
  String label;

  /// Audience specifies the auth group the rule should apply for:
  ///   - ""      - both guests and authenticated users (default)
  ///   - "@guest" - only for guests
  ///   - "@auth"  - only for authenticated users
  String audience;

  /// Duration specifies the interval (in seconds) per which to reset
  /// the counted/accumulated rate limiter tokens.
  int duration;

  /// MaxRequests is the max allowed number of requests per Duration.
  int maxRequests;

  @override
  void load(JsonObject o) {
    label = o.string('label', label);
    audience = o.string('audience', audience);
    duration = o.integer('duration', duration);
    maxRequests = o.integer('maxRequests', maxRequests);
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'label': label,
    'audience': audience,
    'duration': duration,
    'maxRequests': maxRequests,
  };

  /// Validate makes RateLimitRule validatable by implementing [validation.Validatable] interface.
  @override
  FutureOr<void> validate() {
    const List<validation.Rule> positive = <validation.Rule>[validation.required, validation.Min(1)];
    return validation.validateAll(<validation.Field>[
      validation.Field('label', label, <validation.Rule>[
        validation.required,
        validation.Match(_rateLimitRuleLabelRegex),
      ]),
      validation.Field('maxRequests', maxRequests, positive),
      validation.Field('duration', duration, positive),
      validation.Field('audience', audience, const <validation.Rule>[
        validation.In(<Object?>[rateLimitRuleAudienceAll, rateLimitRuleAudienceGuest, rateLimitRuleAudienceAuth]),
      ]),
    ]);
  }

  /// DurationTime returns the tag's Duration as [Duration].
  Duration durationTime() => Duration(seconds: duration);

  @override
  String toString() => encodeJsonStruct(toJson());
}
