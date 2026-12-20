// Ported from: mails/record.go
// Ported from: mails/base.go
//
// Various helper methods for sending common emails like forgotten password, verification, etc.
// The layout has one fixed place for the content, so it needs no template engine (Go's base.go).
import '../core/base.dart';
import '../core/collection_model_auth_templates.dart';
import '../core/events.dart';
import '../core/field.dart';
import '../core/field_autodate.dart';
import '../core/field_bool.dart';
import '../core/field_date.dart';
import '../core/field_number.dart';
import '../core/record_model.dart';
import '../core/record_tokens.dart';
import '../core/settings_model.dart';
import '../tools/hook/tagged.dart';
import '../tools/mailer/mailer.dart' as mailer;
import '../tools/template/escape.dart' show goHtmlEscape;
import 'templates/layout.dart';

/// SendRecordAuthAlert sends a new device login alert to the specified auth record.
Future<void> sendRecordAuthAlert(App app, Record authRecord, String info) {
  final String escaped = goHtmlEscape(info);
  return _send(
    app,
    authRecord,
    app.onMailerRecordAuthAlertSend(),
    authRecord.collection().authAlert.emailTemplate,
    <String, Object?>{emailPlaceholderAlertInfo: escaped},
    meta: <String, Object?>{'info': escaped},
  );
}

/// SendRecordOTP sends OTP email to the specified auth record.
///
/// This method will also update the "sentTo" field of the related OTP record to the mail sent To address
/// (if the OTP exists and not already assigned).
Future<void> sendRecordOTP(App app, Record authRecord, String otpId, String pass) => _send(
  app,
  authRecord,
  app.onMailerRecordOTPSend(),
  authRecord.collection().otp.emailTemplate,
  <String, Object?>{emailPlaceholderOTPId: otpId, emailPlaceholderOTP: pass},
  meta: <String, Object?>{'otpId': otpId, 'password': pass},
  afterSend: (MailerRecordEvent e) async {
    final String toAddress = e.message.to.firstOrNull?.address ?? '';
    if (toAddress == '') return;

    final OTP otp;
    try {
      otp = e.app.findOTPById(otpId);
    } on Exception catch (err) {
      e.app.logger().warn(
        'Unable to find OTP to update its sentTo field (either it was already deleted or the id is nonexisting)',
        <Object?>['error', err, 'otpId', otpId],
      );
      return;
    }

    if (otp.sentTo() != '') return; // was already sent to another target

    otp.setSentTo(toAddress);
    try {
      await e.app.save(otp);
    } on Exception catch (err) {
      e.app.logger().error('Failed to update OTP sentTo field', <Object?>[
        'error', err, //
        'otpId', otpId,
        'to', toAddress,
      ]);
    }
  },
);

/// SendRecordPasswordReset sends a password reset request email to the specified auth record.
Future<void> sendRecordPasswordReset(App app, Record authRecord) async {
  final String token = authRecord.newPasswordResetToken();
  await _send(
    app,
    authRecord,
    app.onMailerRecordPasswordResetSend(),
    authRecord.collection().resetPasswordTemplate,
    <String, Object?>{emailPlaceholderToken: token},
    meta: <String, Object?>{'token': token},
  );
}

/// SendRecordVerification sends a verification request email to the specified auth record.
Future<void> sendRecordVerification(App app, Record authRecord) async {
  final String token = authRecord.newVerificationToken();
  await _send(
    app,
    authRecord,
    app.onMailerRecordVerificationSend(),
    authRecord.collection().verificationTemplate,
    <String, Object?>{emailPlaceholderToken: token},
    meta: <String, Object?>{'token': token},
  );
}

/// SendRecordChangeEmail sends a change email confirmation email to the specified auth record.
Future<void> sendRecordChangeEmail(App app, Record authRecord, String newEmail) async {
  final String token = authRecord.newEmailChangeToken(newEmail);
  await _send(
    app,
    authRecord,
    app.onMailerRecordEmailChangeSend(),
    authRecord.collection().confirmEmailChangeTemplate,
    <String, Object?>{emailPlaceholderToken: token},
    meta: <String, Object?>{'token': token, 'newEmail': newEmail},
    to: newEmail,
  );
}

/// What all record mails share: the message from the [template], and the [hook] around the sending.
Future<void> _send(
  App app,
  Record authRecord,
  TaggedHook<MailerRecordEvent> hook,
  EmailTemplate template,
  Map<String, Object?> placeholders, {
  required Map<String, Object?> meta,
  String? to,
  Future<void> Function(MailerRecordEvent e)? afterSend,
}) async {
  final mailer.Mailer mailClient = app.newMailClient();
  final (String subject, String body) = _resolveEmailTemplate(app, authRecord, template, placeholders);
  final MetaConfig settings = app.settings().meta;

  final MailerRecordEvent event = MailerRecordEvent()
    ..app = app
    ..mailer_ = mailClient
    ..message = mailer.Message(
      from: mailer.Address(settings.senderAddress, settings.senderName),
      to: <mailer.Address>[mailer.Address(to ?? authRecord.email())],
      subject: subject,
      html: body,
    )
    ..record = authRecord
    ..meta = meta;

  await hook.trigger(event, (MailerRecordEvent e) async {
    await e.mailer_.send(e.message);
    await afterSend?.call(e);
  });
}

const Set<String> _nonescapeTypes = <String>{fieldTypeAutodate, fieldTypeDate, fieldTypeBool, fieldTypeNumber};

(String subject, String body) _resolveEmailTemplate(
  App app,
  Record authRecord,
  EmailTemplate emailTemplate,
  Map<String, Object?> placeholders,
) {
  final MetaConfig settings = app.settings().meta;
  final (String subject, String rawBody) = emailTemplate.resolve(<String, Object?>{
    // default system placeholders
    emailPlaceholderAppName: settings.appName,
    emailPlaceholderAppURL: settings.appURL,
    // default auth record placeholders
    for (final Field field in authRecord.collection().fields)
      if (!field.hidden)
        // note: the escaping is not strictly necessary but for just in case
        // the user decide to store and render the email as plain html
        '{RECORD:${field.name}}': _nonescapeTypes.contains(field.type())
            ? authRecord.getString(field.name)
            : goHtmlEscape(authRecord.getString(field.name)),
    ...placeholders,
  });
  return (subject, layout(rawBody));
}
