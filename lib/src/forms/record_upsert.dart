// Partial port of: forms/record_upsert.go (missing: DrySubmit, which PocketBase has deprecated and will remove, and nothing in it needs any more)
import 'dart:async';

import '../core/base.dart';
import '../core/field.dart';
import '../core/field_password.dart';
import '../core/record_model.dart';
import '../core/validators/validators.dart' as validators;
import '../tools/cast.dart';
import '../tools/validation/validation.dart' as validation;

enum _AccessLevel { none, manager, superuser }

/// NewRecordUpsert creates a new RecordUpsert form from the provided app and Record instances
/// (for create you could pass an empty Record - Record(collection)).
class RecordUpsert {
  RecordUpsert(this.app, this.record);

  /// The app that saves the record. Replace it to change at a later stage
  /// before submission from a regular -> transactional app instance.
  App app;

  Record record;
  _AccessLevel _accessLevel = _AccessLevel.none;

  // extra password fields
  bool _disablePasswordValidations = false;
  String _password = '';
  String _passwordConfirm = '';
  String _oldPassword = '';

  void setApp(App v) => app = v;
  void setRecord(Record v) => record = v;

  /// ResetAccess resets the form access level.
  void resetAccess() => _accessLevel = _AccessLevel.none;

  /// GrantManagerAccess updates the form access level to "manager" allowing
  /// directly changing some system record fields (often used with auth collection records).
  void grantManagerAccess() => _accessLevel = _AccessLevel.manager;

  /// GrantSuperuserAccess updates the form access level to "superuser" allowing
  /// directly changing all system record fields, including those marked as "Hidden".
  void grantSuperuserAccess() => _accessLevel = _AccessLevel.superuser;

  /// HasManageAccess reports whether the form has "manager" or "superuser" level access.
  bool hasManageAccess() => _accessLevel != _AccessLevel.none;

  /// Load loads the provided data into the form and the related record.
  void load(Map<String, Object?> data) {
    final bool isAuth = record.collection().isAuth();

    // load the special auth form fields
    if (isAuth) {
      if (data.containsKey('password')) _password = toStringValue(data['password']);
      if (data.containsKey('passwordConfirm')) _passwordConfirm = toStringValue(data['passwordConfirm']);
      if (data.containsKey('oldPassword')) _oldPassword = toStringValue(data['oldPassword']);
    }

    data.forEach((String k, Object? v) {
      if (k == fieldNameExpand) return;
      // skip non-schema password fields
      if (isAuth && (k == 'passwordConfirm' || k == 'oldPassword')) return;

      // set only known collection fields
      final Field? field = record.setIfFieldExists(k, v);

      // restore original value if hidden field (with exception of the auth "password")
      //
      // note: this is an extra measure against loading hidden fields
      // but usually is not used by the default route handlers since
      // they filter additionally the data before calling Load
      if (_accessLevel != _AccessLevel.superuser &&
          field != null &&
          field.hidden &&
          (!isAuth || field.name != fieldNamePassword)) {
        record.setRaw(field.name, record.original().getRaw(field.name));
      }
    });
  }

  FutureOr<void> _validateFormFields() {
    if (!record.collection().isAuth()) return null;

    _syncPasswordFields();

    final bool isNew = record.isNew();
    final Record original = record.original();
    final bool checkPassword = !_disablePasswordValidations;

    return validation.validateAll(<validation.Field>[
      validation.Field('email', record.email(), <validation.Rule>[
        // don't allow direct email updates if the form doesn't have manage access permissions
        // (aka. allow only admin or authorized auth models to directly update the field)
        if (!isNew && !hasManageAccess()) validation.By(validators.equal(original.email())),
      ]),
      validation.Field('verified', record.verified(), <validation.Rule>[
        // don't allow changing verified if the form doesn't have manage access permissions
        // (aka. allow only admin or authorized auth models to directly change the field)
        if (!hasManageAccess()) validation.By(validators.equal(original.verified())),
      ]),
      validation.Field('password', _password, <validation.Rule>[
        if (checkPassword && (isNew || _passwordConfirm != '' || _oldPassword != '')) validation.required,
      ]),
      validation.Field('passwordConfirm', _passwordConfirm, <validation.Rule>[
        if (checkPassword && (isNew || _password != '' || _oldPassword != '')) validation.required,
        if (checkPassword) validation.By(validators.equal(_password)),
      ]),
      validation.Field('oldPassword', _oldPassword, <validation.Rule>[
        // require old password only on update when:
        // - hasManageAccess() is not satisfied
        // - changing the existing password
        if (checkPassword && !isNew && !hasManageAccess() && (_password != '' || _passwordConfirm != '')) ...<
          validation.Rule
        >[validation.required, validation.By(_checkOldPassword)],
      ]),
    ]);
  }

  Future<void> _checkOldPassword(Object? value) async {
    if (value is! String) throw validators.errUnsupportedValueType;
    if (!await record.original().validatePassword(value)) {
      throw const validation.ValidationError('validation_invalid_old_password', 'Missing or invalid old password.');
    }
  }

  /// Submit validates the form specific validations and attempts to save the form record.
  Future<void> submit() async {
    final FutureOr<void> check = _validateFormFields();
    if (check is Future<void>) await check;

    // run record validations and persist in db
    await app.save(record);
  }

  /// syncPasswordFields syncs the form's auth password fields with their
  /// corresponding record field values.
  ///
  /// This could be useful in case the password fields were programmatically set
  /// directly by modifying the related record model.
  void _syncPasswordFields() {
    _disablePasswordValidations = false;
    final Object? raw = record.getRaw(fieldNamePassword);
    if (raw is PasswordFieldValue) {
      // programmatically set custom plain password value, or
      // random generated password for new record
      _disablePasswordValidations =
          (raw.plain != '' && raw.plain != _password) || (raw.plain == '' && (raw.hash != '' || raw.isPending) && record.isNew());
    }
  }
}
