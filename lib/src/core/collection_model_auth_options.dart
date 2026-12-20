// Ported from: core/collection_model_auth_options.go
import 'dart:async';

import '../tools/auth/auth.dart' as auth;
import '../tools/cast.dart';
import '../tools/list/list.dart';
import '../tools/security/security.dart';
import '../tools/types/json_raw.dart' show goJsonValue;
import '../tools/validation/is.dart' as is_;
import '../tools/validation/validation.dart' as validation;
import 'collection_model.dart';
import 'collection_model_auth_templates.dart';
import 'collection_validate.dart';
import 'field.dart';
import 'json_load.dart';

/// CollectionAuthOptions defines the collection options for the "auth" type collections.
mixin CollectionAuthOptions {
  /// AuthRule could be used to specify additional record constraints
  /// applied after record authentication and right before returning the
  /// auth token response to the client.
  ///
  /// For example, to allow only verified users you could set it to
  /// "verified = true".
  ///
  /// Set it to empty string to allow any Auth collection record to authenticate.
  ///
  /// Set it to null to disallow authentication altogether for the collection
  /// (that includes password, OAuth2, etc.).
  String? authRule;

  /// ManageRule gives admin-like permissions to allow fully managing
  /// the auth record(s), eg. changing the password without requiring
  /// to enter the old one, directly updating the verified state and email, etc.
  ///
  /// This rule is executed in addition to the Create and Update API rules.
  String? manageRule;

  /// AuthAlert defines options related to the auth alerts on new device login.
  AuthAlertConfig authAlert = AuthAlertConfig();

  /// OAuth2 specifies whether OAuth2 auth is enabled for the collection
  /// and which OAuth2 providers are allowed.
  OAuth2Config oauth2 = OAuth2Config();

  /// PasswordAuth defines options related to the collection password authentication.
  PasswordAuthConfig passwordAuth = PasswordAuthConfig();

  /// MFA defines options related to the Multi-factor authentication (MFA).
  MFAConfig mfa = MFAConfig();

  /// OTP defines options related to the One-time password authentication (OTP).
  OTPConfig otp = OTPConfig();

  /// Various token configurations
  /// ---
  TokenConfig authToken = TokenConfig();
  TokenConfig passwordResetToken = TokenConfig();
  TokenConfig emailChangeToken = TokenConfig();
  TokenConfig verificationToken = TokenConfig();
  TokenConfig fileToken = TokenConfig();

  /// Default email templates
  /// ---
  EmailTemplate verificationTemplate = EmailTemplate();
  EmailTemplate resetPasswordTemplate = EmailTemplate();
  EmailTemplate confirmEmailChangeTemplate = EmailTemplate();

  void setDefaultAuthOptions() {
    TokenConfig token(int duration) => TokenConfig(secret: randomString(50), duration: duration);

    authRule = '';
    manageRule = null;
    authAlert = AuthAlertConfig(enabled: true, emailTemplate: defaultAuthAlertTemplate());
    oauth2 = OAuth2Config();
    passwordAuth = PasswordAuthConfig(enabled: true, identityFields: <String>[fieldNameEmail]);
    mfa = MFAConfig(duration: 600); // 10min
    otp = OTPConfig(duration: 180, length: 8, emailTemplate: defaultOTPTemplate()); // 3min
    authToken = token(432000); // 5days
    passwordResetToken = token(1800); // 30min
    emailChangeToken = token(1800); // 30min
    verificationToken = token(86400); // 1day
    fileToken = token(180); // 3min
    verificationTemplate = defaultVerificationTemplate();
    resetPasswordTemplate = defaultResetPasswordTemplate();
    confirmEmailChangeTemplate = defaultConfirmEmailChangeTemplate();
  }

  /// Takes over the option objects of [o], without a copy.
  void shareAuthOptions(CollectionAuthOptions o) {
    authRule = o.authRule;
    manageRule = o.manageRule;
    authAlert = o.authAlert;
    oauth2 = o.oauth2;
    passwordAuth = o.passwordAuth;
    mfa = o.mfa;
    otp = o.otp;
    authToken = o.authToken;
    passwordResetToken = o.passwordResetToken;
    emailChangeToken = o.emailChangeToken;
    verificationToken = o.verificationToken;
    fileToken = o.fileToken;
    verificationTemplate = o.verificationTemplate;
    resetPasswordTemplate = o.resetPasswordTemplate;
    confirmEmailChangeTemplate = o.confirmEmailChangeTemplate;
  }

  void loadAuthOptions(JsonObject o) {
    void sub(String key, void Function(JsonObject o) load) {
      final JsonObject? v = o.object(key);
      if (v != null) load(v);
    }

    authRule = o.nullableString('authRule', authRule);
    manageRule = o.nullableString('manageRule', manageRule);
    sub('authAlert', authAlert.load);
    sub('oauth2', oauth2.load);
    sub('passwordAuth', passwordAuth.load);
    sub('mfa', mfa.load);
    sub('otp', otp.load);
    sub('authToken', authToken.load);
    sub('passwordResetToken', passwordResetToken.load);
    sub('emailChangeToken', emailChangeToken.load);
    sub('verificationToken', verificationToken.load);
    sub('fileToken', fileToken.load);
    sub('verificationTemplate', verificationTemplate.load);
    sub('resetPasswordTemplate', resetPasswordTemplate.load);
    sub('confirmEmailChangeTemplate', confirmEmailChangeTemplate.load);
  }

  /// The options as JSON. The secrets are part of it only with [withSecrets] (for the database).
  Map<String, Object?> authOptionsJson({required bool withSecrets}) => <String, Object?>{
    'authRule': authRule,
    'manageRule': manageRule,
    'authAlert': authAlert.toJson(),
    'oauth2': oauth2.toJson(withSecrets: withSecrets),
    'passwordAuth': passwordAuth.toJson(),
    'mfa': mfa.toJson(),
    'otp': otp.toJson(),
    'authToken': authToken.toJson(withSecrets: withSecrets),
    'passwordResetToken': passwordResetToken.toJson(withSecrets: withSecrets),
    'emailChangeToken': emailChangeToken.toJson(withSecrets: withSecrets),
    'verificationToken': verificationToken.toJson(withSecrets: withSecrets),
    'fileToken': fileToken.toJson(withSecrets: withSecrets),
    'verificationTemplate': verificationTemplate.toJson(),
    'resetPasswordTemplate': resetPasswordTemplate.toJson(),
    'confirmEmailChangeTemplate': confirmEmailChangeTemplate.toJson(),
  };

  Future<void> validateAuthOptions(CollectionValidator cv) async {
    await validation.validateAll(<validation.Field>[
      validation.Field('authRule', authRule, <validation.Rule>[
        validation.By(cv.checkRule),
        validation.By(cv.ensureNoSystemRuleChange(cv.original.authRule)),
      ]),
      validation.Field('manageRule', manageRule, <validation.Rule>[
        validation.nilOrNotEmpty,
        validation.By(cv.checkRule),
        validation.By(cv.ensureNoSystemRuleChange(cv.original.manageRule)),
      ]),
      validation.Field('authAlert', authAlert),
      validation.Field('passwordAuth', passwordAuth),
      validation.Field('oauth2', oauth2),
      validation.Field('otp', otp),
      validation.Field('mfa', mfa),
      validation.Field('authToken', authToken),
      validation.Field('passwordResetToken', passwordResetToken),
      validation.Field('emailChangeToken', emailChangeToken),
      validation.Field('verificationToken', verificationToken),
      validation.Field('fileToken', fileToken),
      validation.Field('verificationTemplate', verificationTemplate),
      validation.Field('resetPasswordTemplate', resetPasswordTemplate),
      validation.Field('confirmEmailChangeTemplate', confirmEmailChangeTemplate),
    ]);

    Never fail(String option, String key, Object err) => throw validation.ValidationErrors(<String, Object?>{
      option: validation.ValidationErrors(<String, Object?>{key: err}),
    });

    if (mfa.enabled) {
      // if MFA is enabled require at least 2 auth methods
      //
      // @todo maybe consider disabling the check because if custom auth methods
      // are registered it may fail since we don't have mechanism to detect them at the moment
      final int authsEnabled = <bool>[passwordAuth.enabled, oauth2.enabled, otp.enabled].where((bool v) => v).length;
      if (authsEnabled < 2) {
        fail(
          'mfa',
          'enabled',
          const validation.ValidationError(
            'validation_mfa_not_enough_auths',
            'MFA requires at least 2 auth methods to be enabled.',
          ),
        );
      }
      if (mfa.rule != '') {
        try {
          cv.checkRule(mfa.rule);
          cv.ensureNoSystemRuleChange(cv.original.mfa.rule)(mfa.rule);
        } on Exception catch (e) {
          fail('mfa', 'rule', e);
        }
      }
    }

    // extra check to ensure that only unique identity fields are used
    if (passwordAuth.enabled) {
      try {
        cv.checkFieldsForUniqueIndex(passwordAuth.identityFields);
      } on Exception catch (e) {
        fail('passwordAuth', 'identityFields', e);
      }
    }
  }
}

extension CollectionAuthOptionsFields on Collection {
  void unsetMissingOAuth2MappedFields() {
    if (!isAuth()) return;
    bool missing(String name) => name != '' && this.fields.getByName(name) == null;

    final OAuth2KnownFields mapped = oauth2.mappedFields;
    if (missing(mapped.id)) mapped.id = '';
    if (missing(mapped.name)) mapped.name = '';
    if (missing(mapped.username)) mapped.username = '';
    if (missing(mapped.avatarURL)) mapped.avatarURL = '';
  }
}

// -------------------------------------------------------------------

class EmailTemplate implements validation.Validatable {
  EmailTemplate({this.subject = '', this.body = ''});

  String subject;
  String body;

  void load(JsonObject o) {
    subject = o.string('subject', subject);
    body = o.string('body', body);
  }

  Map<String, Object?> toJson() => <String, Object?>{'subject': subject, 'body': body};

  /// Validate makes EmailTemplate validatable by implementing [validation.Validatable] interface.
  @override
  void validate() => validation.validateAll(<validation.Field>[
    validation.Field('subject', subject, const <validation.Rule>[validation.required]),
    validation.Field('body', body, const <validation.Rule>[validation.required]),
  ]);

  /// Resolve replaces the placeholder parameters in the current email
  /// template and returns its components as ready-to-use strings.
  (String subject, String body) resolve(Map<String, Object?> placeholders) {
    String s = subject;
    String b = body;
    placeholders.forEach((String k, Object? v) {
      final String text = toStringValue(v);
      s = s.replaceAll(k, text);
      b = b.replaceAll(k, text);
    });
    return (s, b);
  }
}

// -------------------------------------------------------------------

class AuthAlertConfig implements validation.Validatable {
  AuthAlertConfig({this.enabled = false, EmailTemplate? emailTemplate})
    : emailTemplate = emailTemplate ?? EmailTemplate();

  bool enabled;
  EmailTemplate emailTemplate;

  void load(JsonObject o) {
    enabled = o.boolean('enabled', enabled);
    final JsonObject? t = o.object('emailTemplate');
    if (t != null) emailTemplate.load(t);
  }

  Map<String, Object?> toJson() => <String, Object?>{'enabled': enabled, 'emailTemplate': emailTemplate.toJson()};

  /// Validate makes AuthAlertConfig validatable by implementing [validation.Validatable] interface.
  @override
  void validate() => validation.validateAll(<validation.Field>[
    // note: for now always run the email template validations even
    // if not enabled since it could be used separately
    validation.Field('emailTemplate', emailTemplate),
  ]);
}

// -------------------------------------------------------------------

class TokenConfig implements validation.Validatable {
  TokenConfig({this.secret = '', this.duration = 0});

  String secret;

  /// Duration specifies how long an issued token to be valid (in seconds)
  int duration;

  void load(JsonObject o) {
    secret = o.string('secret', secret);
    duration = o.integer('duration', duration);
  }

  Map<String, Object?> toJson({bool withSecrets = false}) => <String, Object?>{
    if (withSecrets && secret != '') 'secret': secret,
    'duration': duration,
  };

  /// Validate makes TokenConfig validatable by implementing [validation.Validatable] interface.
  @override
  void validate() => validation.validateAll(<validation.Field>[
    validation.Field('secret', secret, const <validation.Rule>[validation.required, validation.Length(30, 255)]),
    validation.Field('duration', duration, const <validation.Rule>[
      validation.required,
      validation.Min(10),
      validation.Max(94670856), // ~3y max
    ]),
  ]);

  /// DurationTime returns the current Duration as [Duration].
  Duration durationTime() => Duration(seconds: duration);
}

// -------------------------------------------------------------------

class OTPConfig implements validation.Validatable {
  OTPConfig({this.enabled = false, this.duration = 0, this.length = 0, EmailTemplate? emailTemplate})
    : emailTemplate = emailTemplate ?? EmailTemplate();

  bool enabled;

  /// Duration specifies how long the OTP to be valid (in seconds)
  int duration;

  /// Length specifies the auto generated password length.
  int length;

  /// EmailTemplate is the default OTP email template that will be send to the auth record.
  ///
  /// In addition to the system placeholders you can also make use of
  /// emailPlaceholderOTPId and emailPlaceholderOTP.
  EmailTemplate emailTemplate;

  void load(JsonObject o) {
    enabled = o.boolean('enabled', enabled);
    duration = o.integer('duration', duration);
    length = o.integer('length', length);
    final JsonObject? t = o.object('emailTemplate');
    if (t != null) emailTemplate.load(t);
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'enabled': enabled,
    'duration': duration,
    'length': length,
    'emailTemplate': emailTemplate.toJson(),
  };

  /// Validate makes OTPConfig validatable by implementing [validation.Validatable] interface.
  @override
  void validate() => validation.validateAll(<validation.Field>[
    validation.Field('duration', duration, <validation.Rule>[
      validation.When(enabled, const <validation.Rule>[
        validation.required,
        validation.Min(10),
        validation.Max(86400),
      ]),
    ]),
    validation.Field('length', length, <validation.Rule>[
      validation.When(enabled, const <validation.Rule>[validation.required, validation.Min(4)]),
    ]),
    // note: for now always run the email template validations even
    // if not enabled since it could be used separately
    validation.Field('emailTemplate', emailTemplate),
  ]);

  /// DurationTime returns the current Duration as [Duration].
  Duration durationTime() => Duration(seconds: duration);
}

// -------------------------------------------------------------------

class MFAConfig implements validation.Validatable {
  MFAConfig({this.enabled = false, this.duration = 0, this.rule = ''});

  bool enabled;

  /// Duration specifies how long an issued MFA to be valid (in seconds)
  int duration;

  /// Rule is an optional field to restrict MFA only for the records that satisfy the rule.
  ///
  /// Leave it empty to enable MFA for everyone.
  String rule;

  void load(JsonObject o) {
    enabled = o.boolean('enabled', enabled);
    duration = o.integer('duration', duration);
    rule = o.string('rule', rule);
  }

  Map<String, Object?> toJson() => <String, Object?>{'enabled': enabled, 'duration': duration, 'rule': rule};

  /// Validate makes MFAConfig validatable by implementing [validation.Validatable] interface.
  @override
  void validate() => validation.validateAll(<validation.Field>[
    validation.Field('duration', duration, <validation.Rule>[
      validation.When(enabled, const <validation.Rule>[
        validation.required,
        validation.Min(10),
        validation.Max(86400),
      ]),
    ]),
  ]);

  /// DurationTime returns the current Duration as [Duration].
  Duration durationTime() => Duration(seconds: duration);
}

// -------------------------------------------------------------------

class PasswordAuthConfig implements validation.Validatable {
  PasswordAuthConfig({this.enabled = false, List<String>? identityFields})
    : identityFields = identityFields ?? <String>[];

  bool enabled;

  /// IdentityFields is a list of field names that could be used as
  /// identity during password authentication.
  ///
  /// Usually only fields that has single column UNIQUE index are accepted as values.
  List<String> identityFields;

  void load(JsonObject o) {
    enabled = o.boolean('enabled', enabled);
    identityFields = o.strings('identityFields', identityFields);
  }

  Map<String, Object?> toJson() => <String, Object?>{'enabled': enabled, 'identityFields': identityFields};

  /// Validate makes PasswordAuthConfig validatable by implementing [validation.Validatable] interface.
  @override
  FutureOr<void> validate() {
    if (!enabled) return null; // no need to validate
    return validation.validateAll(<validation.Field>[
      // strip duplicated values
      validation.Field('identityFields', toUniqueStringSlice(identityFields), const <validation.Rule>[
        validation.required,
      ]),
    ]);
  }
}

// -------------------------------------------------------------------

class OAuth2KnownFields {
  String id = '';
  String name = '';
  String username = '';
  String avatarURL = '';

  void load(JsonObject o) {
    id = o.string('id', id);
    name = o.string('name', name);
    username = o.string('username', username);
    avatarURL = o.string('avatarURL', avatarURL);
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'name': name,
    'username': username,
    'avatarURL': avatarURL,
  };
}

class OAuth2Config implements validation.Validatable {
  List<OAuth2ProviderConfig> providers = <OAuth2ProviderConfig>[];

  OAuth2KnownFields mappedFields = OAuth2KnownFields();

  bool enabled = false;

  /// The secrets of the old providers with the same name are reused when they are not in the JSON.
  void load(JsonObject o) {
    enabled = o.boolean('enabled', enabled);
    final JsonObject? m = o.object('mappedFields');
    if (m != null) mappedFields.load(m);

    if (!o.map.containsKey('providers')) return;
    final List<OAuth2ProviderConfig> old = providers;
    providers = <OAuth2ProviderConfig>[
      for (final JsonObject p in o.objects('providers') ?? const <JsonObject>[])
        (old.where((OAuth2ProviderConfig c) => c.name == p.map['name']).firstOrNull?.clone() ?? OAuth2ProviderConfig())
          ..load(p),
    ];
  }

  Map<String, Object?> toJson({bool withSecrets = false}) => <String, Object?>{
    'providers': <Object?>[for (final OAuth2ProviderConfig p in providers) p.toJson(withSecrets: withSecrets)],
    'mappedFields': mappedFields.toJson(),
    'enabled': enabled,
  };

  /// GetProviderConfig returns the first OAuth2ProviderConfig that matches the specified name.
  ///
  /// Returns null if no such provider is available in providers.
  OAuth2ProviderConfig? getProviderConfig(String name) =>
      providers.where((OAuth2ProviderConfig p) => p.name == name).firstOrNull;

  /// Validate makes OAuth2Config validatable by implementing [validation.Validatable] interface.
  @override
  FutureOr<void> validate() {
    if (!enabled) return null; // no need to validate
    return validation.validateAll(<validation.Field>[
      // note: don't require providers for now as they could be externally registered/removed
      validation.Field('providers', providers, const <validation.Rule>[validation.By(_checkForDuplicatedProviders)]),
    ]);
  }
}

void _checkForDuplicatedProviders(Object? value) {
  final Set<String> existing = <String>{};
  for (final (int i, OAuth2ProviderConfig c) in (value! as List<OAuth2ProviderConfig>).indexed) {
    if (c.name == '') continue; // the name nonempty state is validated separately
    if (!existing.add(c.name)) {
      throw validation.ValidationErrors(<String, Object?>{
        '$i': validation.ValidationErrors(<String, Object?>{
          'name': validation.ValidationError(
            'validation_duplicated_provider',
            'The provider {{.name}} is already registered.',
            params: <String, Object?>{'name': c.name},
          ),
        }),
      });
    }
  }
}

class OAuth2ProviderConfig implements validation.Validatable {
  /// PKCE overwrites the default provider PKCE config option.
  ///
  /// This usually shouldn't be needed but some OAuth2 vendors, like the LinkedIn OIDC,
  /// may require manual adjustment due to returning error if extra parameters are added to the request
  /// (https://ganigeorgiev.com/pocketbase/discussions/3799#discussioncomment-7640312)
  bool? pkce;

  String name = '';
  String clientId = '';
  String clientSecret = '';
  String authURL = '';
  String tokenURL = '';
  String userInfoURL = '';
  String displayName = '';
  Map<String, Object?> extra = <String, Object?>{};

  OAuth2ProviderConfig clone() => OAuth2ProviderConfig()..load(JsonObject(toJson(withSecrets: true)));

  void load(JsonObject o) {
    pkce = o.nullableBoolean('pkce', pkce);
    name = o.string('name', name);
    clientId = o.string('clientId', clientId);
    clientSecret = o.string('clientSecret', clientSecret);
    authURL = o.string('authURL', authURL);
    tokenURL = o.string('tokenURL', tokenURL);
    userInfoURL = o.string('userInfoURL', userInfoURL);
    displayName = o.string('displayName', displayName);
    if (o.map.containsKey('extra')) extra = <String, Object?>{...?o.object('extra')?.map};
  }

  Map<String, Object?> toJson({bool withSecrets = false}) => <String, Object?>{
    'pkce': pkce,
    'name': name,
    'clientId': clientId,
    if (withSecrets && clientSecret != '') 'clientSecret': clientSecret,
    'authURL': authURL,
    'tokenURL': tokenURL,
    'userInfoURL': userInfoURL,
    'displayName': displayName,
    // a Go map: its keys (also of the nested maps) are sorted, while the struct fields keep their order
    'extra': goJsonValue(extra),
  };

  /// Validate makes OAuth2ProviderConfig validatable by implementing [validation.Validatable] interface.
  @override
  void validate() => validation.validateAll(<validation.Field>[
    validation.Field('name', name, const <validation.Rule>[validation.required, validation.By(_checkProviderName)]),
    validation.Field('clientId', clientId, const <validation.Rule>[validation.required]),
    validation.Field('clientSecret', clientSecret, const <validation.Rule>[validation.required]),
    validation.Field('authURL', authURL, const <validation.Rule>[is_.url]),
    validation.Field('tokenURL', tokenURL, const <validation.Rule>[is_.url]),
    validation.Field('userInfoURL', userInfoURL, const <validation.Rule>[is_.url]),
  ]);

  static void _checkProviderName(Object? value) {
    if (value is! String || value == '') return; // nothing to check
    try {
      auth.newProviderByName(value);
    } on Exception {
      throw validation.ValidationError(
        'validation_missing_provider',
        'Invalid or missing provider with name {{.name}}.',
        params: <String, Object?>{'name': value},
      );
    }
  }

  /// InitProvider returns a new auth.Provider instance loaded with the current OAuth2ProviderConfig options.
  auth.Provider initProvider() {
    final auth.Provider provider = auth.newProviderByName(name);
    if (clientId != '') provider.setClientId(clientId);
    if (clientSecret != '') provider.setClientSecret(clientSecret);
    if (authURL != '') provider.setAuthURL(authURL);
    if (userInfoURL != '') provider.setUserInfoURL(userInfoURL);
    if (tokenURL != '') provider.setTokenURL(tokenURL);
    if (displayName != '') provider.setDisplayName(displayName);
    if (pkce != null) provider.setPKCE(pkce!);
    if (extra.isNotEmpty) provider.setExtra(extra);
    return provider;
  }
}
