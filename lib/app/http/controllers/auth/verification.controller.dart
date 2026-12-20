// Ported from: apis/record_auth_verification_request.go
// Ported from: apis/record_auth_verification_confirm.go
import 'package:pocketdox/app/http/controllers/auth/otp.controller.dart' show readEmailForm;
import 'package:pocketdox/app/http/controllers/auth/password_reset.controller.dart' show checkRecordToken;
import 'package:pocketdox/app/services/record_auth.service.dart';
import 'package:pocketdox/app/services/record_helpers.service.dart';
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/errors.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/core/record_model_superusers.dart';
import 'package:pocketdox/src/core/record_tokens.dart';
import 'package:pocketdox/src/forms/form_data.dart';
import 'package:pocketdox/src/mails/record.dart';
import 'package:pocketdox/src/tools/cast.dart';
import 'package:pocketdox/src/tools/validation/validation.dart' as validation;

/// POST /api/collections/{collection}/request-verification and confirm-verification
abstract final class VerificationController {
  static Future<void> request(RequestEvent e) async {
    final Collection collection = findAuthCollection(e);
    if (collection.name == collectionNameSuperusers) {
      throw e.badRequestError('All superusers are verified by default.');
    }

    final String email = await readEmailForm(e);

    final Record record;
    try {
      record = e.app.findAuthRecordByEmail(collection, email);
    } on Exception catch (err) {
      // eagerly write 204 response as a very basic measure against emails enumeration
      e.noContent(204);
      throw AppError('failed to fetch ${collection.name} record with email $email: $err', err);
    }

    final String resendKey = getVerificationResendKey(record);
    if (!record.verified() && getTemporary(e.app, resendKey) != null) {
      // eagerly write 204 response as a very basic measure against emails enumeration
      e.noContent(204);
      throw const AppError("try again later - you've already requested a verification email");
    }

    final RecordRequestVerificationRequestEvent event = RecordRequestVerificationRequestEvent(e)
      ..collection = collection
      ..record = record;

    await e.app.onRecordRequestVerificationRequest().trigger(event, (RecordRequestVerificationRequestEvent e) async {
      final Record record = e.record!;
      if (record.verified()) return e.noContent(204);

      // run in background because we don't need to show the result to the client
      final App app = e.app;
      fireAndForget(app, 'Failed to send verification email', () async {
        try {
          await sendRecordVerification(app, record);
        } finally {
          setTemporary(app, resendKey, true, const Duration(minutes: 2));
        }
      });

      await execAfterSuccessTx(e.app, () => e.noContent(204));
    });
  }

  static Future<void> confirm(RequestEvent e) async {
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
      await validation.validateAll(<validation.Field>[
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
}

String getVerificationResendKey(Record record) => '@limitVerificationEmail_${record.collection().id}${record.id}';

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
