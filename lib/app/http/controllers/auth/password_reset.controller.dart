// Ported from: apis/record_auth_password_reset_request.go
// Ported from: apis/record_auth_password_reset_confirm.go
import 'package:pocketdox/app/http/controllers/auth/otp.controller.dart' show readEmailForm;
import 'package:pocketdox/app/services/record_auth.service.dart';
import 'package:pocketdox/app/services/record_helpers.service.dart';
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/errors.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/core/field.dart';
import 'package:pocketdox/src/core/field_password.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/core/record_tokens.dart';
import 'package:pocketdox/src/core/validators/equal.dart';
import 'package:pocketdox/src/forms/form_data.dart';
import 'package:pocketdox/src/mails/record.dart';
import 'package:pocketdox/src/tools/cast.dart';
import 'package:pocketdox/src/tools/validation/validation.dart' as validation;

/// POST /api/collections/{collection}/request-password-reset and confirm-password-reset
abstract final class PasswordResetController {
  static Future<void> request(RequestEvent e) async {
    final Collection collection = findAuthCollection(e);
    if (!collection.passwordAuth.enabled) {
      throw e.badRequestError('The collection is not configured to allow password authentication.');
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

    final String resendKey = getPasswordResetResendKey(record);
    if (getTemporary(e.app, resendKey) != null) {
      // eagerly write 204 response as a very basic measure against emails enumeration
      e.noContent(204);
      throw const AppError("try again later - you've already requested a password reset email");
    }

    final RecordRequestPasswordResetRequestEvent event = RecordRequestPasswordResetRequestEvent(e)
      ..collection = collection
      ..record = record;

    await e.app.onRecordRequestPasswordResetRequest().trigger(event, (RecordRequestPasswordResetRequestEvent e) {
      // run in background because we don't need to show the result to the client
      final App app = e.app;
      final Record record = e.record!;
      fireAndForget(app, 'Failed to send password reset email', () async {
        await sendRecordPasswordReset(app, record);
        setTemporary(app, resendKey, true, const Duration(minutes: 2));
      });

      return execAfterSuccessTx(e.app, () => e.noContent(204));
    });
  }

  static Future<void> confirm(RequestEvent e) async {
    final Collection collection = findAuthCollection(e);

    final String token, password, passwordConfirm;
    try {
      final FormData data = FormData.of(e);
      token = data.string('token');
      password = data.string('password');
      passwordConfirm = data.string('passwordConfirm');
    } on Exception catch (err) {
      throw e.badRequestError('An error occurred while loading the submitted data.', err);
    }

    final Field? passField = collection.fields.getByName(fieldNamePassword);
    final int min = passField is PasswordField && passField.min > 0 ? passField.min : 1;
    try {
      await validation.validateAll(<validation.Field>[
        validation.Field('token', token, <validation.Rule>[
          validation.required,
          validation.By((Object? _) => checkRecordToken(e.app, collection, token, tokenTypePasswordReset)),
        ]),
        // the FieldPassword validator will check further the specicic length constraints
        validation.Field('password', password, <validation.Rule>[validation.required, validation.Length(min, 255)]),
        validation.Field('passwordConfirm', passwordConfirm, <validation.Rule>[
          validation.required,
          validation.By(equal(password)),
        ]),
      ]);
    } on Exception catch (err) {
      throw firstApiError(err, e.badRequestError('An error occurred while validating the submitted data.', err));
    }

    final Record authRecord;
    try {
      authRecord = e.app.findAuthRecordByToken(token, <String>[tokenTypePasswordReset]);
    } on Exception catch (err) {
      throw firstApiError(err, e.badRequestError('Invalid or expired password reset token.', err));
    }

    final RecordConfirmPasswordResetRequestEvent event = RecordConfirmPasswordResetRequestEvent(e)
      ..collection = collection
      ..record = authRecord;

    await e.app.onRecordConfirmPasswordResetRequest().trigger(event, (RecordConfirmPasswordResetRequestEvent e) async {
      authRecord.setPassword(password);

      if (!authRecord.verified() && authRecord.email() == toStringValue(unverifiedClaims(token)[tokenClaimEmail])) {
        // mark as verified if the email hasn't changed
        authRecord.setVerified(true);
      }

      try {
        await e.app.save(authRecord);
      } on Exception catch (err) {
        throw firstApiError(err, e.badRequestError('Failed to set new password.', err));
      }

      e.app.sharedStore().remove(getPasswordResetResendKey(authRecord));

      await execAfterSuccessTx(e.app, () => e.noContent(204));
    });
  }
}

String getPasswordResetResendKey(Record record) => '@limitPasswordResetEmail_${record.collection().id}${record.id}';

/// The record of a valid [token] of [type], which must belong to [collection].
Record checkRecordToken(App app, Collection collection, String token, String type) {
  final Record record;
  try {
    record = app.findAuthRecordByToken(token, <String>[type]);
  } on Exception {
    throw const validation.ValidationError('validation_invalid_token', 'Invalid or expired token.');
  }
  if (record.collection().id != collection.id) {
    throw const validation.ValidationError(
      'validation_token_collection_mismatch',
      'The provided token is for different auth collection.',
    );
  }
  return record;
}
