// Ported from: core/settings_model_test.go
import 'dart:convert';
import 'dart:typed_data';

import 'package:pocketdox/src/core/settings_model.dart';
import 'package:pocketdox/src/core/db.dart';
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/tools/types/types.dart';
import 'package:pocketdox/src/tools/mailer/mailer.dart' show smtpAuthLogin;
import 'package:pocketdox/src/tools/osutils/env.dart' as osutils;
import 'package:pocketdox/src/tools/security/encrypt.dart';
import 'package:test/test.dart';

import '../support/request.dart';
import '../support/test_app.dart';
import '../support/validation_errors.dart';
import '../support/sprintf.dart';

typedef _SettingsDBExport0 = ({String name, bool encryption});
typedef _MetaConfigValidate0 = ({
  String name,
  MetaConfig config,
  List<String> expectedErrors,
});
typedef _LogsConfigValidate0 = ({
  String name,
  LogsConfig config,
  List<String> expectedErrors,
});
typedef _SMTPConfigValidate0 = ({
  String name,
  SMTPConfig config,
  List<String> expectedErrors,
});
typedef _S3ConfigValidate0 = ({
  String name,
  S3Config config,
  List<String> expectedErrors,
});
typedef _BackupsConfigValidate0 = ({
  String name,
  BackupsConfig config,
  List<String> expectedErrors,
});
typedef _BatchConfigValidate0 = ({
  String name,
  BatchConfig config,
  List<String> expectedErrors,
});
typedef _RateLimitsConfigValidate0 = ({
  String name,
  RateLimitsConfig config,
  List<String> expectedErrors,
});
typedef _RateLimitsFindRateLimitRule0 = ({
  List<String> labels,
  List<String> audience,
  String expected,
});
typedef _RateLimitRuleValidate0 = ({
  String name,
  RateLimitRule rule,
  List<String> expectedErrors,
});
typedef _RateLimitRuleDurationTime0 = ({RateLimitRule rule, Duration expected});
typedef _RateLimitRuleString0 = ({
  String name,
  RateLimitRule rule,
  String expected,
});

void main() {
  test('SettingsDelete', () async {
    Object? err;
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    err = await errOf(() => app.delete(app.settings()));
    if (err == null) {
      fail('Exected settings delete to fail');
    }
  });

  group('Settings_DBExport', () {
    final List<_SettingsDBExport0> scenarios = <_SettingsDBExport0>[
      (name: 'no encryption', encryption: false),
      (name: 'with encryption', encryption: true),
    ];

    final String encryptionKey = ('a' * (32));

    for (final _SettingsDBExport0 s in scenarios) {
      test(s.name, () async {
        final TestApp app = await newTestApp();
        addTearDown(app.cleanup);

        final String originalEnv = osutils.getenv(app.encryptionEnv());
        try {
          final Settings settings = Settings();
          settings.meta.appName = 'test_app_name';
          settings.logs.maxDays = 123;
          settings.smtp.host = 'smtp_host';
          settings.smtp.username = 'smtp_username';
          // ensures that empty password is exported
          settings.smtp.password = '';
          settings.s3.endpoint = 's3_endpoint';
          settings.s3.secret = 's3_secret';
          settings.backups.cron = '* * * * *';
          settings.backups.s3.enabled = true;
          settings.backups.s3.secret = '';
          settings.batch.timeout = 15;
          settings.rateLimits.enabled = true;
          settings.trustedProxy.useLeftmostIP = true;

          if (s.encryption) {
            osutils.environment[app.encryptionEnv()] = encryptionKey;
          }

          final Map<String, Object?> export = settings.dbExport(app);

          final String valueStr;

          if (s.encryption) {
            final Uint8List decrypted = decrypt(
              export['value']! as String,
              encryptionKey,
            );

            valueStr = utf8.decode(decrypted);
          } else {
            valueStr = export['value']! as String; // Go: []byte
          }

          final String expected =
              '{"superuserIPs":[],"smtp":{"enabled":false,"port":0,"host":"smtp_host","username":"smtp_username","password":"","authMethod":"","tls":false,"localName":""},"backups":{"cron":"* * * * *","cronMaxKeep":0,"s3":{"enabled":true,"bucket":"","region":"","endpoint":"","accessKey":"","forcePathStyle":false}},"s3":{"enabled":false,"bucket":"","region":"","endpoint":"s3_endpoint","accessKey":"","secret":"s3_secret","forcePathStyle":false},"meta":{"accentColor":"","appName":"test_app_name","appURL":"","senderName":"","senderAddress":"","hideControls":false},"rateLimits":{"rules":[],"excludedIPs":[],"enabled":true},"trustedProxy":{"headers":[],"useLeftmostIP":true},"batch":{"enabled":false,"maxRequests":0,"timeout":15,"maxBodySize":0},"logs":{"maxDataSize":0,"maxDays":123,"minLevel":0,"logIP":false,"logAuthId":false}}';
          if (valueStr != expected) {
            fail('Expected exported settings\n$expected\ngot\n$valueStr');
          }
        } finally {
          osutils.environment[app.encryptionEnv()] = originalEnv;
        }
      });
    }
  });

  test('SettingsMerge', () async {
    final Settings s1 = Settings();
    // should be unset
    s1.meta.appURL = 'app_url';

    final Settings s2 = Settings();
    s2.meta.appName = 'test';
    s2.logs.maxDays = 123;
    s2.smtp.host = 'test';
    s2.smtp.enabled = true;
    s2.s3.enabled = true;
    s2.s3.endpoint = 'test';
    s2.backups.cron = '* * * * *';
    s2.batch.timeout = 15;

    s1.merge(s2);

    final String s1Encoded = encodeJson(s1);

    final String s2Encoded = encodeJson(s2);

    if (s1Encoded != s2Encoded) {
      fail('Expected the same serialization, got\n$s1Encoded\nVS\n$s2Encoded');
    }
  });

  test('SettingsClone', () async {
    final Settings s1 = Settings();
    s1.meta.appName = 'test_name';

    final Settings s2 = s1.clone();

    final String s1Bytes = encodeJson(s1);

    final String s2Bytes = encodeJson(s2);

    if (s1Bytes != s2Bytes) {
      fail('Expected equivalent serialization, got $s1Bytes VS $s2Bytes');
    }

    // verify that it is a deep copy
    s2.meta.appName = 'new_test_name';
    if (s1.meta.appName == s2.meta.appName) {
      fail(
        'Expected s1 and s2 to have different Meta.AppName, got ${s1.meta.appName}',
      );
    }
  });

  test('SettingsMarshalJSON', () async {
    final Settings settings = Settings();

    // control fields
    settings.meta.appName = 'test123';
    settings.smtp.username = 'abc';

    // secrets
    final String testSecret = 'test_secret';
    settings.smtp.password = testSecret;
    settings.s3.secret = testSecret;
    settings.backups.s3.secret = testSecret;

    final String raw = jsonEncode(
      settings.toJson(),
    ); // Go json.Marshal keeps the struct field order
    final String rawStr = raw;

    final String expected =
        '{"superuserIPs":[],"smtp":{"enabled":false,"port":0,"host":"","username":"abc","authMethod":"","tls":false,"localName":""},"backups":{"cron":"","cronMaxKeep":0,"s3":{"enabled":false,"bucket":"","region":"","endpoint":"","accessKey":"","forcePathStyle":false}},"s3":{"enabled":false,"bucket":"","region":"","endpoint":"","accessKey":"","forcePathStyle":false},"meta":{"accentColor":"","appName":"test123","appURL":"","senderName":"","senderAddress":"","hideControls":false},"rateLimits":{"rules":[],"excludedIPs":[],"enabled":false},"trustedProxy":{"headers":[],"useLeftmostIP":false},"batch":{"enabled":false,"maxRequests":0,"timeout":0,"maxBodySize":0},"logs":{"maxDataSize":0,"maxDays":0,"minLevel":0,"logIP":false,"logAuthId":false}}';

    if (rawStr != expected) {
      fail('Expected\n$expected\ngot\n$rawStr');
    }
  });

  test('SettingsValidate', () async {
    Object? err;
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final Settings s = app.settings();

    // set invalid settings data
    s.superuserIPs = <String>['127.0.0.1', ''];
    s.meta.appName = '';
    s.logs.maxDays = -10;
    s.smtp.enabled = true;
    s.smtp.host = '';
    s.s3.enabled = true;
    s.s3.endpoint = 'invalid';
    s.backups.cron = 'invalid';
    s.backups.cronMaxKeep = -10;
    s.batch.enabled = true;
    s.batch.maxRequests = -1;
    s.batch.timeout = -1;
    s.rateLimits.enabled = true;
    s.rateLimits.rules = <RateLimitRule>[];

    // check if Validate() is triggering the members validate methods.
    err = await errOf(() => app.validate(s));
    if (err == null) {
      fail('Expected error, got nil');
    }

    final List<String> expectations = <String>[
      '"superuserIPs":{',
      '"meta":{',
      '"logs":{',
      '"smtp":{',
      '"s3":{',
      '"backups":{',
      '"batch":{',
      '"rateLimits":{',
    ];

    final String errBytes = encodeJson(err);
    final String jsonErr = errBytes;
    for (final String expected in expectations) {
      if (!jsonErr.contains(expected)) {
        fail('Expected error key $expected in $jsonErr');
      }
    }
  });

  group('MetaConfigValidate', () {
    final List<_MetaConfigValidate0> scenarios = <_MetaConfigValidate0>[
      (
        name: 'zero values',
        config: (MetaConfig()),
        expectedErrors: <String>[
          'appName',
          'appURL',
          'senderName',
          'senderAddress',
        ],
      ),
      (
        name: 'invalid data',
        config: (MetaConfig()
          ..accentColor = '#fff'
          ..appName = ('a' * (300))
          ..appURL = 'test'
          ..senderName = ('a' * (300))
          ..senderAddress = 'invalid_email'),
        expectedErrors: <String>[
          'accentColor',
          'appName',
          'appURL',
          'senderName',
          'senderAddress',
        ],
      ),
      (
        name: 'valid data',
        config: (MetaConfig()
          ..accentColor = '#ffffff'
          ..appName = 'test'
          ..appURL = 'https://example.com'
          ..senderName = 'test'
          ..senderAddress = 'test@example.com'),
        expectedErrors: <String>[],
      ),
    ];

    for (final _MetaConfigValidate0 s in scenarios) {
      test(s.name, () async {
        final Object? result = await errOf(() => s.config.validate());

        testValidationErrors(result, s.expectedErrors);
      });
    }
  });

  group('LogsConfigValidate', () {
    final List<_LogsConfigValidate0> scenarios = <_LogsConfigValidate0>[
      (name: 'zero values', config: (LogsConfig()), expectedErrors: <String>[]),
      (
        name: 'invalid data',
        config: (LogsConfig()
          ..maxDays = -1
          ..maxDataSize = -1),
        expectedErrors: <String>['maxDays', 'maxDataSize'],
      ),
      (
        name: 'valid data',
        config: (LogsConfig()..maxDays = 2),
        expectedErrors: <String>[],
      ),
    ];

    for (final _LogsConfigValidate0 s in scenarios) {
      test(s.name, () async {
        final Object? result = await errOf(() => s.config.validate());

        testValidationErrors(result, s.expectedErrors);
      });
    }
  });

  group('SMTPConfigValidate', () {
    final List<_SMTPConfigValidate0> scenarios = <_SMTPConfigValidate0>[
      (
        name: 'zero values (disabled)',
        config: (SMTPConfig()),
        expectedErrors: <String>[],
      ),
      (
        name: 'zero values (enabled)',
        config: (SMTPConfig()..enabled = true),
        expectedErrors: <String>['host', 'port'],
      ),
      (
        name: 'invalid data',
        config: (SMTPConfig()
          ..enabled = true
          ..host = 'test:test:test'
          ..port = -10
          ..localName = 'invalid!'
          ..authMethod = 'invalid'),
        expectedErrors: <String>['host', 'port', 'authMethod', 'localName'],
      ),
      (
        name: 'valid data (no explicit auth method and localName)',
        config: (SMTPConfig()
          ..enabled = true
          ..host = 'example.com'
          ..port = 100
          ..tls = true),
        expectedErrors: <String>[],
      ),
      (
        name: 'valid data (explicit auth method and localName)',
        config: (SMTPConfig()
          ..enabled = true
          ..host = 'example.com'
          ..port = 100
          ..authMethod = smtpAuthLogin
          ..localName = 'example.com'),
        expectedErrors: <String>[],
      ),
    ];

    for (final _SMTPConfigValidate0 s in scenarios) {
      test(s.name, () async {
        final Object? result = await errOf(() => s.config.validate());

        testValidationErrors(result, s.expectedErrors);
      });
    }
  });

  group('S3ConfigValidate', () {
    final List<_S3ConfigValidate0> scenarios = <_S3ConfigValidate0>[
      (
        name: 'zero values (disabled)',
        config: (S3Config()),
        expectedErrors: <String>[],
      ),
      (
        name: 'zero values (enabled)',
        config: (S3Config()..enabled = true),
        expectedErrors: <String>[
          'bucket',
          'region',
          'endpoint',
          'accessKey',
          'secret',
        ],
      ),
      (
        name: 'invalid data',
        config: (S3Config()
          ..enabled = true
          ..endpoint = 'test:test:test'),
        expectedErrors: <String>[
          'bucket',
          'region',
          'endpoint',
          'accessKey',
          'secret',
        ],
      ),
      (
        name: 'valid data (url endpoint)',
        config: (S3Config()
          ..enabled = true
          ..endpoint = 'https://localhost:8090'
          ..bucket = 'test'
          ..region = 'test'
          ..accessKey = 'test'
          ..secret = 'test'),
        expectedErrors: <String>[],
      ),
      (
        name: 'valid data (hostname endpoint)',
        config: (S3Config()
          ..enabled = true
          ..endpoint = 'example.com'
          ..bucket = 'test'
          ..region = 'test'
          ..accessKey = 'test'
          ..secret = 'test'),
        expectedErrors: <String>[],
      ),
    ];

    for (final _S3ConfigValidate0 s in scenarios) {
      test(s.name, () async {
        final Object? result = await errOf(() => s.config.validate());

        testValidationErrors(result, s.expectedErrors);
      });
    }
  });

  group('BackupsConfigValidate', () {
    final List<_BackupsConfigValidate0> scenarios = <_BackupsConfigValidate0>[
      (
        name: 'zero value',
        config: (BackupsConfig()),
        expectedErrors: <String>[],
      ),
      (
        name: 'invalid cron',
        config: (BackupsConfig()
          ..cron = 'invalid'
          ..cronMaxKeep = 0),
        expectedErrors: <String>['cron', 'cronMaxKeep'],
      ),
      (
        name: 'invalid enabled S3',
        config: (BackupsConfig()..s3 = (S3Config()..enabled = true)),
        expectedErrors: <String>['s3'],
      ),
      (
        name: 'valid data',
        config: (BackupsConfig()
          ..s3 = (S3Config()
            ..enabled = true
            ..endpoint = 'example.com'
            ..bucket = 'test'
            ..region = 'test'
            ..accessKey = 'test'
            ..secret = 'test')
          ..cron = '*/10 * * * *'
          ..cronMaxKeep = 1),
        expectedErrors: <String>[],
      ),
    ];

    for (final _BackupsConfigValidate0 s in scenarios) {
      test(s.name, () async {
        final Object? result = await errOf(() => s.config.validate());

        testValidationErrors(result, s.expectedErrors);
      });
    }
  });

  group('BatchConfigValidate', () {
    final List<_BatchConfigValidate0> scenarios = <_BatchConfigValidate0>[
      (name: 'zero value', config: (BatchConfig()), expectedErrors: <String>[]),
      (
        name: 'zero value (enabled)',
        config: (BatchConfig()..enabled = true),
        expectedErrors: <String>['maxRequests', 'timeout'],
      ),
      (
        name: 'invalid data (negative values)',
        config: (BatchConfig()
          ..maxRequests = -1
          ..timeout = -1
          ..maxBodySize = -1),
        expectedErrors: <String>['maxRequests', 'timeout', 'maxBodySize'],
      ),
      (
        name: 'min fields valid data',
        config: (BatchConfig()
          ..enabled = true
          ..maxRequests = 1
          ..timeout = 1),
        expectedErrors: <String>[],
      ),
      (
        name: 'all fields valid data',
        config: (BatchConfig()
          ..enabled = true
          ..maxRequests = 10
          ..timeout = 1
          ..maxBodySize = 1),
        expectedErrors: <String>[],
      ),
    ];

    for (final _BatchConfigValidate0 s in scenarios) {
      test(s.name, () async {
        final Object? result = await errOf(() => s.config.validate());

        testValidationErrors(result, s.expectedErrors);
      });
    }
  });

  group('RateLimitsConfigValidate', () {
    final List<_RateLimitsConfigValidate0> scenarios =
        <_RateLimitsConfigValidate0>[
          (
            name: 'zero value (disabled)',
            config: (RateLimitsConfig()),
            expectedErrors: <String>[],
          ),
          (
            name: 'zero value (enabled)',
            config: (RateLimitsConfig()..enabled = true),
            expectedErrors: <String>['rules'],
          ),
          (
            name: 'invalid data',
            config: (RateLimitsConfig()
              ..enabled = true
              ..excludedIPs = <String>['', '127.0.0.1']
              ..rules = <RateLimitRule>[
                RateLimitRule(label: '/123abc/', duration: 1, maxRequests: 2),
                RateLimitRule(label: '!abc', duration: -1, maxRequests: -1),
              ]),
            expectedErrors: <String>['rules', 'excludedIPs'],
          ),
          (
            name: 'valid data',
            config: (RateLimitsConfig()
              ..enabled = true
              ..excludedIPs = <String>['127.0.0.1', '10.0.0.1/20']
              ..rules = <RateLimitRule>[
                RateLimitRule(label: '123_abc', duration: 1, maxRequests: 2),
                RateLimitRule(label: '/456-abc', duration: 1, maxRequests: 2),
              ]),
            expectedErrors: <String>[],
          ),
          (
            name: 'duplicated rules with the same audience',
            config: (RateLimitsConfig()
              ..enabled = true
              ..rules = <RateLimitRule>[
                RateLimitRule(label: '/a', duration: 1, maxRequests: 2),
                RateLimitRule(label: '/a', duration: 2, maxRequests: 3),
              ]),
            expectedErrors: <String>['rules'],
          ),
          (
            name: 'duplicated rule with conflicting audience (A)',
            config: (RateLimitsConfig()
              ..enabled = true
              ..rules = <RateLimitRule>[
                RateLimitRule(label: '/a', duration: 1, maxRequests: 2),
                RateLimitRule(
                  label: '/a',
                  duration: 1,
                  maxRequests: 2,
                  audience: rateLimitRuleAudienceGuest,
                ),
              ]),
            expectedErrors: <String>['rules'],
          ),
          (
            name: 'duplicated rule with conflicting audience (B)',
            config: (RateLimitsConfig()
              ..enabled = true
              ..rules = <RateLimitRule>[
                RateLimitRule(
                  label: '/a',
                  duration: 1,
                  maxRequests: 2,
                  audience: rateLimitRuleAudienceAuth,
                ),
                RateLimitRule(label: '/a', duration: 1, maxRequests: 2),
              ]),
            expectedErrors: <String>['rules'],
          ),
          (
            name: 'duplicated rule with non-conflicting audience',
            config: (RateLimitsConfig()
              ..enabled = true
              ..rules = <RateLimitRule>[
                RateLimitRule(
                  label: '/a',
                  duration: 1,
                  maxRequests: 2,
                  audience: rateLimitRuleAudienceAuth,
                ),
                RateLimitRule(
                  label: '/a',
                  duration: 1,
                  maxRequests: 2,
                  audience: rateLimitRuleAudienceGuest,
                ),
              ]),
            expectedErrors: <String>[],
          ),
        ];

    for (final _RateLimitsConfigValidate0 s in scenarios) {
      test(s.name, () async {
        final Object? result = await errOf(() => s.config.validate());

        testValidationErrors(result, s.expectedErrors);
      });
    }
  });

  group('RateLimitsFindRateLimitRule', () {
    final RateLimitsConfig limits = RateLimitsConfig()
      ..rules = <RateLimitRule>[
        RateLimitRule(label: 'abc'),
        RateLimitRule(label: 'def', audience: rateLimitRuleAudienceGuest),
        RateLimitRule(label: '/test/a', audience: rateLimitRuleAudienceGuest),
        RateLimitRule(label: 'POST /test/a'),
        RateLimitRule(label: '/test/a/', audience: rateLimitRuleAudienceAuth),
        RateLimitRule(label: 'POST /test/a/'),
      ];

    final List<_RateLimitsFindRateLimitRule0>
    scenarios = <_RateLimitsFindRateLimitRule0>[
      (labels: <String>[], audience: <String>[], expected: ''),
      (labels: <String>['missing'], audience: <String>[], expected: ''),
      (labels: <String>['abc'], audience: <String>[], expected: 'abc'),
      (
        labels: <String>['abc'],
        audience: <String>[rateLimitRuleAudienceGuest],
        expected: '',
      ),
      (
        labels: <String>['abc'],
        audience: <String>[rateLimitRuleAudienceAuth],
        expected: '',
      ),
      (
        labels: <String>['def'],
        audience: <String>[rateLimitRuleAudienceGuest],
        expected: 'def',
      ),
      (
        labels: <String>['def'],
        audience: <String>[rateLimitRuleAudienceAuth],
        expected: '',
      ),
      (labels: <String>['/test'], audience: <String>[], expected: ''),
      (labels: <String>['/test/a'], audience: <String>[], expected: '/test/a'),
      (
        labels: <String>['/test/a'],
        audience: <String>[rateLimitRuleAudienceAuth],
        expected: '/test/a/',
      ),
      (
        labels: <String>['/test/a'],
        audience: <String>[rateLimitRuleAudienceGuest],
        expected: '/test/a',
      ),
      (labels: <String>['GET /test/a'], audience: <String>[], expected: ''),
      (
        labels: <String>['POST /test/a'],
        audience: <String>[],
        expected: 'POST /test/a',
      ),
      (
        labels: <String>['/test/a/b/c'],
        audience: <String>[],
        expected: '/test/a/',
      ),
      (
        labels: <String>['/test/a/b/c'],
        audience: <String>[rateLimitRuleAudienceAuth],
        expected: '/test/a/',
      ),
      (
        labels: <String>['/test/a/b/c'],
        audience: <String>[rateLimitRuleAudienceGuest],
        expected: '',
      ),
      (labels: <String>['GET /test/a/b/c'], audience: <String>[], expected: ''),
      (
        labels: <String>['POST /test/a/b/c'],
        audience: <String>[],
        expected: 'POST /test/a/',
      ),
      (
        labels: <String>['/test/a', 'abc'],
        audience: <String>[],
        expected: '/test/a',
      ),
    ];

    for (final _RateLimitsFindRateLimitRule0 s in scenarios) {
      test('${s.labels.join('_')}:${s.audience.join('_')}', () async {
        final RateLimitRule? rule = limits.findRateLimitRule(
          s.labels,
          s.audience,
        );

        final bool hasLabel = (rule?.label ?? '') != '';
        if (hasLabel != (rule != null)) {
          fail('Expected hasLabel $hasLabel, got ${rule != null}');
        }

        if ((rule?.label ?? '') != s.expected) {
          fail(
            'Expected rule with label ${s.expected}, got ${rule?.label ?? ''}',
          );
        }
      });
    }
  });

  group('RateLimitRuleValidate', () {
    final List<_RateLimitRuleValidate0> scenarios = <_RateLimitRuleValidate0>[
      (
        name: 'zero value',
        rule: (RateLimitRule()),
        expectedErrors: <String>['label', 'duration', 'maxRequests'],
      ),
      (
        name: 'invalid data',
        rule: (RateLimitRule()
          ..label = '@abc'
          ..duration = -1
          ..maxRequests = -1
          ..audience = 'invalid'),
        expectedErrors: <String>[
          'label',
          'duration',
          'maxRequests',
          'audience',
        ],
      ),
      (
        name: 'valid data (name)',
        rule: (RateLimitRule()
          ..label = 'abc:123'
          ..duration = 1
          ..maxRequests = 1),
        expectedErrors: <String>[],
      ),
      (
        name: 'valid data (name:action)',
        rule: (RateLimitRule()
          ..label = 'abc:123'
          ..duration = 1
          ..maxRequests = 1),
        expectedErrors: <String>[],
      ),
      (
        name: 'valid data (*:action)',
        rule: (RateLimitRule()
          ..label = '*:123'
          ..duration = 1
          ..maxRequests = 1),
        expectedErrors: <String>[],
      ),
      (
        name: 'valid data (path /a/b)',
        rule: (RateLimitRule()
          ..label = '/a/b'
          ..duration = 1
          ..maxRequests = 1),
        expectedErrors: <String>[],
      ),
      (
        name: 'valid data (path POST /a/b)',
        rule: (RateLimitRule()
          ..label = 'POST /a/b/'
          ..duration = 1
          ..maxRequests = 1),
        expectedErrors: <String>[],
      ),
      (
        name: 'invalid audience',
        rule: (RateLimitRule()
          ..label = '/a/b/'
          ..duration = 1
          ..maxRequests = 1
          ..audience = 'invalid'),
        expectedErrors: <String>['audience'],
      ),
      (
        name: 'valid audience - $rateLimitRuleAudienceGuest',
        rule: (RateLimitRule()
          ..label = 'POST /a/b/'
          ..duration = 1
          ..maxRequests = 1
          ..audience = rateLimitRuleAudienceGuest),
        expectedErrors: <String>[],
      ),
      (
        name: 'valid audience - $rateLimitRuleAudienceAuth',
        rule: (RateLimitRule()
          ..label = 'POST /a/b/'
          ..duration = 1
          ..maxRequests = 1
          ..audience = rateLimitRuleAudienceAuth),
        expectedErrors: <String>[],
      ),
    ];

    for (final _RateLimitRuleValidate0 s in scenarios) {
      test(s.name, () async {
        final Object? result = await errOf(() => s.rule.validate());

        testValidationErrors(result, s.expectedErrors);
      });
    }
  });

  group('RateLimitRuleDurationTime', () {
    final List<_RateLimitRuleDurationTime0> scenarios =
        <_RateLimitRuleDurationTime0>[
          (rule: (RateLimitRule()), expected: Duration(seconds: 0)),
          (
            rule: (RateLimitRule()..duration = 1234),
            expected: Duration(seconds: 1234),
          ),
        ];

    for (int i = 0; i < scenarios.length; i++) {
      final _RateLimitRuleDurationTime0 s = scenarios[i];
      test(sprintf_('%d_%d', i, s.rule.duration), () async {
        final Duration result = s.rule.durationTime();

        if (result != s.expected) {
          fail('Expected duration ${s.expected}, got $result');
        }
      });
    }
  });

  group('RateLimitRuleString', () {
    final List<_RateLimitRuleString0> scenarios = <_RateLimitRuleString0>[
      (
        name: 'empty',
        rule: (RateLimitRule()),
        expected: '{"label":"","audience":"","duration":0,"maxRequests":0}',
      ),
      (
        name: 'all fields',
        rule: (RateLimitRule()
          ..label = 'POST /a/b/'
          ..duration = 1
          ..maxRequests = 2
          ..audience = rateLimitRuleAudienceAuth),
        expected: '{"label":"POST /a/b/","audience":"@auth","duration":1,"maxRequests":2}',
      ),
    ];

    for (final _RateLimitRuleString0 s in scenarios) {
      test(s.name, () async {
        final String result = s.rule.toString();

        if (result != s.expected) {
          fail('Expected string\n${s.expected}\ngot\n$result');
        }
      });
    }
  });
}
