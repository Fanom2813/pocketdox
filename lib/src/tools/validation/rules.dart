// Dart only: port of the ozzo-validation rules that PocketBase uses
// (validation, required, length, minmax, each, in, not_in, match, date, when,
// absent, map).
//
// Copyright 2016 Qiang Xue. MIT licence, see LICENSE-POCKETBASE.md.

import 'dart:async';
import 'dart:typed_data';

import '../cast.dart';
import '../errors.dart';
import '../types/go_time.dart';
import '../types/valuer.dart';
import 'errors.dart';

const ValidationError errRequired = ValidationError(
  'validation_required',
  'cannot be blank',
);
const ValidationError errNilOrNotEmpty = ValidationError(
  'validation_nil_or_not_empty_required',
  'cannot be blank',
);
const ValidationError errNil = ValidationError(
  'validation_nil',
  'must be blank',
);
const ValidationError errEmpty = ValidationError(
  'validation_empty',
  'must be blank',
);
const ValidationError errLengthTooLong = ValidationError(
  'validation_length_too_long',
  'the length must be no more than {{.max}}',
);
const ValidationError errLengthTooShort = ValidationError(
  'validation_length_too_short',
  'the length must be no less than {{.min}}',
);
const ValidationError errLengthInvalid = ValidationError(
  'validation_length_invalid',
  'the length must be exactly {{.min}}',
);
const ValidationError errLengthOutOfRange = ValidationError(
  'validation_length_out_of_range',
  'the length must be between {{.min}} and {{.max}}',
);
const ValidationError errLengthEmptyRequired = ValidationError(
  'validation_length_empty_required',
  'the value must be empty',
);
const ValidationError errMinGreaterEqualThanRequired = ValidationError(
  'validation_min_greater_equal_than_required',
  'must be no less than {{.threshold}}',
);
const ValidationError errMaxLessEqualThanRequired = ValidationError(
  'validation_max_less_equal_than_required',
  'must be no greater than {{.threshold}}',
);
const ValidationError errMinGreaterThanRequired = ValidationError(
  'validation_min_greater_than_required',
  'must be greater than {{.threshold}}',
);
const ValidationError errMaxLessThanRequired = ValidationError(
  'validation_max_less_than_required',
  'must be less than {{.threshold}}',
);
const ValidationError errInInvalid = ValidationError(
  'validation_in_invalid',
  'must be a valid value',
);
const ValidationError errNotInInvalid = ValidationError(
  'validation_not_in_invalid',
  'must not be in list',
);
const ValidationError errMatchInvalid = ValidationError(
  'validation_match_invalid',
  'must be in a valid format',
);
const ValidationError errDateInvalid = ValidationError(
  'validation_date_invalid',
  'must be a valid date',
);
const ValidationError errDateOutOfRange = ValidationError(
  'validation_date_out_of_range',
  'the date is out of range',
);
const ValidationError errKeyMissing = ValidationError(
  'validation_key_missing',
  'required key is missing',
);
const ValidationError errKeyUnexpected = ValidationError(
  'validation_key_unexpected',
  'key not expected',
);

/// A check. It throws when the value is not valid, and returns a future only
/// when it has to wait.
typedef RuleFunc = FutureOr<void> Function(Object? value);

abstract interface class Rule {
  FutureOr<void> validate(Object? value);
}

/// A value that can validate itself. [validate] calls it after the rules.
abstract interface class Validatable {
  FutureOr<void> validate();
}

/// One value to check and the (JSON) name of its errors.
///
/// With an empty name the nested errors are merged in the parent ones
/// (Go's embedded structs).
final class Field {
  const Field(this.name, this.value, [this.rules = const <Rule>[]]);

  final String name;
  final Object? value;
  final List<Rule> rules;
}

/// Runs the [rules] one by one, then the value's own validation.
///
/// It throws on the first error. It stays synchronous while the rules do.
FutureOr<void> validate(Object? value, [List<Rule> rules = const <Rule>[]]) =>
    _validateFrom(value, rules, 0);

FutureOr<void> _validateFrom(Object? value, List<Rule> rules, int start) {
  for (int i = start; i < rules.length; i++) {
    final FutureOr<void> r = rules[i].validate(value);
    if (r is Future<void>) {
      return r.then((void _) => _validateFrom(value, rules, i + 1));
    }
  }
  if (value is Validatable) return value.validate();
  if (value is List<Validatable?>) {
    return _collect(value.length, (int i) => '$i', (int i) {
      return value[i]?.validate();
    });
  }
  if (value is Map<Object?, Validatable?>) {
    final List<Object?> keys = value.keys.toList();
    return _collect(keys.length, (int i) => '${keys[i]}', (int i) {
      return value[keys[i]]?.validate();
    });
  }
}

/// Checks all the [fields] and throws one [ValidationErrors] with the first
/// error of each (Go's `ValidateStruct`).
///
/// It returns a future only when one of the rules does.
FutureOr<void> validateAll(List<Field> fields) => _collect(
  fields.length,
  (int i) => fields[i].name,
  (int i) => _validateFrom(fields[i].value, fields[i].rules, 0),
);

/// Runs [count] checks in order and throws their errors together.
FutureOr<void> _collect(
  int count,
  String Function(int i) nameOf,
  FutureOr<void> Function(int i) check,
) => _collectFrom(0, count, nameOf, check, null);

FutureOr<void> _collectFrom(
  int start,
  int count,
  String Function(int i) nameOf,
  FutureOr<void> Function(int i) check,
  ValidationErrors? errors,
) {
  void add(int i, Exception e) {
    errors ??= ValidationErrors();
    final String name = nameOf(i);
    if (name.isEmpty && e is ValidationErrors) {
      errors!.merge(e);
    } else {
      errors![name] = e;
    }
  }

  for (int i = start; i < count; i++) {
    try {
      final FutureOr<void> r = check(i);
      if (r is Future<void>) {
        return r
            .then<void>(
              (void _) {},
              onError: (Object e) => add(i, e as Exception),
              // programming errors are not validation errors
            )
            .then(
              (void _) => _collectFrom(i + 1, count, nameOf, check, errors),
            );
      }
    } on Exception catch (e) {
      add(i, e);
    }
  }
  final ValidationErrors? found = errors;
  if (found != null && found.isNotEmpty) throw found;
}

// Rules
// -------------------------------------------------------------------

/// Wraps a function as a rule.
final class By implements Rule {
  const By(this.check);

  final RuleFunc check;

  @override
  FutureOr<void> validate(Object? value) => check(value);
}

/// Runs the rules only when the condition is true.
final class When implements Rule {
  const When(
    this.condition,
    this.rules, {
    this.elseRules = const <Rule>[],
  });

  final bool condition;
  final List<Rule> rules;
  final List<Rule> elseRules;

  @override
  FutureOr<void> validate(Object? value) =>
      _validateFrom(value, condition ? rules : elseRules, 0);
}

/// Checks that the value is not null and not empty.
const RequiredRule required = RequiredRule();

/// Checks that the value is null or not empty.
const RequiredRule nilOrNotEmpty = RequiredRule(skipNil: true);

final class RequiredRule implements Rule {
  const RequiredRule({
    this.condition = true,
    this.skipNil = false,
    this._error,
  });

  final bool condition;
  final bool skipNil;
  final ValidationError? _error;

  @override
  void validate(Object? value) {
    if (!condition) return;
    final Object? v = indirect(value);
    if (v == null ? !skipNil : isEmpty(v)) {
      throw _error ?? (skipNil ? errNilOrNotEmpty : errRequired);
    }
  }

  RequiredRule when(bool condition) =>
      RequiredRule(condition: condition, skipNil: skipNil, error: _error);

  RequiredRule error(String message) => errorObject(
    (_error ?? (skipNil ? errNilOrNotEmpty : errRequired)).setMessage(message),
  );

  RequiredRule errorObject(ValidationError error) =>
      RequiredRule(condition: condition, skipNil: skipNil, error: error);
}

/// Checks that the value is null.
const AbsentRule nil = AbsentRule();

/// Checks that the value is null or empty.
const AbsentRule empty = AbsentRule(skipNil: true);

final class AbsentRule implements Rule {
  const AbsentRule({
    this.condition = true,
    this.skipNil = false,
    this._error,
  });

  final bool condition;
  final bool skipNil;
  final ValidationError? _error;

  @override
  void validate(Object? value) {
    if (!condition) return;
    final Object? v = indirect(value);
    if (v == null || skipNil && isEmpty(v)) return;
    throw _error ?? (skipNil ? errEmpty : errNil);
  }

  AbsentRule when(bool condition) =>
      AbsentRule(condition: condition, skipNil: skipNil, error: _error);

  AbsentRule error(String message) => errorObject(
    (_error ?? (skipNil ? errEmpty : errNil)).setMessage(message),
  );

  AbsentRule errorObject(ValidationError error) =>
      AbsentRule(condition: condition, skipNil: skipNil, error: error);
}

/// Checks the length of a string (in bytes, as in Go), list or map.
/// A zero [max] means no upper limit. Empty values are skipped.
final class Length implements Rule {
  const Length(this.min, this.max, {this._error}) : _rune = false;

  const Length._(this.min, this.max, this._rune, this._error);

  final int min;
  final int max;
  final bool _rune;
  final ValidationError? _error;

  @override
  void validate(Object? value) {
    final Object? v = indirect(value);
    if (v == null || isEmpty(v)) return;
    final int n = switch (v) {
      final String s => _rune ? s.runes.length : byteLength(s),
      final Iterable<Object?> l => l.length,
      final Map<Object?, Object?> m => m.length,
      _ => throw MessageException('cannot get the length of ${v.runtimeType}'),
    };
    if (min > 0 && n < min ||
        max > 0 && n > max ||
        min == 0 && max == 0 && n > 0) {
      throw _error ?? _buildError();
    }
  }

  ValidationError _buildError() {
    final ValidationError e = min == 0 && max > 0
        ? errLengthTooLong
        : min > 0 && max == 0
        ? errLengthTooShort
        : min > 0 && max > 0
        ? (min == max ? errLengthInvalid : errLengthOutOfRange)
        : errLengthEmptyRequired;
    return e.setParams(<String, Object?>{'min': min, 'max': max});
  }

  Length error(String message) =>
      Length._(min, max, _rune, (_error ?? _buildError()).setMessage(message));

  Length errorObject(ValidationError error) =>
      Length._(min, max, _rune, error);
}

/// Same as [Length], but counts the characters and not the bytes.
Length runeLength(int min, int max) => Length._(min, max, true, null);

/// Checks that a number or date is not below the threshold.
final class Min extends ThresholdRule {
  const Min(Object threshold)
    : super._(threshold, 1, errMinGreaterEqualThanRequired);
}

/// Checks that a number or date is not above the threshold.
final class Max extends ThresholdRule {
  const Max(Object threshold)
    : super._(threshold, -1, errMaxLessEqualThanRequired);
}

class ThresholdRule implements Rule {
  const ThresholdRule._(
    this.threshold,
    this._sign,
    this._error, [
    this._exclusive = false,
  ]);

  /// A `num` or `DateTime`.
  final Object threshold;
  final int _sign;
  final bool _exclusive;
  final ValidationError _error;

  /// Excludes the threshold itself.
  ThresholdRule exclusive() => ThresholdRule._(
    threshold,
    _sign,
    _sign > 0 ? errMinGreaterThanRequired : errMaxLessThanRequired,
    true,
  );

  ThresholdRule error(String message) =>
      ThresholdRule._(threshold, _sign, _error.setMessage(message), _exclusive);

  ThresholdRule errorObject(ValidationError error) =>
      ThresholdRule._(threshold, _sign, error, _exclusive);

  @override
  void validate(Object? value) {
    final Object t = threshold;
    final Object? v = value is DateTime ? value : indirect(value);
    if (v == null || isEmpty(v)) return;
    final int order;
    if (t is num) {
      if (v is! num) {
        throw MessageException('cannot convert ${v.runtimeType} to a number');
      }
      if (v.isNaN || t.isNaN) {
        throw _error.setParams(<String, Object?>{'threshold': t});
      }
      order = v.compareTo(t) == 0 || v == t ? 0 : (v < t ? -1 : 1);
    } else if (t is DateTime) {
      if (v is! DateTime) {
        throw MessageException('cannot convert ${v.runtimeType} to time.Time');
      }
      order = v.compareTo(t).sign;
    } else {
      throw MessageException('type not supported: ${t.runtimeType}');
    }
    if (order == _sign || order == 0 && !_exclusive) return;
    throw _error.setParams(<String, Object?>{'threshold': t});
  }
}

/// Checks that the value is one of the [values]. Empty values are skipped.
final class In implements Rule {
  const In(this.values, {this._error = errInInvalid});

  final Iterable<Object?> values;
  final ValidationError _error;

  @override
  void validate(Object? value) {
    final Object? v = indirect(value);
    if (v == null || isEmpty(v) || values.contains(v)) return;
    throw _error;
  }

  In error(String message) => In(values, error: _error.setMessage(message));
  In errorObject(ValidationError error) => In(values, error: error);
}

/// Checks that the value is none of the [values]. Empty values are skipped.
final class NotIn implements Rule {
  const NotIn(this.values, {this._error = errNotInInvalid});

  final Iterable<Object?> values;
  final ValidationError _error;

  @override
  void validate(Object? value) {
    final Object? v = indirect(value);
    if (v == null || isEmpty(v) || !values.contains(v)) return;
    throw _error;
  }

  NotIn error(String message) =>
      NotIn(values, error: _error.setMessage(message));
  NotIn errorObject(ValidationError error) => NotIn(values, error: error);
}

/// Checks that a string matches a regular expression. Empty values are skipped.
final class Match implements Rule {
  const Match(this.pattern, {this._error = errMatchInvalid});

  final RegExp pattern;
  final ValidationError _error;

  @override
  void validate(Object? value) {
    final Object? v = indirect(value);
    if (v == null) return;
    final String? s = v is String
        ? v
        : v is Uint8List
        ? toStringValue(v)
        : null;
    if (s != null && (s.isEmpty || pattern.hasMatch(s))) return;
    throw _error;
  }

  Match error(String message) =>
      Match(pattern, error: _error.setMessage(message));
  Match errorObject(ValidationError error) => Match(pattern, error: error);
}

/// Checks that a string is a date in the Go [layout] and in the range.
final class Date implements Rule {
  const Date(
    this.layout, {
    this.min,
    this.max,
    this._error = errDateInvalid,
    this._rangeError = errDateOutOfRange,
  });

  final String layout;
  final DateTime? min;
  final DateTime? max;
  final ValidationError _error;
  final ValidationError _rangeError;

  @override
  void validate(Object? value) {
    final Object? v = indirect(value);
    if (v == null || isEmpty(v)) return;
    if (v is! String) {
      throw const MessageException('must be either a string or byte slice');
    }
    final DateTime? d = parseGoTime(layout, v);
    if (d == null) throw _error;
    if (min != null && min!.isAfter(d) || max != null && d.isAfter(max!)) {
      throw _rangeError;
    }
  }
}

/// Checks every item of a list or map.
final class Each implements Rule {
  const Each(this.rules);

  final List<Rule> rules;

  @override
  FutureOr<void> validate(Object? value) {
    if (value is Map) {
      final List<Object?> keys = value.keys.toList();
      return _collect(
        keys.length,
        (int i) => '${keys[i]}',
        (int i) => _validateFrom(value[keys[i]], rules, 0),
      );
    }
    if (value == null) return null; // a nil slice
    if (value is! Iterable) {
      throw const MessageException(
        'must be an iterable (map, slice or array)',
      );
    }
    final List<Object?> items = value is List ? value : value.toList();
    return _collect(
      items.length,
      (int i) => '$i',
      (int i) => _validateFrom(items[i], rules, 0),
    );
  }
}

/// Checks the entries of a map by key.
final class MapRule implements Rule {
  const MapRule(this.keys, {this.allowExtraKeys = false});

  final List<Key> keys;
  final bool allowExtraKeys;

  @override
  FutureOr<void> validate(Object? value) {
    if (value == null) return null;
    if (value is! Map) {
      throw const MessageException('only a map can be validated');
    }
    final List<Object?> extra = <Object?>[
      if (!allowExtraKeys)
        for (final Object? k in value.keys)
          if (!keys.any((Key r) => r.key == k)) k,
    ];
    return _collect(
      keys.length + extra.length,
      (int i) => '${i < keys.length ? keys[i].key : extra[i - keys.length]}',
      (int i) {
        if (i >= keys.length) throw errKeyUnexpected;
        final Key k = keys[i];
        if (value.containsKey(k.key)) {
          return _validateFrom(value[k.key], k.rules, 0);
        }
        if (!k.optional) throw errKeyMissing;
      },
    );
  }
}

final class Key {
  const Key(this.key, [this.rules = const <Rule>[], this.optional = false]);

  final Object key;
  final List<Rule> rules;
  final bool optional;
}

/// A rule for the not empty strings, see `is.dart`.
final class StringRule implements Rule {
  const StringRule(this.check, this._error);

  final bool Function(String value) check;
  final ValidationError _error;

  @override
  void validate(Object? value) {
    final Object? v = indirect(value);
    if (v == null || isEmpty(v)) return;
    if (v is! String) {
      throw const MessageException('must be either a string or byte slice');
    }
    if (!check(v)) throw _error;
  }

  StringRule error(String message) =>
      StringRule(check, _error.setMessage(message));
  StringRule errorObject(ValidationError error) => StringRule(check, error);
}

// Helpers
// -------------------------------------------------------------------

/// The stored value of a [Valuer], or the value itself.
Object? indirect(Object? value) => value is Valuer ? value.value() : value;

/// Whether the value is the Go zero value of its type: `''`, `0`, `false`,
/// an empty list or map, or null.
bool isEmpty(Object? value) => switch (value) {
  null => true,
  final String v => v.isEmpty,
  final bool v => !v,
  final num v => v == 0,
  final Map<Object?, Object?> v => v.isEmpty,
  final Iterable<Object?> v => v.isEmpty,
  final Valuer v => isEmpty(v.value()),
  _ => false,
};
