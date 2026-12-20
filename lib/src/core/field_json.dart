// Ported from: core/field_json.go
import 'dart:convert';

import '../tools/types/types.dart';
import '../tools/validation/validation.dart' as validation;
import 'base.dart';
import 'field.dart';
import 'field_editor.dart';
import 'record_model.dart';
import 'validators/validators.dart' as validators;

const String fieldTypeJSON = 'json';

const int defaultJSONFieldMaxSize = 1 << 20;

/// JSONField defines "json" type field for storing any serialized JSON value.
///
/// The respective zero record field value is the zero [JsonRaw].
class JSONField extends Field with MaxSizeOption {
  @override
  String type() => fieldTypeJSON;

  @override
  int get defaultMaxSize => defaultJSONFieldMaxSize;

  @override
  String columnType(App app) => 'JSON DEFAULT NULL';

  // string values are attempted to be parsed as JSON with the exception of
  // plain text that is not a valid JSON, which is stored as a JSON string
  @override
  Object? prepareValue(Record record, Object? raw) {
    if (raw is! String) return JsonRaw.parse(raw);
    if (raw == 'null' || raw == 'true' || raw == 'false') return JsonRaw(raw);
    if (raw != '') {
      final int c = raw.codeUnitAt(0);
      // 0-9 - " [ {
      if ((c >= 0x30 && c <= 0x39) || c == 0x2D || c == 0x22 || c == 0x5B || c == 0x7B) {
        if (isValidJson(raw)) return JsonRaw(raw);
      }
    }
    return JsonRaw(jsonEncode(raw));
  }

  @override
  void validateValue(App app, Record record) {
    final Object? raw = record.getRaw(name);
    if (raw is! JsonRaw) throw validators.errUnsupportedValueType;

    final int max = calculateMaxBodySize();
    if (isLongerThan(raw.raw, max)) {
      throw validation.ValidationError(
        'validation_json_size_limit',
        'The maximum allowed JSON size is {{.maxSize}} bytes',
        params: <String, Object?>{'maxSize': max},
      );
    }
    if (raw.isNotEmpty && !isValidJson(raw.raw, uniqueKeys: true)) {
      throw const validation.ValidationError('validation_invalid_json', 'Must be a valid json value');
    }
    if (required && JsonRaw(raw.raw.trim()).isBlank) throw validation.errRequired;
  }
}
