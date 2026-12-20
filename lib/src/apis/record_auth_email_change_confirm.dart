// Ported from: apis/record_auth_email_change_confirm.go
import '../core/base.dart';
import '../core/events.dart';
import '../core/record_model.dart';
import '../core/record_model_superusers.dart';
import '../core/record_tokens.dart';
import '../forms/form_data.dart';
import '../tools/validation/validation.dart' as validation;
import 'record_auth.dart';
import 'record_auth_password_reset_confirm.dart' show checkRecordToken;
import 'record_helpers.dart';

Future<void> recordConfirmEmailChange(RequestEvent e) async {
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
