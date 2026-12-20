// Ported from: tools/router/unmarshal_request_data.go
//
// Go also fills structs by reflection. Dart has no reflection, so forms read the map.
import 'dart:convert';

/// JSONPayloadKey is the key for the special unmarshalRequestData case
/// used for reading serialized json payload without normalization.
const String jsonPayloadKey = '@jsonPayload';

/// Turns url values (query, multipart/form-data, etc.) into a map.
///
/// Each value will be inferred and converted to its bool, numeric, or string equivalent value
/// (refer to [inferValue] for the exact rules). A repeated key gives a list.
Map<String, Object?> unmarshalRequestData(Map<String, List<Object>> data) {
  final Map<String, Object?> dst = <String, Object?>{};
  data.forEach((String k, List<Object> v) {
    if (k == jsonPayloadKey) return; // unmarshaled separately
    dst[k] = v.length == 1
        ? _infer(v[0])
        : <Object?>[for (final Object item in v) _infer(item)];
  });

  // Special case to scan serialized json string without
  // normalization alongside the other data values
  for (final Object payload in data[jsonPayloadKey] ?? const <Object>[]) {
    final Object? decoded = jsonDecode(payload as String);
    if (decoded is! Map<String, Object?>) {
      throw const FormatException('the $jsonPayloadKey value must be a json object');
    }
    dst.addAll(decoded);
  }
  return dst;
}

Object _infer(Object v) => v is String ? inferValue(v) : v;

/// In order to support more seamlessly both json and multipart/form-data requests,
/// the following normalization rules are applied for plain multipart string values:
/// - "true" is converted to the json `true`
/// - "false" is converted to the json `false`
/// - numeric strings are converted to json number ONLY if the resulted minimal number string representation
///   is the same as the provided raw string (aka. scientific notations, "Infinity", "0.0", "0001", etc. are kept as string)
/// - any other string (empty string too) is left as it is
Object inferValue(String raw) {
  switch (raw) {
    case '':
      return raw;
    case 'true':
      return true;
    case 'false':
      return false;
    case '-0': // Go keeps the sign of the zero
      return -0.0;
  }
  final int c = raw.codeUnitAt(0);
  if (c == 0x2D || (c >= 0x30 && c <= 0x39)) {
    final int? i = raw.length < 16 ? int.tryParse(raw) : null;
    if (i != null) return i.toString() == raw ? i : raw;
    final double? d = double.tryParse(raw);
    if (d != null && d.isFinite && !raw.contains('e') && !raw.contains('E')) {
      final String text = d == d.truncateToDouble() && d.abs() < 1e21 ? d.toStringAsFixed(0) : d.toString();
      if (text == raw) return d == d.truncateToDouble() && d.abs() < 9e15 ? d.toInt() : d;
    }
  }
  return raw;
}
