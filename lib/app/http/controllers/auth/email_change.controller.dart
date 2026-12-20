// Ported from: apis/record_auth_email_change_request.go
// Ported from: apis/record_auth_email_change_confirm.go
import 'package:pocketdox/app/http/controllers/auth/password_reset.controller.dart' show checkRecordToken;
import 'package:pocketdox/app/services/record_auth.service.dart';
import 'package:pocketdox/app/services/record_helpers.service.dart';
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/core/record_model_superusers.dart';
import 'package:pocketdox/src/core/record_tokens.dart';
import 'package:pocketdox/src/forms/form_data.dart';
import 'package:pocketdox/src/mails/record.dart';
import 'package:pocketdox/src/tools/validation/validation.dart' as validation;

/// POST /api/collections/{collection}/request-email-change and confirm-email-change
abstract final class EmailChangeController {
  static Future<void> request(RequestEvent e) async {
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
      await validation.validateAll(<validation.Field>[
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

  static Future<void> confirm(RequestEvent e) async {
    final Collection collection = findAuthCollection(e);
    if (collection.name == collectionNameSuperusers) {
      throw e.badRequestError('All superusers can change their emails directly.');
    }

    final EmailChangeConfirmForm form = EmailChangeConfirmForm(e.app, collection);
    try {
      form.load(FormData.of(e));
    } on Exception catch (err) {
      throw firstApiError(err, e.badRequestError('An error occurred while loading the submitted data.', err));
    }
    try {
      await form.validate();
    } on Exception catch (err) {
      throw firstApiError(err, e.badRequestError('An error occurred while validating the submitted data.', err));
    }

    final Record authRecord;
    final String newEmail;
    try {
      (authRecord, newEmail) = form.parseToken();
    } on Exception catch (err) {
      throw firstApiError(err, e.badRequestError('Invalid or expired token.', err));
    }

    final RecordConfirmEmailChangeRequestEvent event = RecordConfirmEmailChangeRequestEvent(e)
      ..collection = collection
      ..record = authRecord
      ..newEmail = newEmail;

    await e.app.onRecordConfirmEmailChangeRequest().trigger(event, (RecordConfirmEmailChangeRequestEvent e) async {
      e.record!
        ..setEmail(e.newEmail)
        ..setVerified(true);

      try {
        await e.app.save(e.record!);
      } on Exception catch (err) {
        throw firstApiError(err, e.badRequestError('Failed to confirm email change.', err));
      }

      await execAfterSuccessTx(e.app, () => e.noContent(204));
    });
  }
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

// -------------------------------------------------------------------

class EmailChangeConfirmForm {
  EmailChangeConfirmForm(this._app, this._collection);

  final App _app;
  final Collection _collection;

  String token = '';
  String password = '';

  void load(FormData data) {
    token = data.string('token');
    password = data.string('password');
  }

  Future<void> validate() async => validation.validateAll(<validation.Field>[
    validation.Field('token', token, <validation.Rule>[
      validation.required,
      validation.By((Object? _) => parseToken()),
    ]),
    validation.Field('password', password, <validation.Rule>[
      validation.required,
      const validation.Length(1, 100),
      validation.By((Object? _) => _checkPassword()),
    ]),
  ]);

  Future<void> _checkPassword() async {
    if (password == '') return; // nothing to check

    Record? authRecord;
    try {
      (authRecord, _) = parseToken();
    } on Exception {
      // reported by the token field
    }
    if (authRecord == null || !await authRecord.validatePassword(password)) {
      throw const validation.ValidationError(
        'validation_invalid_password',
        'Missing or invalid auth record password.',
      );
    }
  }

  (Record authRecord, String newEmail) parseToken() {
    // check token payload
    final Object? newEmail = unverifiedClaims(token)[tokenClaimNewEmail];
    if (newEmail is! String || newEmail == '') {
      throw const validation.ValidationError(
        'validation_invalid_token_payload',
        'Invalid token payload - newEmail must be set.',
      );
    }

    // verify that the token is not expired and its signature is valid
    final Record authRecord = checkRecordToken(_app, _collection, token, tokenTypeEmailChange);

    // check if there are other users with the new email
    try {
      _app.findAuthRecordByEmail(_collection, newEmail);
    } on Exception {
      return (authRecord, newEmail);
    }
    throw const validation.ValidationError('validation_invalid_token_email', 'The new email address is invalid.');
  }
}
