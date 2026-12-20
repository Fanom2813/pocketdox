// Ported from: core/field_date.go
import 'dart:async';

import '../tools/types/types.dart';
import '../tools/validation/validation.dart' as validation;
import 'base.dart';
import 'collection_model.dart';
import 'field.dart';
import 'json_load.dart';
import 'record_model.dart';
import 'validators/validators.dart' as validators;

const String fieldTypeDate = 'date';

/// DateField defines "date" type field to store a single [DateTimeValue].
///
/// The respective zero record field value is the zero [DateTimeValue].
class DateField extends Field {
  /// Min specifies the min allowed field value.
  ///
  /// Leave it empty to skip the validator.
  DateTimeValue min = DateTimeValue.zero;

  /// Max specifies the max allowed field value.
  ///
  /// Leave it empty to skip the validator.
  DateTimeValue max = DateTimeValue.zero;

  @override
  String type() => fieldTypeDate;

  @override
  void loadOptions(JsonObject o) {
    super.loadOptions(o);
    min = o.dateTime('min', min);
    max = o.dateTime('max', max);
  }

  @override
  Map<String, Object?> options() => <String, Object?>{
    ...super.options(),
    'min': min.toString(),
    'max': max.toString(),
  };

  // ignore scan errors since the format may change between versions
  // and to allow running db adjusting migrations
  @override
  Object? prepareValue(Record record, Object? raw) => DateTimeValue.parse(raw);

  @override
  void validateValue(App app, Record record) {
    final Object? val = record.getRaw(name);
    if (val is! DateTimeValue) throw validators.errUnsupportedValueType;

    if (val.isZero()) {
      if (required) throw validation.errRequired;
      return; // nothing to check
    }
    if (!min.isZero()) validation.Min(min.time()).validate(val.time());
    if (!max.isZero()) validation.Max(max.time()).validate(val.time());
  }

  @override
  FutureOr<void> validateSettings(App app, Collection collection) => validation.validateAll(<validation.Field>[
    ...commonSettingsRules(),
    // (upstream has a rule for "max" that never fails, so a min after the max is accepted)
  ]);
}
