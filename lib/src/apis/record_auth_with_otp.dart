// Ported from: apis/record_auth_with_otp.go
import '../core/base.dart';
import '../core/errors.dart';
import '../core/events.dart';
import '../core/record_model.dart';
import '../core/settings_model.dart';
import '../forms/form_data.dart';
import '../tools/validation/validation.dart' as validation;
import 'middlewares_rate_limit.dart';
import 'record_auth.dart';
import 'record_auth_response.dart';
import 'record_helpers.dart';

Future<void> recordAuthWithOTP(RequestEvent e) async {
  final Collection collection = findAuthCollection(e);
  if (!collection.otp.enabled) {
    throw e.forbiddenError('The collection is not configured to allow OTP authentication.');
  }

  final String id, password;
  try {
    final FormData data = FormData.of(e);
    id = data.string('otpId');
    password = data.string('password');
  } on Exception catch (err) {
    throw firstApiError(err, e.badRequestError('An error occurred while loading the submitted data.', err));
  }
  try {
    validation.validateAll(<validation.Field>[
      validation.Field('otpId', id, const <validation.Rule>[validation.required, validation.Length(1, 255)]),
      validation.Field('password', password, const <validation.Rule>[validation.required, validation.Length(1, 71)]),
    ]);
  } on Exception catch (err) {
    throw firstApiError(err, e.badRequestError('An error occurred while validating the submitted data.', err));
  }

  e.set(requestEventKeyInfoContext, requestInfoContextOTP);

  // extra validations
  // (note: returns a generic 400 as a very basic OTPs enumeration protection)
  // ---
  Never invalid(Object err) => throw e.badRequestError('Invalid or expired OTP', err);

  final OTP otp;
  try {
    otp = e.app.findOTPById(id);
  } on Exception catch (err) {
    invalid(err);
  }
  if (otp.collectionRef() != collection.id) invalid(const AppError('the OTP is for a different collection'));
  if (otp.hasExpired(collection.otp.durationTime())) invalid(const AppError('the OTP is expired'));

  final Record record;
  try {
    record = e.app.findRecordById(otp.collectionRef(), otp.recordRef());
  } on Exception catch (err) {
    invalid(AppError('missing auth record: $err', err));
  }

  // since otps are usually simple digit numbers, enforce an extra rate limit rule as basic enumeration protection
  if (!allowRate(e, '@pb_otp_${record.id}', RateLimitRule(maxRequests: 5, duration: 180))) {
    throw e.tooManyRequestsError('Too many attempts, please try again later with a new OTP.');
  }

  if (!await otp.record.validatePassword(password)) invalid(const AppError('incorrect password'));
  // ---

  final RecordAuthWithOTPRequestEvent event = RecordAuthWithOTPRequestEvent(e)
    ..collection = collection
    ..otp = otp
    ..record = record;

  await e.app.onRecordAuthWithOTPRequest().trigger(event, (RecordAuthWithOTPRequestEvent e) async {
    final String otpId = e.otp!.record.id;
    final String otpSentTo = e.otp!.sentTo();
    final Record record = e.record!;

    // eagerly delete the OTP to avoid unnecessary double delete model hook calls
    // triggered by the password change below
    try {
      await e.app.delete(e.otp!);
    } on Exception catch (err) {
      e.app.logger().error('Failed to delete used OTP', <Object?>['error', err, 'otpId', otpId]);
    }

    // update the user email verified state in case the OTP originate from an email address
    // matching the current record one
    //
    // note: don't wait for success auth response (it could fail because of MFA)
    // and because we already validated the OTP above
    if (!record.verified() && otpSentTo != '' && record.email() == otpSentTo) {
      record.setVerified(true);

      // this is technically not required but we enforce password
      // reset on verified upgrades in case the OTP is used on its own
      // since this makes it less error prone to pre-hijacking attacks
      if (!record.collection().mfa.enabled) record.setRandomPassword();

      try {
        await e.app.save(record);
      } on Exception catch (err) {
        e.app.logger().error('Failed to update record verified state after successful OTP validation', <Object?>[
          'error', err, //
          'otpId', otpId,
          'recordId', record.id,
        ]);
      }
    }

    await recordAuthResponse(e, record, mfaMethodOTP, null);
  });
}
