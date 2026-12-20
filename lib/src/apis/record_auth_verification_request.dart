// Ported from: apis/record_auth_verification_request.go
import '../core/base.dart';
import '../core/errors.dart';
import '../core/events.dart';
import '../core/record_model.dart';
import '../core/record_model_superusers.dart';
import '../mails/record.dart';
import 'record_auth.dart';
import 'record_auth_otp_request.dart' show readEmailForm;
import 'record_helpers.dart';

Future<void> recordRequestVerification(RequestEvent e) async {
  final Collection collection = findAuthCollection(e);
  if (collection.name == collectionNameSuperusers) {
    throw e.badRequestError('All superusers are verified by default.');
  }

  final String email = readEmailForm(e);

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

String getVerificationResendKey(Record record) => '@limitVerificationEmail_${record.collection().id}${record.id}';
