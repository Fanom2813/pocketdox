// Ported from: apis/record_auth_verification_confirm.go
import '../core/base.dart';
import '../core/events.dart';
import '../core/record_model.dart';
import '../core/record_model_superusers.dart';
import '../core/record_tokens.dart';
import '../forms/form_data.dart';
import '../tools/cast.dart';
import '../tools/validation/validation.dart' as validation;
import 'record_auth.dart';
import 'record_auth_password_reset_confirm.dart' show checkRecordToken;
import 'record_auth_verification_request.dart';
import 'record_helpers.dart';

Future<void> recordConfirmVerification(RequestEvent e) async {
  final Collection collection = findAuthCollection(e);
  if (collection.name == collectionNameSuperusers) {
    throw e.badRequestError('All superusers are verified by default.');
  }

  final String token;
  try {
    token = FormData.of(e).string('token');
  } on Exception catch (err) {
    throw firstApiError(err, e.badRequestError('An error occurred while loading the submitted data.', err));
  }
  try {
    validation.validateAll(<validation.Field>[
      validation.Field('token', token, <validation.Rule>[
        validation.required,
        validation.By((Object? _) => _checkToken(e.app, collection, token)),
      ]),
    ]);
  } on Exception catch (err) {
    throw firstApiError(err, e.badRequestError('An error occurred while validating the submitted data.', err));
  }

  final Record record;
  try {
    record = e.app.findAuthRecordByToken(token, <String>[tokenTypeVerification]);
  } on Exception catch (err) {
    throw e.badRequestError('Invalid or expired verification token.', err);
  }

  final bool wasVerified = record.verified();

  final RecordConfirmVerificationRequestEvent event = RecordConfirmVerificationRequestEvent(e)
    ..collection = collection
    ..record = record;

  await e.app.onRecordConfirmVerificationRequest().trigger(event, (RecordConfirmVerificationRequestEvent e) async {
    final Record record = e.record!;
    if (!wasVerified) {
      record.setVerified(true);

      // similar to the OTP auth, we enforce an extra password reset
      // guard as this way is less prone to pre-hijacking attacks
      // in case the password auth is eventually enabled later
      if (!record.collection().passwordAuth.enabled) record.setRandomPassword();

      try {
        await e.app.save(record);
      } on Exception catch (err) {
        throw firstApiError(err, e.badRequestError('An error occurred while saving the verified state.', err));
      }
    }

    e.app.sharedStore().remove(getVerificationResendKey(record));

    await execAfterSuccessTx(e.app, () => e.noContent(204));
  });
}

void _checkToken(App app, Collection collection, String token) {
  if (token == '') return; // nothing to check

  final String email = toStringValue(unverifiedClaims(token)[tokenClaimEmail]);
  if (email == '') {
    throw const validation.ValidationError('validation_invalid_token_claims', 'Missing email token claim.');
  }

  final Record record = checkRecordToken(app, collection, token, tokenTypeVerification);

  if (record.email() != email) {
    throw const validation.ValidationError(
      'validation_token_email_mismatch',
      "The record email doesn't match with the requested token claims.",
    );
  }
}
