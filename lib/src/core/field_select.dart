// Ported from: core/field_select.go
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import '../tools/list/list.dart';
import '../tools/validation/validation.dart' as validation;
import 'base.dart';
import 'collection_model.dart';
import 'field.dart';
import 'json_load.dart';
import 'record_model.dart';

const String fieldTypeSelect = 'select';

/// What the select and relation fields have in common: one string or a list of unique strings.
abstract class StringsField extends Field implements MultiValuer, SetterFinder {
  /// MaxSelect specifies the max allowed selected values.
  ///
  /// For multiple select the value must be > 1, otherwise fallbacks to single (default).
  int maxSelect = 0;

  @override
  bool isMultiple() => maxSelect > 1;

  @override
  String columnType(App app) => isMultiple() ? "JSON DEFAULT '[]' NOT NULL" : "TEXT DEFAULT '' NOT NULL";

  @override
  Object? prepareValue(Record record, Object? raw) => _normalize(raw);

  Object _normalize(Object? raw) {
    if (!isMultiple()) {
      // the usual case: one plain value
      if (raw == null || raw == '') return '';
      if (raw is String && raw.codeUnitAt(0) != 0x5B) return raw;
      final List<String> val = toUniqueStringSlice(raw);
      return val.isEmpty ? '' : val.last; // the last selected
    }
    if (raw == null || raw == '' || raw == '[]') return const <String>[];
    return toUniqueStringSlice(raw);
  }

  @override
  Object? driverValue(Record record) {
    final Object v = _normalize(record.getRaw(name));
    return v is List<String> ? jsonEncode(v) : v;
  }

  @override
  SetterFunc? findSetter(String key) {
    if (key == name) return setValue;
    if (key == '+$name') return (Record r, Object? raw) => _modify(r, (List<String> old) => <String>[...toUniqueStringSlice(raw), ...old]);
    if (key == '$name+') return (Record r, Object? raw) => _modify(r, (List<String> old) => <String>[...old, ...toUniqueStringSlice(raw)]);
    if (key == '$name-') return (Record r, Object? raw) => _modify(r, (List<String> old) => subtractSlice(old, toUniqueStringSlice(raw)));
    return null;
  }

  void _modify(Record record, List<String> Function(List<String> old) change) =>
      setValue(record, change(toUniqueStringSlice(record.getRaw(name))));
}

/// SelectField defines "select" type field for storing single or
/// multiple string values from a predefined list.
///
/// Requires the Values option to be set.
///
/// If MaxSelect is not set or <= 1, then the field value is expected to be a single Values element.
///
/// If MaxSelect is > 1, then the field value is expected to be a subset of Values slice.
///
/// The respective zero record field value is either empty string (single) or empty string slice (multiple).
///
/// ---
///
/// The following additional setter keys are available:
///
/// - "fieldName+" - append one or more values to the existing record one. For example: record.set("roles+", ["new1", "new2"])
/// - "+fieldName" - prepend one or more values to the existing record one. For example: record.set("+roles", ["new1", "new2"])
/// - "fieldName-" - subtract one or more values from the existing record one. For example: record.set("roles-", "old1")
class SelectField extends StringsField {
  /// Values specifies the list of accepted values.
  List<String> values = <String>[];

  @override
  String type() => fieldTypeSelect;

  @override
  void loadOptions(JsonObject o) {
    super.loadOptions(o);
    values = o.strings('values', values);
    maxSelect = o.integer('maxSelect', maxSelect);
  }

  @override
  Map<String, Object?> options() => <String, Object?>{
    ...super.options(),
    'values': values,
    'maxSelect': maxSelect,
  };

  @override
  void validateValue(App app, Record record) {
    final List<String> normalized = toUniqueStringSlice(record.getRaw(name));
    if (normalized.isEmpty) {
      if (required) throw validation.errRequired;
      return; // nothing to check
    }

    final int max = math.max(maxSelect, 1);
    // check max selected items
    if (normalized.length > max) {
      throw validation.ValidationError(
        'validation_too_many_values',
        'Select no more than {{.maxSelect}}',
        params: <String, Object?>{'maxSelect': max},
      );
    }
    // check against the allowed values
    for (final String val in normalized) {
      if (!values.contains(val)) {
        throw validation.ValidationError(
          'validation_invalid_value',
          'Invalid value {{.value}}',
          params: <String, Object?>{'value': val},
        );
      }
    }
  }

  @override
  FutureOr<void> validateSettings(App app, Collection collection) => validation.validateAll(<validation.Field>[
    ...commonSettingsRules(),
    validation.Field('values', values, const <validation.Rule>[validation.required]),
    validation.Field('maxSelect', maxSelect, <validation.Rule>[
      const validation.Min(0),
      validation.Max(math.max(values.length, 1)),
    ]),
  ]);
}
