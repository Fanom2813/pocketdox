// Ported from: apis/settings.go
import 'package:pocketdox/app/services/record_helpers.dart';
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/event_request.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/forms/apple_client_secret_create.dart';
import 'package:pocketdox/src/forms/test_email_send.dart';
import 'package:pocketdox/src/forms/test_s3_filesystem.dart';
import 'package:pocketdox/src/tools/validation/validation.dart' show ValidationErrors;

/// /api/settings
abstract final class SettingsController {
  static Future<void> index(RequestEvent e) async {
    final SettingsListRequestEvent event = SettingsListRequestEvent(e)..settings = e.app.settings().clone();
    await e.app
        .onSettingsListRequest()
        .trigger(
          event,
          (SettingsListRequestEvent e) => execAfterSuccessTx(e.app, () => e.json(200, e.settings)),
        );
  }

  static Future<void> update(RequestEvent e) async {
    final SettingsUpdateRequestEvent event = SettingsUpdateRequestEvent(e)
      ..oldSettings = e.app.settings().clone()
      ..newSettings = e.app.settings().clone();
    try {
      event.newSettings.load(e.bindBody());
    } on Exception catch (err) {
      throw e.badRequestError(_loadError, err);
    }

    await e.app.onSettingsUpdateRequest().trigger(event, (SettingsUpdateRequestEvent e) async {
      try {
        await e.app.save(e.newSettings);
      } on Exception catch (err) {
        throw e.badRequestError('An error occurred while saving the new settings.', err);
      }
      await execAfterSuccessTx(e.app, () => e.json(200, e.app.settings().clone()));
    });
  }

  static Future<void> testS3(RequestEvent e) async {
    final TestS3Filesystem form = TestS3Filesystem(e.app);
    await _submit(e, form.load, form.submit, 'Failed to test the S3 filesystem.');
    e.noContent(204);
  }

  static Future<void> testEmail(RequestEvent e) async {
    final TestEmailSend form = TestEmailSend(e.app);
    await _submit(e, form.load, form.submit, 'Failed to send the test email.');
    e.noContent(204);
  }

  static Future<void> generateAppleClientSecret(RequestEvent e) async {
    final AppleClientSecretCreate form = AppleClientSecretCreate(e.app);
    final String secret = await _submit(
      e,
      form.load,
      form.submit,
      'Invalid client secret data.',
      rawFailure: 'Failed to generate client secret.',
    );
    e.json(200, <String, String>{'secret': secret});
  }
}

const String _loadError = 'An error occurred while loading the submitted data.';

/// Loads and submits a form. [failure] is the message when the form data is not valid.
Future<T> _submit<T>(
  RequestEvent e,
  void Function(Map<String, Object?> body) load,
  Future<T> Function() submit,
  String failure, {
  String? rawFailure,
}) async {
  try {
    load(e.bindBody());
  } on Exception catch (err) {
    throw e.badRequestError(_loadError, err);
  }
  try {
    return await submit();
  } on ValidationErrors catch (err) {
    throw e.badRequestError(failure, err); // form error
  } on Exception catch (err) {
    throw e.badRequestError('${rawFailure ?? failure} Raw error: \n$err');
  }
}
