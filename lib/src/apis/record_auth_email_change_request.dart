// Ported from: apis/record_auth_email_change_request.go
import '../core/base.dart';
import '../core/events.dart';
import '../core/record_model.dart';
import '../core/record_model_superusers.dart';
import '../forms/form_data.dart';
import '../mails/record.dart';
import '../tools/validation/validation.dart' as validation;
import 'record_auth.dart';
import 'record_helpers.dart';

Future<void> recordRequestEmailChange(RequestEvent e) async {
  final Collection collection = findAuthCollection(e);
  if (collection.name == collectionNameSuperusers) {
    throw e.badRequestError('All superusers can change their emails directly.');
  }

  final Record? record = e.auth;
  if (record == null) throw e.unauthorizedError('The request requires valid auth record.');

  final String newEmail;
  try {
    newEmail = FormData.of(e).string('newEmail');
  } on Exception catch (err) {
    throw firstApiError(err, e.badRequestError('An error occurred while loading the submitted data.', err));
  }
  try {
    validation.validateAll(<validation.Field>[
      validation.Field('newEmail', newEmail, <validation.Rule>[
        validation.required,
        const validation.Length(1, 255),
        validation.emailFormat,
        validation.NotIn(<Object?>[record.email()]),
        validation.By((Object? _) => _checkUniqueEmail(e.app, record, newEmail)),
      ]),
    ]);
  } on Exception catch (err) {
    throw firstApiError(err, e.badRequestError('An error occurred while validating the submitted data.', err));
  }

  final RecordRequestEmailChangeRequestEvent event = RecordRequestEmailChangeRequestEvent(e)
    ..collection = collection
    ..record = record
    ..newEmail = newEmail;

  await e.app.onRecordRequestEmailChangeRequest().trigger(event, (RecordRequestEmailChangeRequestEvent e) async {
    try {
      await sendRecordChangeEmail(e.app, e.record!, e.newEmail);
    } on Exception catch (err) {
      throw firstApiError(err, e.badRequestError('Failed to request email change.', err));
    }

    await execAfterSuccessTx(e.app, () => e.noContent(204));
  });
}

void _checkUniqueEmail(App app, Record record, String newEmail) {
  final Record found;
  try {
    found = app.findAuthRecordByEmail(record.collection(), newEmail);
  } on Exception {
    return;
  }
  if (found.id != record.id) {
    throw const validation.ValidationError('validation_invalid_new_email', 'Invalid new email address.');
  }
}
