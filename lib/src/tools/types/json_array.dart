// Ported from: tools/types/json_array.go
//
// Difference: a plain Dart list is enough. dbx writes a list as JSON text, and
// [parseJsonArray] is the `Scan` method.

import 'dart:convert';
import 'dart:typed_data';

import '../errors.dart';

/// Returns the list of a value read from the database
/// (null, a JSON text, or a list). Throws when it is not a JSON array.
List<T> parseJsonArray<T>(Object? value) {
  final Object? v = value is Uint8List ? utf8.decode(value) : value;
  if (v == null || v == '') return <T>[];
  if (v is List<T>) return v;
  if (v is! String) {
    throw MessageException('failed to unmarshal JSONArray value: "$value"');
  }
  final Object? decoded = jsonDecode(v);
  if (decoded == null) return <T>[];
  if (decoded is! List || !decoded.every((Object? e) => e is T)) {
    throw MessageException('failed to unmarshal JSONArray value: "$value"');
  }
  return decoded.cast<T>().toList();
}
