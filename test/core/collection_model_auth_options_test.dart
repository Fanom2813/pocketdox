// Ported from: core/collection_model_auth_options_test.go
import 'dart:async';
import 'dart:convert';

import 'package:pocketdox/src/core/field_text.dart';
import 'package:pocketdox/src/core/db_model.dart';
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/tools/types/types.dart';
import 'package:pocketdox/src/tools/auth/auth.dart'
    show Provider, ProviderFactoryFunc, providers;
import 'package:pocketdox/src/core/json_load.dart' show JsonObject;
import 'package:test/test.dart';

import '../support/request.dart';
import '../support/test_app.dart';
import '../support/validation_errors.dart';
import '../support/sprintf.dart';
import '../support/step.dart';

typedef _CollectionAuthOptionsValidate0 = ({
  String name,
  FutureOr<Collection> Function(App app) collection,
  List<String> expectedErrors,
});
typedef _EmailTemplateValidate0 = ({
  String name,
  EmailTemplate template,
  List<String> expectedErrors,
});
typedef _EmailTemplateResolve0 = ({
  String name,
  Map<String, Object?>? placeholders,
  EmailTemplate template,
  String expectedSubject,
  String expectedBody,
});
typedef _TokenConfigValidate0 = ({
  String name,
  TokenConfig config,
  List<String> expectedErrors,
});
typedef _TokenConfigDurationTime0 = ({TokenConfig config, Duration expected});
typedef _AuthAlertConfigValidate0 = ({
  String name,
  AuthAlertConfig config,
  List<String> expectedErrors,
});
typedef _OTPConfigValidate0 = ({
  String name,
  OTPConfig config,
  List<String> expectedErrors,
});
typedef _OTPConfigDurationTime0 = ({OTPConfig config, Duration expected});
typedef _MFAConfigValidate0 = ({
  String name,
  MFAConfig config,
  List<String> expectedErrors,
});
typedef _MFAConfigDurationTime0 = ({MFAConfig config, Duration expected});
typedef _PasswordAuthConfigValidate0 = ({
  String name,
  PasswordAuthConfig config,
  List<String> expectedErrors,
});
typedef _OAuth2ConfigUnmarshalJSON0 = ({
  String name,
  String newJSON,
  String expected,
});
typedef _OAuth2ConfigGetProviderConfig0 = ({
  String name,
  String providerName,
  OAuth2Config config,
  bool expectedExists,
});
typedef _OAuth2ConfigValidate0 = ({
  String name,
  OAuth2Config config,
  List<String> expectedErrors,
});
typedef _OAuth2ProviderConfigValidate0 = ({
  String name,
  OAuth2ProviderConfig config,
  List<String> expectedErrors,
});
typedef _OAuth2ProviderConfigInitProvider0 = ({
  String name,
  OAuth2ProviderConfig config,
  OAuth2ProviderConfig expectedConfig,
  bool expectedError,
});

void main() {
  test('CollectionAuthOptionsValidate', () async {
    final List<_CollectionAuthOptionsValidate0> scenarios =
        <_CollectionAuthOptionsValidate0>[
          (
            name: 'nil authRule',
            collection: (App app) async {
              final Collection c = newAuthCollection('new_auth');
              c.authRule = null;
              return c;
            },
            expectedErrors: <String>[],
          ),
          (
            name: 'empty authRule',
            collection: (App app) async {
              final Collection c = newAuthCollection('new_auth');
              c.authRule = ('');
              return c;
            },
            expectedErrors: <String>[],
          ),
          (
            name: 'invalid authRule',
            collection: (App app) async {
              final Collection c = newAuthCollection('new_auth');
              c.authRule = ('missing != \'\'');
              return c;
            },
            expectedErrors: <String>['authRule'],
          ),
          (
            name: 'valid authRule',
            collection: (App app) async {
              final Collection c = newAuthCollection('new_auth');
              c.authRule = ('id != \'\'');
              return c;
            },
            expectedErrors: <String>[],
          ),
          (
            name: 'nil manageRule',
            collection: (App app) async {
              final Collection c = newAuthCollection('new_auth');
              c.manageRule = null;
              return c;
            },
            expectedErrors: <String>[],
          ),
          (
            name: 'empty manageRule',
            collection: (App app) async {
              final Collection c = newAuthCollection('new_auth');
              c.manageRule = ('');
              return c;
            },
            expectedErrors: <String>['manageRule'],
          ),
          (
            name: 'invalid manageRule',
            collection: (App app) async {
              final Collection c = newAuthCollection('new_auth');
              c.manageRule = ('missing != \'\'');
              return c;
            },
            expectedErrors: <String>['manageRule'],
          ),
          (
            name: 'valid manageRule',
            collection: (App app) async {
              final Collection c = newAuthCollection('new_auth');
              c.manageRule = ('id != \'\'');
              return c;
            },
            expectedErrors: <String>[],
          ),
          (
            name: 'trigger passwordAuth validations',
            collection: (App app) async {
              final Collection c = newAuthCollection('new_auth');
              c.passwordAuth = (PasswordAuthConfig()..enabled = true);
              return c;
            },
            expectedErrors: <String>['passwordAuth'],
          ),
          (
            name: 'passwordAuth with non-unique identity fields',
            collection: (App app) async {
              final Collection c = newAuthCollection('new_auth');
              c.fields.add((TextField()..name = 'test'));
              c.passwordAuth = (PasswordAuthConfig()
                ..enabled = true
                ..identityFields = <String>['email', 'test']);
              return c;
            },
            expectedErrors: <String>['passwordAuth'],
          ),
          (
            name: 'passwordAuth with non-unique identity fields',
            collection: (App app) async {
              final Collection c = newAuthCollection('new_auth');
              c.fields.add((TextField()..name = 'test'));
              c.addIndex('auth_test_idx', true, 'test', '');
              c.passwordAuth = (PasswordAuthConfig()
                ..enabled = true
                ..identityFields = <String>['email', 'test']);
              return c;
            },
            expectedErrors: <String>[],
          ),
          (
            name: 'trigger oauth2 validations',
            collection: (App app) async {
              final Collection c = newAuthCollection('new_auth');
              c.oauth2 = (OAuth2Config()
                ..enabled = true
                ..providers = <OAuth2ProviderConfig>[
                  (OAuth2ProviderConfig()..name = 'missing'),
                ]);
              return c;
            },
            expectedErrors: <String>['oauth2'],
          ),
          (
            name: 'trigger otp validations',
            collection: (App app) async {
              final Collection c = newAuthCollection('new_auth');
              c.otp = (OTPConfig()
                ..enabled = true
                ..duration = -10);
              return c;
            },
            expectedErrors: <String>['otp'],
          ),
          (
            name: 'trigger mfa validations',
            collection: (App app) async {
              final Collection c = newAuthCollection('new_auth');
              c.mfa = (MFAConfig()
                ..enabled = true
                ..duration = -10);
              return c;
            },
            expectedErrors: <String>['mfa'],
          ),
          (
            name: 'mfa enabled with < 2 auth methods',
            collection: (App app) async {
              final Collection c = newAuthCollection('new_auth');
              c.mfa.enabled = true;
              c.passwordAuth.enabled = true;
              c.otp.enabled = false;
              c.oauth2.enabled = false;
              return c;
            },
            expectedErrors: <String>['mfa'],
          ),
          (
            name: 'mfa enabled with >= 2 auth methods',
            collection: (App app) async {
              final Collection c = newAuthCollection('new_auth');
              c.mfa.enabled = true;
              c.passwordAuth.enabled = true;
              c.otp.enabled = true;
              c.oauth2.enabled = false;
              return c;
            },
            expectedErrors: <String>[],
          ),
          (
            name: 'mfa disabled with invalid rule',
            collection: (App app) async {
              final Collection c = newAuthCollection('new_auth');
              c.passwordAuth.enabled = true;
              c.otp.enabled = true;
              c.mfa.enabled = false;
              c.mfa.rule = 'invalid';
              return c;
            },
            expectedErrors: <String>[],
          ),
          (
            name: 'mfa enabled with invalid rule',
            collection: (App app) async {
              final Collection c = newAuthCollection('new_auth');
              c.passwordAuth.enabled = true;
              c.otp.enabled = true;
              c.mfa.enabled = true;
              c.mfa.rule = 'invalid';
              return c;
            },
            expectedErrors: <String>['mfa'],
          ),
          (
            name: 'mfa enabled with valid rule',
            collection: (App app) async {
              final Collection c = newAuthCollection('new_auth');
              c.passwordAuth.enabled = true;
              c.otp.enabled = true;
              c.mfa.enabled = true;
              c.mfa.rule = '1=1';
              return c;
            },
            expectedErrors: <String>[],
          ),
          (
            name: 'trigger authToken validations',
            collection: (App app) async {
              final Collection c = newAuthCollection('new_auth');
              c.authToken.secret = '';
              return c;
            },
            expectedErrors: <String>['authToken'],
          ),
          (
            name: 'trigger passwordResetToken validations',
            collection: (App app) async {
              final Collection c = newAuthCollection('new_auth');
              c.passwordResetToken.secret = '';
              return c;
            },
            expectedErrors: <String>['passwordResetToken'],
          ),
          (
            name: 'trigger emailChangeToken validations',
            collection: (App app) async {
              final Collection c = newAuthCollection('new_auth');
              c.emailChangeToken.secret = '';
              return c;
            },
            expectedErrors: <String>['emailChangeToken'],
          ),
          (
            name: 'trigger verificationToken validations',
            collection: (App app) async {
              final Collection c = newAuthCollection('new_auth');
              c.verificationToken.secret = '';
              return c;
            },
            expectedErrors: <String>['verificationToken'],
          ),
          (
            name: 'trigger fileToken validations',
            collection: (App app) async {
              final Collection c = newAuthCollection('new_auth');
              c.fileToken.secret = '';
              return c;
            },
            expectedErrors: <String>['fileToken'],
          ),
          (
            name: 'trigger verificationTemplate validations',
            collection: (App app) async {
              final Collection c = newAuthCollection('new_auth');
              c.verificationTemplate.body = '';
              return c;
            },
            expectedErrors: <String>['verificationTemplate'],
          ),
          (
            name: 'trigger resetPasswordTemplate validations',
            collection: (App app) async {
              final Collection c = newAuthCollection('new_auth');
              c.resetPasswordTemplate.body = '';
              return c;
            },
            expectedErrors: <String>['resetPasswordTemplate'],
          ),
          (
            name: 'trigger confirmEmailChangeTemplate validations',
            collection: (App app) async {
              final Collection c = newAuthCollection('new_auth');
              c.confirmEmailChangeTemplate.body = '';
              return c;
            },
            expectedErrors: <String>['confirmEmailChangeTemplate'],
          ),
        ];

    for (final _CollectionAuthOptionsValidate0 s in scenarios) {
      await step(s.name, () async {
        final TestApp app = await newTestApp();
        addTearDown(app.cleanup);

        final Model collection = await s.collection(app);

        final Object? result = await errOf(() => app.validate(collection));

        testValidationErrors(result, s.expectedErrors);
      });
    }
  });

  group('EmailTemplateValidate', () {
    final List<_EmailTemplateValidate0> scenarios = <_EmailTemplateValidate0>[
      (
        name: 'zero value',
        template: (EmailTemplate()),
        expectedErrors: <String>['subject', 'body'],
      ),
      (
        name: 'non-empty data',
        template: (EmailTemplate()
          ..subject = 'a'
          ..body = 'b'),
        expectedErrors: <String>[],
      ),
    ];

    for (final _EmailTemplateValidate0 s in scenarios) {
      test(s.name, () async {
        final Object? result = await errOf(() => s.template.validate());

        testValidationErrors(result, s.expectedErrors);
      });
    }
  });

  group('EmailTemplateResolve', () {
    final EmailTemplate template = (EmailTemplate()
      ..subject = 'test_subject {PARAM3} {PARAM1}-{PARAM2} repeat-{PARAM1}'
      ..body = 'test_body {PARAM3} {PARAM2}-{PARAM1} repeat-{PARAM2}');

    final List<_EmailTemplateResolve0> scenarios = <_EmailTemplateResolve0>[
      (
        name: 'no placeholders',
        placeholders: null,
        template: template,
        expectedSubject: template.subject,
        expectedBody: template.body,
      ),
      (
        name: 'no matching placeholders',
        placeholders: <String, Object?>{'{A}': 'abc', '{B}': 456},
        template: template,
        expectedSubject: template.subject,
        expectedBody: template.body,
      ),
      (
        name: 'at least one matching placeholder',
        placeholders: <String, Object?>{'{PARAM1}': 'abc', '{PARAM2}': 456},
        template: template,
        expectedSubject: 'test_subject {PARAM3} abc-456 repeat-abc',
        expectedBody: 'test_body {PARAM3} 456-abc repeat-456',
      ),
    ];

    for (final _EmailTemplateResolve0 s in scenarios) {
      test(s.name, () async {
        final (String subject, String body) = s.template.resolve(
          s.placeholders ?? <String, Object?>{},
        );

        if (subject != s.expectedSubject) {
          fail('Expected subject\n${s.expectedSubject}\ngot\n$subject');
        }

        if (body != s.expectedBody) {
          fail('Expected body\n${s.expectedBody}\ngot\n$body');
        }
      });
    }
  });

  group('TokenConfigValidate', () {
    final List<_TokenConfigValidate0> scenarios = <_TokenConfigValidate0>[
      (
        name: 'zero value',
        config: (TokenConfig()),
        expectedErrors: <String>['secret', 'duration'],
      ),
      (
        name: 'invalid data',
        config: (TokenConfig()
          ..secret = ('a' * (29))
          ..duration = 9),
        expectedErrors: <String>['secret', 'duration'],
      ),
      (
        name: 'valid data',
        config: (TokenConfig()
          ..secret = ('a' * (30))
          ..duration = 10),
        expectedErrors: <String>[],
      ),
    ];

    for (final _TokenConfigValidate0 s in scenarios) {
      test(s.name, () async {
        final Object? result = await errOf(() => s.config.validate());

        testValidationErrors(result, s.expectedErrors);
      });
    }
  });

  group('TokenConfigDurationTime', () {
    final List<_TokenConfigDurationTime0> scenarios =
        <_TokenConfigDurationTime0>[
          (config: (TokenConfig()), expected: Duration(seconds: 0)),
          (
            config: (TokenConfig()..duration = 1234),
            expected: Duration(seconds: 1234),
          ),
        ];

    for (int i = 0; i < scenarios.length; i++) {
      final _TokenConfigDurationTime0 s = scenarios[i];
      test(sprintf_('%d_%d', i, s.config.duration), () async {
        final Duration result = s.config.durationTime();

        if (result != s.expected) {
          fail('Expected duration ${s.expected}, got $result');
        }
      });
    }
  });

  group('AuthAlertConfigValidate', () {
    final List<_AuthAlertConfigValidate0> scenarios =
        <_AuthAlertConfigValidate0>[
          (
            name: 'zero value (disabled)',
            config: (AuthAlertConfig()),
            expectedErrors: <String>['emailTemplate'],
          ),
          (
            name: 'zero value (enabled)',
            config: (AuthAlertConfig()..enabled = true),
            expectedErrors: <String>['emailTemplate'],
          ),
          (
            name: 'invalid template',
            config: (AuthAlertConfig()
              ..emailTemplate = (EmailTemplate()
                ..body = ''
                ..subject = 'b')),
            expectedErrors: <String>['emailTemplate'],
          ),
          (
            name: 'valid data',
            config: (AuthAlertConfig()
              ..emailTemplate = (EmailTemplate()
                ..body = 'a'
                ..subject = 'b')),
            expectedErrors: <String>[],
          ),
        ];

    for (final _AuthAlertConfigValidate0 s in scenarios) {
      test(s.name, () async {
        final Object? result = await errOf(() => s.config.validate());

        testValidationErrors(result, s.expectedErrors);
      });
    }
  });

  group('OTPConfigValidate', () {
    final List<_OTPConfigValidate0> scenarios = <_OTPConfigValidate0>[
      (
        name: 'zero value (disabled)',
        config: (OTPConfig()),
        expectedErrors: <String>['emailTemplate'],
      ),
      (
        name: 'zero value (enabled)',
        config: (OTPConfig()..enabled = true),
        expectedErrors: <String>['duration', 'length', 'emailTemplate'],
      ),
      (
        name: 'invalid length (< 3)',
        config: (OTPConfig()
          ..enabled = true
          ..emailTemplate = (EmailTemplate()
            ..body = 'a'
            ..subject = 'b')
          ..duration = 100
          ..length = 3),
        expectedErrors: <String>['length'],
      ),
      (
        name: 'invalid duration (< 10)',
        config: (OTPConfig()
          ..enabled = true
          ..emailTemplate = (EmailTemplate()
            ..body = 'a'
            ..subject = 'b')
          ..duration = 9
          ..length = 100),
        expectedErrors: <String>['duration'],
      ),
      (
        name: 'invalid duration (> 86400)',
        config: (OTPConfig()
          ..enabled = true
          ..emailTemplate = (EmailTemplate()
            ..body = 'a'
            ..subject = 'b')
          ..duration = 86401
          ..length = 100),
        expectedErrors: <String>['duration'],
      ),
      (
        name: 'invalid template (triggering EmailTemplate validations)',
        config: (OTPConfig()
          ..enabled = true
          ..emailTemplate = (EmailTemplate()
            ..body = ''
            ..subject = 'b')
          ..duration = 86400
          ..length = 4),
        expectedErrors: <String>['emailTemplate'],
      ),
      (
        name: 'valid data',
        config: (OTPConfig()
          ..enabled = true
          ..emailTemplate = (EmailTemplate()
            ..body = 'a'
            ..subject = 'b')
          ..duration = 86400
          ..length = 4),
        expectedErrors: <String>[],
      ),
    ];

    for (final _OTPConfigValidate0 s in scenarios) {
      test(s.name, () async {
        final Object? result = await errOf(() => s.config.validate());

        testValidationErrors(result, s.expectedErrors);
      });
    }
  });

  group('OTPConfigDurationTime', () {
    final List<_OTPConfigDurationTime0> scenarios = <_OTPConfigDurationTime0>[
      (config: (OTPConfig()), expected: Duration(seconds: 0)),
      (
        config: (OTPConfig()..duration = 1234),
        expected: Duration(seconds: 1234),
      ),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final _OTPConfigDurationTime0 s = scenarios[i];
      test(sprintf_('%d_%d', i, s.config.duration), () async {
        final Duration result = s.config.durationTime();

        if (result != s.expected) {
          fail('Expected duration ${s.expected}, got $result');
        }
      });
    }
  });

  group('MFAConfigValidate', () {
    final List<_MFAConfigValidate0> scenarios = <_MFAConfigValidate0>[
      (
        name: 'zero value (disabled)',
        config: (MFAConfig()),
        expectedErrors: <String>[],
      ),
      (
        name: 'zero value (enabled)',
        config: (MFAConfig()..enabled = true),
        expectedErrors: <String>['duration'],
      ),
      (
        name: 'invalid duration (< 10)',
        config: (MFAConfig()
          ..enabled = true
          ..duration = 9),
        expectedErrors: <String>['duration'],
      ),
      (
        name: 'invalid duration (> 86400)',
        config: (MFAConfig()
          ..enabled = true
          ..duration = 86401),
        expectedErrors: <String>['duration'],
      ),
      (
        name: 'valid data',
        config: (MFAConfig()
          ..enabled = true
          ..duration = 86400),
        expectedErrors: <String>[],
      ),
    ];

    for (final _MFAConfigValidate0 s in scenarios) {
      test(s.name, () async {
        final Object? result = await errOf(() => s.config.validate());

        testValidationErrors(result, s.expectedErrors);
      });
    }
  });

  group('MFAConfigDurationTime', () {
    final List<_MFAConfigDurationTime0> scenarios = <_MFAConfigDurationTime0>[
      (config: (MFAConfig()), expected: Duration(seconds: 0)),
      (
        config: (MFAConfig()..duration = 1234),
        expected: Duration(seconds: 1234),
      ),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final _MFAConfigDurationTime0 s = scenarios[i];
      test(sprintf_('%d_%d', i, s.config.duration), () async {
        final Duration result = s.config.durationTime();

        if (result != s.expected) {
          fail('Expected duration ${s.expected}, got $result');
        }
      });
    }
  });

  group('PasswordAuthConfigValidate', () {
    final List<_PasswordAuthConfigValidate0> scenarios =
        <_PasswordAuthConfigValidate0>[
          (
            name: 'zero value (disabled)',
            config: (PasswordAuthConfig()),
            expectedErrors: <String>[],
          ),
          (
            name: 'zero value (enabled)',
            config: (PasswordAuthConfig()..enabled = true),
            expectedErrors: <String>['identityFields'],
          ),
          (
            name: 'empty values',
            config: (PasswordAuthConfig()
              ..enabled = true
              ..identityFields = <String>['', '']),
            expectedErrors: <String>['identityFields'],
          ),
          (
            name: 'valid data',
            config: (PasswordAuthConfig()
              ..enabled = true
              ..identityFields = <String>['abc']),
            expectedErrors: <String>[],
          ),
        ];

    for (final _PasswordAuthConfigValidate0 s in scenarios) {
      test(s.name, () async {
        final Object? result = await errOf(() => s.config.validate());

        testValidationErrors(result, s.expectedErrors);
      });
    }
  });

  group('OAuth2ConfigUnmarshalJSON', () {
    final List<_OAuth2ConfigUnmarshalJSON0> scenarios =
        <_OAuth2ConfigUnmarshalJSON0>[
          (
            name: 'missing',
            newJSON: '{\n\t\t\t\t"enabled": true,\n\t\t\t\t"mappedFields": {"username": "username_test"}\n\t\t\t}',
            expected: '{"providers":[{"pkce":null,"name":"a","clientId":"a_clientId","clientSecret":"a_clientSecret","authURL":"","tokenURL":"","userInfoURL":"","displayName":"","extra":{}},{"pkce":null,"name":"b","clientId":"b_clientId","clientSecret":"b_clientSecret","authURL":"","tokenURL":"","userInfoURL":"","displayName":"","extra":{}}],"mappedFields":{"id":"","name":"name_test","username":"username_test","avatarURL":""},"enabled":true}',
          ),
          (
            name: 'empty',
            newJSON: '{\n\t\t\t\t"enabled": true,\n\t\t\t\t"mappedFields": {"username": "username_test"},\n\t\t\t\t"providers": []\n\t\t\t}',
            expected: '{"providers":[],"mappedFields":{"id":"","name":"name_test","username":"username_test","avatarURL":""},"enabled":true}',
          ),
          (
            name: 'non-empty',
            newJSON: '{\n\t\t\t\t"enabled": true,\n\t\t\t\t"mappedFields": {"username": "username_test"},\n\t\t\t\t"providers": [\n\t\t\t\t\t{"name": "c", "clientId": "c_clientId", "clientSecret": "c_clientSecret"},\n\t\t\t\t\t{"name": "a", "displayName": "a_displayName"}\n\t\t\t\t]\n\t\t\t}',
            expected: '{"providers":[{"pkce":null,"name":"c","clientId":"c_clientId","clientSecret":"c_clientSecret","authURL":"","tokenURL":"","userInfoURL":"","displayName":"","extra":{}},{"pkce":null,"name":"a","clientId":"a_clientId","clientSecret":"a_clientSecret","authURL":"","tokenURL":"","userInfoURL":"","displayName":"a_displayName","extra":{}}],"mappedFields":{"id":"","name":"name_test","username":"username_test","avatarURL":""},"enabled":true}',
          ),
        ];

    for (final _OAuth2ConfigUnmarshalJSON0 s in scenarios) {
      test(s.name, () async {
        final OAuth2Config config = (OAuth2Config()
          ..enabled = false
          ..mappedFields = (OAuth2KnownFields()..name = 'name_test')
          ..providers = <OAuth2ProviderConfig>[
            (OAuth2ProviderConfig()
              ..name = 'a'
              ..clientId = 'a_clientId'
              ..clientSecret = 'a_clientSecret'),
            (OAuth2ProviderConfig()
              ..name = 'b'
              ..clientId = 'b_clientId'
              ..clientSecret = 'b_clientSecret'),
          ]);

        config.load(JsonObject(jsonDecode(s.newJSON) as Map<String, Object?>));

        final String raw = jsonEncode(
          config.toJson(withSecrets: true),
        ); // Go json.Marshal keeps the struct field order and the secrets
        final String rawStr = raw;

        if (rawStr != s.expected) {
          fail('Expected OAuth2ProviderConfig\n${s.expected}\ngot\n$rawStr');
        }
      });
    }
  });

  group('OAuth2ConfigGetProviderConfig', () {
    final List<_OAuth2ConfigGetProviderConfig0> scenarios =
        <_OAuth2ConfigGetProviderConfig0>[
          (
            name: 'zero value',
            providerName: 'gitlab',
            config: (OAuth2Config()),
            expectedExists: false,
          ),
          (
            name: 'empty config with valid provider',
            providerName: 'gitlab',
            config: (OAuth2Config()),
            expectedExists: false,
          ),
          (
            name: 'non-empty config with missing provider',
            providerName: 'gitlab',
            config: (OAuth2Config()
              ..providers = <OAuth2ProviderConfig>[
                (OAuth2ProviderConfig()..name = 'google'),
                (OAuth2ProviderConfig()..name = 'github'),
              ]),
            expectedExists: false,
          ),
          (
            name: 'config with existing provider',
            providerName: 'github',
            config: (OAuth2Config()
              ..providers = <OAuth2ProviderConfig>[
                (OAuth2ProviderConfig()..name = 'google'),
                (OAuth2ProviderConfig()..name = 'github'),
              ]),
            expectedExists: true,
          ),
        ];

    for (final _OAuth2ConfigGetProviderConfig0 s in scenarios) {
      test(s.name, () async {
        final OAuth2ProviderConfig? config = s.config.getProviderConfig(
          s.providerName,
        );
        final bool exists = config != null;

        if (exists != s.expectedExists) {
          fail('Expected exists ${s.expectedExists}, got $exists');
        }

        if (exists) {
          if (config.name != s.providerName) {
            fail(
              'Expected config with name ${s.providerName}, got ${config.name}',
            );
          }
        }
      });
    }
  });

  group('OAuth2ConfigValidate', () {
    final List<_OAuth2ConfigValidate0> scenarios = <_OAuth2ConfigValidate0>[
      (
        name: 'zero value (disabled)',
        config: (OAuth2Config()),
        expectedErrors: <String>[],
      ),
      (
        name: 'zero value (enabled)',
        config: (OAuth2Config()..enabled = true),
        expectedErrors: <String>[],
      ),
      (
        name: 'unknown provider',
        config: (OAuth2Config()
          ..enabled = true
          ..providers = <OAuth2ProviderConfig>[
            (OAuth2ProviderConfig()
              ..name = 'missing'
              ..clientId = 'abc'
              ..clientSecret = '456'),
          ]),
        expectedErrors: <String>['providers'],
      ),
      (
        name: 'known provider with invalid data',
        config: (OAuth2Config()
          ..enabled = true
          ..providers = <OAuth2ProviderConfig>[
            (OAuth2ProviderConfig()
              ..name = 'gitlab'
              ..clientId = 'abc'
              ..tokenURL = '!invalid!'),
          ]),
        expectedErrors: <String>['providers'],
      ),
      (
        name: 'known provider with valid data',
        config: (OAuth2Config()
          ..enabled = true
          ..providers = <OAuth2ProviderConfig>[
            (OAuth2ProviderConfig()
              ..name = 'gitlab'
              ..clientId = 'abc'
              ..clientSecret = '456'
              ..tokenURL = 'https://example.com'),
          ]),
        expectedErrors: <String>[],
      ),
      (
        name: 'known provider with valid data (duplicated)',
        config: (OAuth2Config()
          ..enabled = true
          ..providers = <OAuth2ProviderConfig>[
            (OAuth2ProviderConfig()
              ..name = 'gitlab'
              ..clientId = 'abc1'
              ..clientSecret = '1'
              ..tokenURL = 'https://example1.com'),
            (OAuth2ProviderConfig()
              ..name = 'google'
              ..clientId = 'abc2'
              ..clientSecret = '2'
              ..tokenURL = 'https://example2.com'),
            (OAuth2ProviderConfig()
              ..name = 'gitlab'
              ..clientId = 'abc3'
              ..clientSecret = '3'
              ..tokenURL = 'https://example3.com'),
          ]),
        expectedErrors: <String>['providers'],
      ),
    ];

    for (final _OAuth2ConfigValidate0 s in scenarios) {
      test(s.name, () async {
        final Object? result = await errOf(() => s.config.validate());

        testValidationErrors(result, s.expectedErrors);
      });
    }
  });

  group('OAuth2ProviderConfigValidate', () {
    final List<_OAuth2ProviderConfigValidate0> scenarios =
        <_OAuth2ProviderConfigValidate0>[
          (
            name: 'zero value',
            config: (OAuth2ProviderConfig()),
            expectedErrors: <String>['name', 'clientId', 'clientSecret'],
          ),
          (
            name: 'minimum valid data',
            config: (OAuth2ProviderConfig()
              ..name = 'gitlab'
              ..clientId = 'abc'
              ..clientSecret = '456'),
            expectedErrors: <String>[],
          ),
          (
            name: 'non-existing provider',
            config: (OAuth2ProviderConfig()
              ..name = 'missing'
              ..clientId = 'abc'
              ..clientSecret = '456'),
            expectedErrors: <String>['name'],
          ),
          (
            name: 'invalid urls',
            config: (OAuth2ProviderConfig()
              ..name = 'gitlab'
              ..clientId = 'abc'
              ..clientSecret = '456'
              ..authURL = '!invalid!'
              ..tokenURL = '!invalid!'
              ..userInfoURL = '!invalid!'),
            expectedErrors: <String>['authURL', 'tokenURL', 'userInfoURL'],
          ),
          (
            name: 'valid urls',
            config: (OAuth2ProviderConfig()
              ..name = 'gitlab'
              ..clientId = 'abc'
              ..clientSecret = '456'
              ..authURL = 'https://example.com/a'
              ..tokenURL = 'https://example.com/b'
              ..userInfoURL = 'https://example.com/c'),
            expectedErrors: <String>[],
          ),
        ];

    for (final _OAuth2ProviderConfigValidate0 s in scenarios) {
      test(s.name, () async {
        final Object? result = await errOf(() => s.config.validate());

        testValidationErrors(result, s.expectedErrors);
      });
    }
  });

  group('OAuth2ProviderConfigInitProvider', () {
    final List<_OAuth2ProviderConfigInitProvider0> scenarios =
        <_OAuth2ProviderConfigInitProvider0>[
          (
            name: 'empty config',
            config: (OAuth2ProviderConfig()),
            expectedConfig: (OAuth2ProviderConfig()),
            expectedError: true,
          ),
          (
            name: 'missing provider',
            config: (OAuth2ProviderConfig()
              ..name = 'missing'
              ..clientId = 'test_ClientId'
              ..clientSecret = 'test_ClientSecret'
              ..authURL = 'test_AuthURL'
              ..tokenURL = 'test_TokenURL'
              ..userInfoURL = 'test_UserInfoURL'
              ..displayName = 'test_DisplayName'
              ..pkce = (true)),
            expectedConfig: (OAuth2ProviderConfig()
              ..name = 'missing'
              ..clientId = 'test_ClientId'
              ..clientSecret = 'test_ClientSecret'
              ..authURL = 'test_AuthURL'
              ..tokenURL = 'test_TokenURL'
              ..userInfoURL = 'test_UserInfoURL'
              ..displayName = 'test_DisplayName'
              ..pkce = (true)),
            expectedError: true,
          ),
          (
            name: 'existing provider minimal',
            config: (OAuth2ProviderConfig()..name = 'gitlab'),
            expectedConfig: (OAuth2ProviderConfig()
              ..name = 'gitlab'
              ..clientId = ''
              ..clientSecret = ''
              ..authURL = 'https://gitlab.com/oauth/authorize'
              ..tokenURL = 'https://gitlab.com/oauth/token'
              ..userInfoURL = 'https://gitlab.com/api/v4/user'
              ..displayName = 'GitLab'
              ..pkce = (true)),
            expectedError: false,
          ),
          (
            name: 'existing provider with all fields',
            config: (OAuth2ProviderConfig()
              ..name = 'gitlab'
              ..clientId = 'test_ClientId'
              ..clientSecret = 'test_ClientSecret'
              ..authURL = 'test_AuthURL'
              ..tokenURL = 'test_TokenURL'
              ..userInfoURL = 'test_UserInfoURL'
              ..displayName = 'test_DisplayName'
              ..pkce = (true)
              ..extra = <String, Object?>{'a': 1}),
            expectedConfig: (OAuth2ProviderConfig()
              ..name = 'gitlab'
              ..clientId = 'test_ClientId'
              ..clientSecret = 'test_ClientSecret'
              ..authURL = 'test_AuthURL'
              ..tokenURL = 'test_TokenURL'
              ..userInfoURL = 'test_UserInfoURL'
              ..displayName = 'test_DisplayName'
              ..pkce = (true)
              ..extra = <String, Object?>{'a': 1}),
            expectedError: false,
          ),
        ];

    for (final _OAuth2ProviderConfigInitProvider0 s in scenarios) {
      test(s.name, () async {
        Object? err;
        Provider? provider;
        err = await errOf(() async {
          provider = s.config.initProvider();
        });

        final bool hasErr = err != null;
        if (hasErr != s.expectedError) {
          fail('Expected hasErr ${s.expectedError}, got $hasErr');
        }

        if (hasErr) {
          if (provider != null) {
            fail('Expected nil provider, got $provider');
          }
          return;
        }
        final Provider p = provider!;

        final ProviderFactoryFunc? factory = providers[s.expectedConfig.name];
        if (factory == null) {
          fail('Missing factory for provider ${s.expectedConfig.name}');
        }

        final String expectedType = factory().runtimeType.toString();
        final String providerType = p.runtimeType.toString();
        if (expectedType != providerType) {
          fail('Expected provider instanceof $expectedType, got $providerType');
        }

        if (p.clientId() != s.expectedConfig.clientId) {
          fail(
            'Expected ClientId ${s.expectedConfig.clientId}, got ${p.clientId()}',
          );
        }

        if (p.clientSecret() != s.expectedConfig.clientSecret) {
          fail(
            'Expected ClientSecret ${s.expectedConfig.clientSecret}, got ${p.clientSecret()}',
          );
        }

        if (p.authURL() != s.expectedConfig.authURL) {
          fail(
            'Expected AuthURL ${s.expectedConfig.authURL}, got ${p.authURL()}',
          );
        }

        if (p.userInfoURL() != s.expectedConfig.userInfoURL) {
          fail(
            'Expected UserInfoURL ${s.expectedConfig.userInfoURL}, got ${p.userInfoURL()}',
          );
        }

        if (p.tokenURL() != s.expectedConfig.tokenURL) {
          fail(
            'Expected TokenURL ${s.expectedConfig.tokenURL}, got ${p.tokenURL()}',
          );
        }

        if (p.displayName() != s.expectedConfig.displayName) {
          fail(
            'Expected DisplayName ${s.expectedConfig.displayName}, got ${p.displayName()}',
          );
        }

        if (p.pkce() != s.expectedConfig.pkce!) {
          fail('Expected PKCE ${s.expectedConfig.pkce}, got ${p.pkce()}');
        }

        final String rawMeta = encodeJson(p.extra());
        final String expectedMeta = encodeJson(s.expectedConfig.extra);
        if (rawMeta != expectedMeta) {
          fail('Expected PKCE ${s.expectedConfig.pkce}, got ${p.pkce()}');
        }
      });
    }
  });
}
