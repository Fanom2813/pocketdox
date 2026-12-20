// Ported from: core/record_tokens.go
import '../tools/security/security.dart';
import 'collection_model.dart';
import 'errors.dart';
import 'record_model.dart';
import 'record_model_auth.dart';

/// Supported record token types
const String tokenTypeAuth = 'auth';
const String tokenTypeFile = 'file';
const String tokenTypeVerification = 'verification';
const String tokenTypePasswordReset = 'passwordReset';
const String tokenTypeEmailChange = 'emailChange';

/// List with commonly used record token claims
const String tokenClaimId = 'id';
const String tokenClaimType = 'type';
const String tokenClaimCollectionId = 'collectionId';
const String tokenClaimEmail = 'email';
const String tokenClaimNewEmail = 'newEmail';
const String tokenClaimRefreshable = 'refreshable';

const AppError errNotAuthRecord = AppError('not an auth collection record');
const AppError errMissingSigningKey = AppError('missing or invalid signing key');

extension RecordTokens on Record {
  /// NewStaticAuthToken generates and returns a new static record authentication token.
  ///
  /// Static auth tokens are similar to the regular auth tokens, but are
  /// non-refreshable and support custom duration.
  ///
  /// Zero or negative duration will fallback to the duration from the auth collection settings.
  String newStaticAuthToken([Duration duration = Duration.zero]) =>
      _token(tokenTypeAuth, collection().authToken, duration, <String, Object?>{tokenClaimRefreshable: false});

  /// NewAuthToken generates and returns a new record authentication token.
  String newAuthToken() =>
      _token(tokenTypeAuth, collection().authToken, Duration.zero, <String, Object?>{tokenClaimRefreshable: true});

  /// NewVerificationToken generates and returns a new record verification token.
  String newVerificationToken() => _token(
    tokenTypeVerification,
    collection().verificationToken,
    Duration.zero,
    <String, Object?>{tokenClaimEmail: email()},
  );

  /// NewPasswordResetToken generates and returns a new auth record password reset request token.
  String newPasswordResetToken() => _token(
    tokenTypePasswordReset,
    collection().passwordResetToken,
    Duration.zero,
    <String, Object?>{tokenClaimEmail: email()},
  );

  /// NewEmailChangeToken generates and returns a new auth record change email request token.
  String newEmailChangeToken(String newEmail) => _token(
    tokenTypeEmailChange,
    collection().emailChangeToken,
    Duration.zero,
    <String, Object?>{tokenClaimEmail: email(), tokenClaimNewEmail: newEmail},
  );

  /// NewFileToken generates and returns a new record private file access token.
  String newFileToken() => _token(tokenTypeFile, collection().fileToken, Duration.zero, const <String, Object?>{});

  String _token(String type, TokenConfig config, Duration duration, Map<String, Object?> claims) {
    if (!collection().isAuth()) throw errNotAuthRecord;
    final String key = tokenKey() + config.secret;
    if (key == '') throw errMissingSigningKey;
    return newJWT(
      <String, Object?>{
        tokenClaimType: type,
        tokenClaimId: id,
        tokenClaimCollectionId: collection().id,
        ...claims,
      },
      key,
      duration > Duration.zero ? duration : config.durationTime(),
    );
  }
}
