// Ported from: apis/record_auth_password_reset_request.go
import '../core/base.dart';
import '../core/errors.dart';
import '../core/events.dart';
import '../core/record_model.dart';
import '../mails/record.dart';
import 'record_auth.dart';
import 'record_auth_otp_request.dart' show readEmailForm;
import 'record_helpers.dart';

Future<void> recordRequestPasswordReset(RequestEvent e) async {
  final Collection collection = findAuthCollection(e);
  if (!collection.passwordAuth.enabled) {
    throw e.badRequestError('The collection is not configured to allow password authentication.');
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

String getPasswordResetResendKey(Record record) => '@limitPasswordResetEmail_${record.collection().id}${record.id}';
