// Ported from: core/field_password.go
//
// Difference: Go runs bcrypt inside the setter. That would block the isolate
// for about 100 ms, so here the setter only remembers the plain value and the
// hash is made on another isolate (Dox Hash.makeAsync) before the save.
import 'dart:async';

import 'package:dox_core/dox_core.dart' show Hash;

import '../tools/cast.dart';
import '../tools/validation/validation.dart' as validation;
import 'base.dart';
import 'collection_model.dart';
import 'errors.dart';
import 'field.dart';
import 'field_text.dart';
import 'json_load.dart';
import 'record_model.dart';
import 'validators/validators.dart' as validators;

const String fieldTypePassword = 'password';

const int _bcryptDefaultCost = 10;

/// PasswordField defines "password" type field for storing bcrypt hashed strings
/// (usually used only internally for the "password" auth collection system field).
///
/// If you want to set a direct bcrypt hash as record field value you can use the setRaw method, for example:
///
///	// generates a bcrypt hash of "123456" and set it as field value
///	// (record.getString("password") returns the plain password until persisted, otherwise - empty string)
///	record.set("password", "123456")
///
///	// set directly a bcrypt hash of "123456" as field value
///	// (record.getString("password") returns empty string)
///	record.setRaw("password", r"$2a$10$.5Elh8fgxypNUWhpUUr/xOa2sZm0VIaE0qWuGGl9otUfobb46T1Pq")
///
/// The following additional getter keys are available:
///
/// - "fieldName:hash" - returns the bcrypt hash string of the record field value (if any).
///   For example: record.getString("password:hash")
class PasswordField extends Field implements GetterFinder, SetterFinder, RecordInterceptor {
  /// Pattern specifies an optional regex pattern to match against the field value.
  ///
  /// Leave it empty to skip the pattern check.
  String pattern = '';

  /// Min specifies an optional required field string length.
  int min = 0;

  /// Max specifies an optional required field string length.
  ///
  /// If zero, fallback to max 71 bytes.
  int max = 0;

  /// Cost specifies the cost/weight/iteration/etc. bcrypt factor.
  ///
  /// If zero, fallback to bcrypt.DefaultCost.
  ///
  /// If explicitly set, must be between bcrypt.MinCost and bcrypt.MaxCost.
  int cost = 0;

  @override
  String type() => fieldTypePassword;

  @override
  void loadOptions(JsonObject o) {
    super.loadOptions(o);
    pattern = o.string('pattern', pattern);
    min = o.integer('min', min);
    max = o.integer('max', max);
    cost = o.integer('cost', cost);
  }

  @override
  Map<String, Object?> options() => <String, Object?>{
    ...super.options(),
    'pattern': pattern,
    'min': min,
    'max': max,
    'cost': cost,
  };

  @override
  Object? driverValue(Record record) {
    final PasswordFieldValue fp = passwordValue(record);
    if (fp.lastError != null) throw fp.lastError!;
    // Go hashes in the setter, so the driver value is always the hash (the plain value is never exported).
    // Dart hashes on another isolate (ensureHash) before a save; only a direct dbExport of a record
    // that has not been through the save hooks gets here and has to make the hash on the spot.
    fp.ensureHashSync();
    return fp.hash;
  }

  @override
  Object? prepareValue(Record record, Object? raw) => PasswordFieldValue(hash: toStringValue(raw));

  @override
  void validateValue(App app, Record record) {
    final Object? fp = record.getRaw(name);
    if (fp is! PasswordFieldValue) throw validators.errUnsupportedValueType;
    if (fp.lastError != null) throw fp.lastError!;

    if (required && !fp.isPending) validation.required.validate(fp.hash);
    if (fp.plain == '') return; // nothing to check

    // note: casted to []rune to count multi-byte chars as one for the
    // sake of more intuitive UX and clearer user error message
    //
    // note2: technically multi-byte strings could produce bigger length than the bcrypt limit
    // but it should be fine as it will be just truncated (even if it cuts a byte sequence in the middle)
    final int length = fp.plain.runes.length;
    if (length < min) {
      throw validation.ValidationError('validation_min_text_constraint', 'Must be at least $min character(s)');
    }
    final int maxLength = max <= 0 ? 71 : max;
    if (length > maxLength) {
      throw validation.ValidationError('validation_max_text_constraint', 'Must be less than $maxLength character(s)');
    }
    if (pattern != '' && !matchesRegex(pattern, fp.plain)) {
      throw const validation.ValidationError('validation_invalid_format', 'Invalid value format');
    }
  }

  @override
  FutureOr<void> validateSettings(App app, Collection collection) => validation.validateAll(<validation.Field>[
    ...commonSettingsRules(),
    validation.Field('min', min, const <validation.Rule>[validation.Min(1), validation.Max(71)]),
    validation.Field('max', max, <validation.Rule>[validation.Min(min), const validation.Max(71)]),
    validation.Field('cost', cost, const <validation.Rule>[validation.Min(4), validation.Max(31)]),
    validation.Field('pattern', pattern, const <validation.Rule>[validation.By(validators.isRegex)]),
  ]);

  PasswordFieldValue passwordValue(Record record) {
    final Object? raw = record.getRaw(name);
    if (raw is PasswordFieldValue) return raw;
    // we assume that any raw string starting with $2 is bcrypt hash
    return PasswordFieldValue(hash: raw is String && raw.startsWith(r'$2') ? raw : '');
  }

  @override
  FutureOr<void> intercept(App app, Record record, String actionName, FutureOr<void> Function() actionFunc) {
    switch (actionName) {
      case interceptorActionCreate ||
          interceptorActionUpdate ||
          interceptorActionCreateExecute ||
          interceptorActionUpdateExecute:
        // on create/update the write lock is not taken yet, so others can write during the hashing.
        // The execute step is for a password that a hook has set in between.
        final FutureOr<void> r = passwordValue(record).ensureHash();
        if (r is Future<void>) return r.then((_) => actionFunc());
      case interceptorActionAfterCreate || interceptorActionAfterUpdate:
        // unset the plain field value after successful create/update
        passwordValue(record).plain = '';
    }
    return actionFunc();
  }

  @override
  GetterFunc? findGetter(String key) {
    if (key == name) return (Record record) => passwordValue(record).plain;
    if (key == '$name:hash') {
      // (Go has the hash right after the password is set. Only a hook that reads it before the save waits for it here.)
      return (Record record) => (passwordValue(record)..ensureHashSync()).hash;
    }
    return null;
  }

  @override
  SetterFunc? findSetter(String key) => key == name ? setValue : null;

  @override
  void setValue(Record record, Object? raw) =>
      record.setRaw(name, PasswordFieldValue.plain(toStringValue(raw), cost <= 0 ? _bcryptDefaultCost : cost));
}

// -------------------------------------------------------------------

class PasswordFieldValue {
  PasswordFieldValue({this.hash = ''});

  PasswordFieldValue.plain(this.plain, this._cost) : hash = '' {
    if (plain == '') return;
    if (byteLength(plain) > Hash.maxBytes) {
      lastError = const AppError('bcrypt: password length exceeds 72 bytes');
    } else {
      _pending = plain;
    }
  }

  Exception? lastError;
  String hash;
  String plain = '';

  String? _pending;
  int _cost = _bcryptDefaultCost;
  Future<void>? _hashing;

  /// Whether the hash still has to be made.
  bool get isPending => _pending != null;

  /// For a record that is only compared with a rule and never saved.
  static PasswordFieldValue placeholder() => PasswordFieldValue(hash: '__pending__');

  /// Forgets the plain value without losing the password, so its validators have nothing to check.
  void skipValidators() => plain = '';

  /// Makes the hash on another isolate, when there is a new plain value.
  FutureOr<void> ensureHash() {
    final String? text = _pending;
    if (text == null) return null;
    return _hashing ??= () async {
      try {
        final String made = await Hash.makeAsync(text, rounds: _cost);
        // (a hook can have asked for the hash in the meantime, and that one must stay)
        if (_pending != null) hash = made;
        _pending = null;
      } finally {
        _hashing = null;
      }
    }();
  }

  /// Makes the pending hash on this isolate (it blocks for the time of one bcrypt hash).
  void ensureHashSync() {
    final String? text = _pending;
    if (text == null) return;
    hash = Hash.make(text, rounds: _cost);
    _pending = null;
  }

  /// Checks [pass] against the hash, on another isolate.
  Future<bool> validate(String pass) async {
    if (lastError != null) return false;
    await ensureHash();
    return hash != '' && await Hash.verifyAsync(pass, hash);
  }
}
