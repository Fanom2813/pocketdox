// Ported from: core/field_bool.go
import 'dart:async';

import '../tools/cast.dart';
import '../tools/validation/validation.dart' as validation;
import 'base.dart';
import 'collection_model.dart';
import 'field.dart';
import 'record_model.dart';
import 'validators/validators.dart' as validators;

const String fieldTypeBool = 'bool';

/// BoolField defines "bool" type field to store a single true/false value.
///
/// The respective zero record field value is false.
class BoolField extends Field {
  @override
  String type() => fieldTypeBool;

  @override
  String columnType(App app) => 'BOOLEAN DEFAULT FALSE NOT NULL';

  @override
  Object? prepareValue(Record record, Object? raw) => raw is bool ? raw : toBool(raw);

  @override
  void validateValue(App app, Record record) {
    final Object? v = record.getRaw(name);
    if (v is! bool) throw validators.errUnsupportedValueType;
    if (required) validation.required.validate(v);
  }

  @override
  FutureOr<void> validateSettings(App app, Collection collection) => validation.validateAll(commonSettingsRules());
}
