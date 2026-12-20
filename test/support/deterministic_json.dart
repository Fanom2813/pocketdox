// Not an upstream file: Go tests marshal with json.Deterministic(true) (sorted object keys),
// Dart's jsonEncode keeps insertion order. This helper gives the same output for tests.
import 'dart:convert';

/// deterministicJson encodes [value] as compact JSON with the keys of every
/// object sorted, like Go's `json.Marshal(v, json.Deterministic(true))`.
///
/// Go only sorts map keys; the fields of a struct keep their declaration order.
/// With [keepTopLevelOrder] the keys of the outermost object are not sorted (a Go
/// struct whose fields are maps), the maps inside it are.
String deterministicJson(Object? value, {bool keepTopLevelOrder = false}) {
  final Object? plain = jsonDecode(jsonEncode(value));
  if (keepTopLevelOrder && plain is Map<String, dynamic>) {
    return jsonEncode(<String, Object?>{for (final MapEntry<String, dynamic> e in plain.entries) e.key: _sorted(e.value)});
  }
  return jsonEncode(_sorted(plain));
}

Object? _sorted(Object? v) {
  if (v is Map<String, dynamic>) {
    final List<String> keys = v.keys.toList()..sort();
    return <String, Object?>{for (final String k in keys) k: _sorted(v[k])};
  }
  if (v is List<dynamic>) {
    return <Object?>[for (final Object? e in v) _sorted(e)];
  }
  return v;
}
