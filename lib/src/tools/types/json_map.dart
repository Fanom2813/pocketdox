// Ported from: tools/types/json_map.go
//
// Difference: a plain Dart map is enough. dbx writes a map as JSON text, and
// [parseJsonMap] is the `Scan` method.

import 'dart:convert';
import 'dart:typed_data';

import '../errors.dart';

/// Returns the map of a value read from the database
/// (null, a JSON text, or a map). Throws when it is not a JSON object.
Map<String, T> parseJsonMap<T>(Object? value) {
  final Object? v = value is Uint8List ? utf8.decode(value) : value;
  if (v == null || v == '') return <String, T>{};
  if (v is Map<String, T>) return v;
  if (v is! String) {
    throw MessageException('failed to unmarshal JSONMap[T] value: "$value"');
  }
  final Object? decoded = jsonDecode(v);
  if (decoded == null) return <String, T>{};
  if (decoded is! Map<String, Object?> ||
      !decoded.values.every((Object? e) => e is T)) {
    throw MessageException('failed to unmarshal JSONMap[T] value: "$value"');
  }
  return <String, T>{
    for (final MapEntry<String, Object?> e in decoded.entries)
      e.key: e.value as T,
  };
}
