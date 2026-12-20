// Ported from: forms/apple_client_secret_create.go
import 'package:dox_core/dox_core.dart' show Dox;

import '../core/base.dart';
import '../tools/security/security.dart';
import '../tools/validation/validation.dart' as validation;
import 'form_data.dart';

final RegExp _privateKeyRegex = RegExp(r'-----BEGIN PRIVATE KEY----[\s\S]+-----END PRIVATE KEY-----');

/// AppleClientSecretCreate is a form to generate a new Apple Client Secret.
///
/// Reference: https://developer.apple.com/documentation/sign_in_with_apple/generate_and_validate_tokens
class AppleClientSecretCreate {
  AppleClientSecretCreate(this.app);

  final App app;

  /// ClientId is the identifier of your app (aka. Service ID).
  String clientId = '';

  /// TeamId is a 10-character string associated with your developer account
  /// (usually could be found next to your name in the Apple Developer site).
  String teamId = '';

  /// KeyId is a 10-character key identifier generated for the "Sign in with Apple"
  /// private key associated with your developer account.
  String keyId = '';

  /// PrivateKey is the private key associated to your app.
  /// Usually wrapped within -----BEGIN PRIVATE KEY----- X -----END PRIVATE KEY-----.
  String privateKey = '';

  /// Duration specifies how long the generated JWT should be considered valid.
  /// The specified value must be in seconds and max 15777000 (~6months).
  int duration = 0;

  void load(Map<String, Object?> body) {
    final FormData data = FormData(body);
    clientId = data.string('clientId');
    teamId = data.string('teamId');
    keyId = data.string('keyId');
    privateKey = data.string('privateKey');
    duration = data.integer('duration');
  }

  /// Validate makes the form validatable by implementing [validation.Validatable] interface.
  void validate() => validation.validateAll(<validation.Field>[
    validation.Field('clientId', clientId, const <validation.Rule>[validation.required]),
    validation.Field('teamId', teamId, const <validation.Rule>[validation.required, validation.Length(10, 10)]),
    validation.Field('keyId', keyId, const <validation.Rule>[validation.required, validation.Length(10, 10)]),
    validation.Field('privateKey', privateKey, <validation.Rule>[
      validation.required,
      validation.Match(_privateKeyRegex),
    ]),
    validation.Field('duration', duration, const <validation.Rule>[
      validation.required,
      validation.Min(1),
      validation.Max(15777000),
    ]),
  ]);

  /// Submit validates the form and returns a new Apple Client Secret JWT.
  Future<String> submit() async {
    validate();

    final BigInt signKey = parseECPrivateKeyFromPEM(privateKey.trim());
    final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;

    return _sign(
      <String, Object?>{'kid': keyId},
      <String, Object?>{
        'iss': teamId,
        'sub': clientId,
        'aud': <String>['https://appleid.apple.com'],
        'exp': now + duration,
        'iat': now,
      },
      signKey,
    );
  }

  // (static, so that the worker gets only what it needs)
  static Future<String> _sign(Map<String, Object?> header, Map<String, Object?> claims, BigInt key) =>
      Dox().compute(() => signES256(header, claims, key));
}
