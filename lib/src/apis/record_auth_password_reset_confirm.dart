// Ported from: apis/record_auth_password_reset_confirm.go
import '../core/base.dart';
import '../core/events.dart';
import '../core/field.dart';
import '../core/field_password.dart';
import '../core/record_model.dart';
import '../core/record_tokens.dart';
import '../core/validators/equal.dart';
import '../forms/form_data.dart';
import '../tools/cast.dart';
import '../tools/validation/validation.dart' as validation;
import 'record_auth.dart';
import 'record_auth_password_reset_request.dart';
import 'record_helpers.dart';

Future<void> recordConfirmPasswordReset(RequestEvent e) async {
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
    validation.validateAll(<validation.Field>[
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
