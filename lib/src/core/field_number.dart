// Ported from: core/field_number.go
//
// Difference: whole numbers are kept as int. Go has only float64 here and
// prints them without a fraction, which an int does in Dart.
import 'dart:async';

import '../tools/cast.dart';
import '../tools/validation/validation.dart' as validation;
import 'base.dart';
import 'collection_model.dart';
import 'field.dart';
import 'json_load.dart';
import 'record_model.dart';
import 'validators/validators.dart' as validators;

const String fieldTypeNumber = 'number';

const validation.ValidationError _onlyIntValidationError = validation.ValidationError(
  'validation_only_int_constraint',
  'Decimal numbers are not allowed',
);

validation.ValidationError _minNumberValidationError(num min) => validation.ValidationError(
  'validation_min_number_constraint',
  'Must be greater or equal than {{.min}}',
  params: <String, Object?>{'min': min},
);

validation.ValidationError _maxNumberValidationError(num max) => validation.ValidationError(
  'validation_max_number_constraint',
  'Must be less or equal than {{.max}}',
  params: <String, Object?>{'max': max},
);

/// NumberField defines "number" type field for storing numeric (float64) value.
///
/// The respective zero record field value is 0.
///
/// The following additional setter keys are available:
///
/// - "fieldName+" - appends to the existing record value. For example: record.set("total+", 5)
/// - "fieldName-" - subtracts from the existing record value. For example: record.set("total-", 5)
class NumberField extends Field implements SetterFinder {
  /// Min specifies the min allowed field value.
  ///
  /// Leave it null to skip the validator.
  num? min;

  /// Max specifies the max allowed field value.
  ///
  /// Leave it null to skip the validator.
  num? max;

  /// OnlyInt will require the field value to be integer.
  bool onlyInt = false;

  @override
  String type() => fieldTypeNumber;

  @override
  String columnType(App app) => 'NUMERIC DEFAULT 0 NOT NULL';

  @override
  void loadOptions(JsonObject o) {
    super.loadOptions(o);
    min = o.nullableNumber('min', min);
    max = o.nullableNumber('max', max);
    onlyInt = o.boolean('onlyInt', onlyInt);
  }

  @override
  Map<String, Object?> options() => <String, Object?>{
    ...super.options(),
    'min': min,
    'max': max,
    'onlyInt': onlyInt,
  };

  @override
  Object? prepareValue(Record record, Object? raw) =>
      raw is int && raw.abs() <= maxSafeJSONInt ? raw : jsonNumber(toDouble(raw));

  @override
  void validateValue(App app, Record record) {
    final Object? val = record.getRaw(name);
    if (val is! num) throw validators.errUnsupportedValueType;

    if (val.isInfinite || val.isNaN) {
      throw const validation.ValidationError(
        'validation_not_a_number',
        'The submitted number is not properly formatted',
      );
    }
    if (val == 0) {
      if (required) validation.required.validate(val);
      return;
    }
    if (onlyInt && !_isInt(val)) throw _onlyIntValidationError;

    final num? min = this.min, max = this.max;
    if (min != null && val < min) throw _minNumberValidationError(min);
    if (max != null && val > max) throw _maxNumberValidationError(max);
  }

  static bool _isInt(num v) => v is int || v == v.truncateToDouble();

  @override
  FutureOr<void> validateSettings(App app, Collection collection) => validation.validateAll(<validation.Field>[
    ...commonSettingsRules(),
    validation.Field('min', min, <validation.Rule>[validation.By(_checkOnlyInt)]),
    validation.Field('max', max, <validation.Rule>[
      validation.By(_checkOnlyInt),
      validation.By((Object? value) {
        final num? min = this.min;
        if (min != null && value is num && value < min) throw _minNumberValidationError(min);
      }),
    ]),
  ]);

  void _checkOnlyInt(Object? value) {
    if (onlyInt && value is num && !_isInt(value)) throw _onlyIntValidationError;
  }

  @override
  SetterFunc? findSetter(String key) {
    if (key == name) return setValue;
    if (key == '$name+') return (Record r, Object? raw) => _add(r, toDouble(raw));
    if (key == '$name-') return (Record r, Object? raw) => _add(r, -toDouble(raw));
    return null;
  }

  void _add(Record record, double value) =>
      record.setRaw(name, jsonNumber(toDouble(record.getRaw(name)) + value));
}
