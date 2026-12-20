// Ported from: tools/types/json_raw.go
//
// Difference: JsonRaw holds the JSON text and decodes it only when [decoded] is
// read. A json field goes from the database to the response with no decoding.

import 'dart:convert';
import 'dart:typed_data';

import 'package:dox_annotation/dox_annotation.dart';

import '../cast.dart';
import 'geo_point.dart';
import 'valuer.dart';

/// Creates a new [JsonRaw] from the provided value
/// (a JSON text, a [JsonRaw], or any value that is encoded to JSON).
JsonRaw parseJsonRaw(Object? value) => JsonRaw.parse(value);

/// A JSON text that is safe for db read/write.
final class JsonRaw implements Valuer, JsonWritable {
  /// Wraps [raw], which must be a JSON text or empty.
  JsonRaw([this.raw = '']);

  /// Any value that is not a text, bytes or [JsonRaw] is encoded to JSON.
  factory JsonRaw.parse(Object? value) => switch (value) {
    null => JsonRaw(),
    final JsonRaw v => v,
    final String v => JsonRaw(v),
    final Uint8List v => JsonRaw(utf8.decode(v, allowMalformed: true)),
    _ => JsonRaw(encodeJson(value)),
  };

  /// The JSON text. It is empty when there is no value.
  final String raw;

  Object? _decoded;
  bool _isDecoded = false;

  bool get isEmpty => raw.isEmpty;
  bool get isNotEmpty => raw.isNotEmpty;

  /// Whether there is no value or it is `null`.
  bool get isEmptyOrNull => raw.isEmpty || raw == 'null';

  /// Whether the text is one of the blank JSON values
  /// (no text, `null`, `""`, `[]` or `{}`).
  bool get isBlank => switch (raw) {
    '' || 'null' || '""' || '[]' || '{}' => true,
    _ => false,
  };

  /// The decoded value. It is kept, so do not change it.
  /// Null when the text is not valid JSON.
  Object? get decoded {
    if (!_isDecoded) {
      _isDecoded = true;
      if (raw.isNotEmpty) {
        try {
          _decoded = jsonDecode(raw);
        } on FormatException {
          // keep it null
        }
      }
    }
    return _decoded;
  }

  /// The JSON text, `null` when there is no value.
  @override
  String toString() => raw.isEmpty ? 'null' : raw;

  @override
  Object? value() => raw.isEmpty ? null : raw;

  Object? toJson() => decoded;

  /// Copies the text without its spaces, like Go, and with no check. Use
  /// [isValidJson] before, when the text can come from the outside.
  @override
  void writeJson(JsonWriter writer) =>
      raw.isEmpty ? writer.value(null) : writer.run(JsonRun(compactJson(raw)));

  @override
  bool operator ==(Object other) => other is JsonRaw && other.raw == raw;

  @override
  int get hashCode => raw.hashCode;
}

/// Encodes like Go's `json.Marshal` with `Deterministic`: the keys of the maps
/// are sorted and the whole doubles have no ".0".
String encodeJson(Object? value) => jsonEncode(goJsonValue(value));

/// Like [encodeJson], but the keys keep their order: for the structs of Go (eg. Settings, Collection), whose
/// fields are marshaled in the order of the declaration and not sorted like the keys of a map.
String encodeJsonStruct(Object? value) => jsonEncode(goJsonValue(value, sortKeys: false));

/// The plain JSON value that Dart encodes to the same text as Go.
Object? goJsonValue(Object? v, {bool sortKeys = true}) {
  if (v == null || v is String || v is int || v is bool) return v;
  if (v is double) return jsonNumber(v);
  if (v is Uint8List) return base64.encode(v);
  if (v is Map) {
    final List<String> keys = <String>[
      for (final Object? k in v.keys) toStringValue(k),
    ];
    final List<Object?> values = v.values.toList();
    final List<int> order = List<int>.generate(keys.length, (int i) => i)
      ..sort(sortKeys ? (int a, int b) => keys[a].compareTo(keys[b]) : (int a, int b) => a.compareTo(b));
    return <String, Object?>{
      for (final int i in order) keys[i]: goJsonValue(values[i], sortKeys: sortKeys),
    };
  }
  if (v is Iterable) return <Object?>[for (final Object? x in v) goJsonValue(x, sortKeys: sortKeys)];
  if (v is GeoPoint) return v.toJson(); // a struct in Go, so its keys are not sorted
  return goJsonValue((v as dynamic).toJson(), sortKeys: sortKeys);
}

/// [s] without the spaces between its values (Go's `json.Compact`).
String compactJson(String s) {
  int i = 0;
  while (i < s.length && s.codeUnitAt(i) > 0x20) {
    i++;
  }
  if (i == s.length) return s; // the usual case

  final StringBuffer out = StringBuffer();
  int start = 0; // what is not written yet
  bool inString = false;
  for (i = 0; i < s.length; i++) {
    final int c = s.codeUnitAt(i);
    if (inString) {
      if (c == 0x5C) {
        i++;
      } else if (c == 0x22) {
        inString = false;
      }
    } else if (c == 0x22) {
      inString = true;
    } else if (c <= 0x20) {
      out.write(s.substring(start, i));
      start = i + 1;
    }
  }
  out.write(s.substring(start));
  return out.toString();
}

/// Whether [s] is one valid JSON value. It decodes nothing and makes no strings.
///
/// With [uniqueKeys] an object with the same key twice is not valid (Go's `encoding/json/v2`).
bool isValidJson(String s, {bool uniqueKeys = false}) {
  final _JsonScanner scanner = _JsonScanner(s, uniqueKeys);
  return scanner.value(0) && scanner.atEnd();
}

/// Makes valid JSON of a compact JSON text that was cut off, with everything that Go's `encoding/json/v2` still
/// reads of it: an incomplete value becomes null, an incomplete key is dropped.
String completeJson(String s) {
  final List<int> open = <int>[];
  bool inKey = false; // from the { or , of an object up to the :
  int keyStart = 0;
  int i = 0;
  while (i < s.length) {
    final int c = s.codeUnitAt(i);
    if (c == 0x7B || c == 0x5B) {
      open.add(c);
      inKey = c == 0x7B;
      keyStart = ++i;
    } else if (c == 0x7D || c == 0x5D) {
      open.removeLast();
      inKey = false;
      i++;
    } else if (c == 0x2C) {
      inKey = open.last == 0x7B;
      keyStart = i++;
    } else if (c == 0x3A) {
      inKey = false;
      i++;
    } else {
      final _JsonScanner scanner = _JsonScanner(s, false)..i = i;
      if (!scanner.value(0)) break;
      i = scanner.i;
    }
  }
  final StringBuffer out = StringBuffer(s.substring(0, inKey ? keyStart : i));
  if (!inKey && (i == 0 || const <int>[0x3A, 0x5B, 0x2C].contains(s.codeUnitAt(i - 1)))) out.write('null');
  for (final int c in open.reversed) {
    out.write(c == 0x7B ? '}' : ']');
  }
  return out.toString();
}

class _JsonScanner {
  _JsonScanner(this.s, this.uniqueKeys) : n = s.length;

  final String s;
  final bool uniqueKeys;
  final int n;
  int i = 0;

  void space() {
    while (i < n) {
      final int c = s.codeUnitAt(i);
      if (c != 0x20 && c != 0x0A && c != 0x0D && c != 0x09) return;
      i++;
    }
  }

  bool atEnd() {
    space();
    return i == n;
  }

  bool take(int c) {
    if (i < n && s.codeUnitAt(i) == c) {
      i++;
      return true;
    }
    return false;
  }

  bool word(String w) {
    if (!s.startsWith(w, i)) return false;
    i += w.length;
    return true;
  }

  bool value(int depth) {
    space();
    if (i >= n || depth > 10000) return false;
    switch (s.codeUnitAt(i)) {
      case 0x7B: // {
        i++;
        space();
        if (take(0x7D)) return true;
        final Set<String>? keys = uniqueKeys ? <String>{} : null;
        do {
          space();
          final int start = i;
          if (!string()) return false;
          if (keys != null && !keys.add(_key(start))) return false;
          space();
          if (!take(0x3A) || !value(depth + 1)) return false;
          space();
        } while (take(0x2C));
        return take(0x7D);
      case 0x5B: // [
        i++;
        space();
        if (take(0x5D)) return true;
        do {
          if (!value(depth + 1)) return false;
          space();
        } while (take(0x2C));
        return take(0x5D);
      case 0x22:
        return string();
      case 0x74:
        return word('true');
      case 0x66:
        return word('false');
      case 0x6E:
        return word('null');
      default:
        return number();
    }
  }

  /// The key from [start] up to here, without its quotes. `"\u0061"` is the same key as `"a"`.
  String _key(int start) {
    final String raw = s.substring(start + 1, i - 1);
    return raw.contains(r'\') ? jsonDecode('"$raw"') as String : raw;
  }

  bool string() {
    if (!take(0x22)) return false;
    while (i < n) {
      final int c = s.codeUnitAt(i++);
      if (c == 0x22) return true;
      if (c < 0x20) return false;
      if (c != 0x5C) continue;
      if (i >= n) return false;
      switch (s.codeUnitAt(i++)) {
        case 0x22 || 0x5C || 0x2F || 0x62 || 0x66 || 0x6E || 0x72 || 0x74:
          continue;
        case 0x75:
          if (i + 4 > n) return false;
          for (final int end = i + 4; i < end; i++) {
            final int h = s.codeUnitAt(i) | 0x20;
            if (!(h >= 0x30 && h <= 0x39 && s.codeUnitAt(i) >= 0x30) &&
                !(h >= 0x61 && h <= 0x66)) {
              return false;
            }
          }
        default:
          return false;
      }
    }
    return false;
  }

  bool digits() {
    final int start = i;
    while (i < n && (s.codeUnitAt(i) ^ 0x30) <= 9) {
      i++;
    }
    return i > start;
  }

  bool number() {
    take(0x2D);
    if (!take(0x30) && !digits()) return false;
    if (take(0x2E) && !digits()) return false;
    if (take(0x65) || take(0x45)) {
      if (!take(0x2B)) take(0x2D);
      return digits();
    }
    return true;
  }
}
