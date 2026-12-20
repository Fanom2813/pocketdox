// Ported from: apis/record_auth_otp_request.go
// Ported from: apis/record_auth_with_otp.go
import 'dart:async';

import 'package:pocketdox/app/http/middleware/rate_limit.middleware.dart';
import 'package:pocketdox/app/services/record_auth.service.dart';
import 'package:pocketdox/app/services/record_auth_response.service.dart';
import 'package:pocketdox/app/services/record_helpers.service.dart';
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/errors.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/core/settings_model.dart';
import 'package:pocketdox/src/forms/form_data.dart';
import 'package:pocketdox/src/mails/record.dart';
import 'package:pocketdox/src/tools/dbx/dbx.dart';
import 'package:pocketdox/src/tools/security/security.dart';
import 'package:pocketdox/src/tools/validation/validation.dart' as validation;

/// POST /api/collections/{collection}/request-otp and auth-with-otp
abstract final class OtpController {
  static Future<void> request(RequestEvent e) async {
    final Collection collection = findAuthCollection(e);
    if (!collection.otp.enabled) {
      throw e.forbiddenError('The collection is not configured to allow OTP authentication.');
    }

    final String email = await readEmailForm(e);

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

  static Future<void> login(RequestEvent e) async {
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
      await validation.validateAll(<validation.Field>[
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
}

// -------------------------------------------------------------------

/// The valid "email" of a form that has only this field (OTP, password reset and verification requests).
Future<String> readEmailForm(RequestEvent e) async {
  final String email;
  try {
    email = FormData.of(e).string('email');
  } on Exception catch (err) {
    throw firstApiError(err, e.badRequestError('An error occurred while loading the submitted data.', err));
  }
  try {
    await validation.validateAll(<validation.Field>[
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
