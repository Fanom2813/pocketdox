// Ported from: apis/record_auth_otp_request.go
import 'dart:async';

import '../core/base.dart';
import '../core/errors.dart';
import '../core/events.dart';
import '../core/record_model.dart';
import '../forms/form_data.dart';
import '../mails/record.dart';
import '../tools/dbx/dbx.dart';
import '../tools/security/security.dart';
import '../tools/validation/validation.dart' as validation;
import 'record_auth.dart';
import 'record_helpers.dart';

Future<void> recordRequestOTP(RequestEvent e) async {
  final Collection collection = findAuthCollection(e);
  if (!collection.otp.enabled) {
    throw e.forbiddenError('The collection is not configured to allow OTP authentication.');
  }

  final String email = readEmailForm(e);

  Record? record;
  try {
    record = e.app.findAuthRecordByEmail(collection, email);
  } on Exception catch (err) {
    // ignore not found errors to allow custom record find implementations
    if (errorAs<NoRowsException>(err) == null) throw e.internalServerError('', err);
  }

  final RecordCreateOTPRequestEvent event = RecordCreateOTPRequestEvent(e)
    ..password = randomStringWithAlphabet(collection.otp.length, '1234567890')
    ..collection = collection
    ..record = record;

  final App originalApp = e.app;

  await e.app.onRecordRequestOTPRequest().trigger(event, (RecordCreateOTPRequestEvent e) async {
    final Record? record = e.record;
    if (record == null) {
      // write a dummy 200 response as a very rudimentary emails enumeration "protection"
      e.json(200, <String, String>{'otpId': generateDefaultRandomId()});

      throw AppError('missing or invalid ${collection.name} OTP auth record with email $email');
    }

    // limit the new OTP creations for a single user
    OTP? otp;
    if (!e.app.isDev()) {
      final List<OTP> otps;
      try {
        otps = e.app.findAllOTPsByRecord(record);
      } on Exception catch (err) {
        throw firstApiError(err, e.internalServerError('Failed to fetch previous record OTPs.', err));
      }

      final Duration maxAge = collection.otp.durationTime();
      if (otps.where((OTP o) => !o.hasExpired(maxAge)).length > 9) {
        otp = otps.first; // otps are DESC sorted
        e.app.logger().warn('Too many OTP requests - reusing the last issued', <Object?>[
          'email', email, //
          'recordId', record.id,
          'otpId', otp.record.id,
        ]);
      }
    }

    if (otp == null) {
      // create new OTP
      // ---
      final OTP created = otp = newOTP(e.app)
        ..setCollectionRef(record.collection().id)
        ..setRecordRef(record.id)
        ..record.setPassword(e.password);
      await e.app.save(created);

      // send OTP email
      // (in the background as a very basic timing attacks and emails enumeration protection)
      // ---
      final String password = e.password;
      fireAndForget(originalApp, 'Failed to send OTP email', () async {
        try {
          await sendRecordOTP(originalApp, record, created.record.id, password);
        } catch (err) {
          try {
            await originalApp.delete(created);
          } catch (deleteErr) {
            throw joinErrors(<Object?>[err, deleteErr])!;
          }
          rethrow;
        }
      });
    }

    final String otpId = otp.record.id;
    await execAfterSuccessTx(e.app, () => e.json(200, <String, String>{'otpId': otpId}));
  });
}

// -------------------------------------------------------------------

/// The valid "email" of a form that has only this field (OTP, password reset and verification requests).
String readEmailForm(RequestEvent e) {
  final String email;
  try {
    email = FormData.of(e).string('email');
  } on Exception catch (err) {
    throw firstApiError(err, e.badRequestError('An error occurred while loading the submitted data.', err));
  }
  try {
    validation.validateAll(<validation.Field>[
      validation.Field('email', email, const <validation.Rule>[
        validation.required,
        validation.Length(1, 255),
        validation.emailFormat,
      ]),
    ]);
  } on Exception catch (err) {
    throw firstApiError(err, e.badRequestError('An error occurred while validating the submitted data.', err));
  }
  return email;
}
