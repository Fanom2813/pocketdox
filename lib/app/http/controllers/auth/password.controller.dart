// Ported from: apis/record_auth_with_password.go
import 'package:pocketdox/app/services/record_auth.service.dart';
import 'package:pocketdox/app/services/record_auth_response.service.dart';
import 'package:pocketdox/app/services/record_helpers.service.dart';
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/errors.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/core/field.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/forms/form_data.dart';
import 'package:pocketdox/src/tools/dbutils/dbutils.dart';
import 'package:pocketdox/src/tools/dbx/dbx.dart';
import 'package:pocketdox/src/tools/validation/validation.dart' as validation;

/// POST /api/collections/{collection}/auth-with-password
abstract final class PasswordController {
  static Future<void> login(RequestEvent e) async {
    final Collection collection = findAuthCollection(e);
    if (!collection.passwordAuth.enabled) {
      throw e.forbiddenError('The collection is not configured to allow password authentication.');
    }

    final _AuthWithPasswordForm form;
    try {
      form = _AuthWithPasswordForm(FormData.of(e));
    } on Exception catch (err) {
      throw firstApiError(err, e.badRequestError('An error occurred while loading the submitted data.', err));
    }
    try {
      form.validate(collection);
    } on Exception catch (err) {
      throw firstApiError(err, e.badRequestError('An error occurred while validating the submitted data.', err));
    }

    e.set(requestEventKeyInfoContext, requestInfoContextPasswordAuth);

    Record? foundRecord;
    Object? foundErr;
    for (final String name in form.identityField != '' ? <String>[form.identityField] : _lookupFields(collection)) {
      if (form.identityField == '' && name == fieldNameEmail && !validation.isEmail(form.identity)) {
        continue; // no need to query the database if we know that the submitted value is not an email
      }
      try {
        foundRecord = findRecordByIdentityField(e.app, collection, name, form.identity);
        foundErr = null;
        break;
      } on Exception catch (err) {
        foundErr = err;
      }
    }

    // ignore not found errors to allow custom record find implementations
    if (foundErr != null && errorAs<NoRowsException>(foundErr) == null) throw e.internalServerError('', foundErr);

    final RecordAuthWithPasswordRequestEvent event = RecordAuthWithPasswordRequestEvent(e)
      ..collection = collection
      ..record = foundRecord
      ..identity = form.identity
      ..password = form.password
      ..identityField = form.identityField;

    await e.app.onRecordAuthWithPasswordRequest().trigger(event, (RecordAuthWithPasswordRequestEvent e) async {
      final Record? record = e.record;
      if (record == null || !await record.validatePassword(e.password)) {
        // dummy password check to minimize enumeration side-channel attacks
        if (record == null) await dummyPasswordCheck(e.app, e.collection!);

        throw e.badRequestError('Failed to authenticate.', const AppError('invalid login credentials'));
      }

      await recordAuthResponse(e, record, mfaMethodPassword, null);
    });
  }
}

/// The identity fields, with the email first to minimize breaking changes with earlier versions.
///
/// @todo consider removing with the stable release or moving it in the collection save
List<String> _lookupFields(Collection collection) {
  final List<String> fields = collection.passwordAuth.identityFields;
  if (fields.length < 2 || fields.first == fieldNameEmail || !fields.contains(fieldNameEmail)) return fields;
  return <String>[fieldNameEmail, ...fields.where((String f) => f != fieldNameEmail)];
}

// -------------------------------------------------------------------

class _AuthWithPasswordForm {
  _AuthWithPasswordForm(FormData data)
    : identity = data.string('identity'),
      password = data.string('password'),
      identityField = data.string('identityField');

  final String identity;
  final String password;

  /// IdentityField specifies the field to use to search for the identity
  /// (leave it empty for "auto" detection).
  final String identityField;

  void validate(Collection collection) => validation.validateAll(<validation.Field>[
    validation.Field('identity', identity, const <validation.Rule>[validation.required, validation.Length(1, 255)]),
    validation.Field('password', password, const <validation.Rule>[validation.required, validation.Length(1, 255)]),
    validation.Field('identityField', identityField, <validation.Rule>[
      const validation.Length(1, 255),
      validation.In(collection.passwordAuth.identityFields),
    ]),
  ]);
}

/// dummy password check to minimize side-channel attacks
/// (performed with the collection configured field cost)
Future<void> dummyPasswordCheck(App app, Collection collection) async {
  final Record record;
  try {
    // find any random existing record
    record = app.recordQuery(collection).limit(1).record(collection);
  } on Exception {
    return;
  }

  // the value and result doesn't matter, we just need a constant-time check
  // (not an empty value as in Go, because validatePassword skips bcrypt for that one)
  await record.validatePassword('-');
}

Record findRecordByIdentityField(App app, Collection collection, String field, Object? value) {
  if (!collection.passwordAuth.identityFields.contains(field)) throw AppError('invalid identity field $field');

  final Index? index = findSingleColumnUniqueIndex(collection.indexes, field);
  if (index == null) throw AppError('missing $field unique index constraint');

  return app
      .recordQuery(collection)
      .andWhere(uniqueValueExp(index, field, value))
      .limit(1)
      .record(collection);
}

/// Compares [column] with [value] in the way of its unique [index].
Expression uniqueValueExp(Index index, String column, Object? value) =>
    index.columns.first.collate.toLowerCase() == 'nocase'
    // case-insensitive search
    ? newExp('[[$column]] = {:value} COLLATE NOCASE', <String, Object?>{'value': value})
    : hashExp(<String, Object?>{column: value});
