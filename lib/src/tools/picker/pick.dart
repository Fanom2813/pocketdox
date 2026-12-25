// Ported from: tools/picker/pick.go
//
// Difference: Go encodes the data to JSON, decodes it and deletes the fields.
// Here the fields are a small cached tree that is applied while the response is
// written ([JsonWritable]) or while the picked values are copied (`toJson`).

import 'dart:convert';

import 'package:dox_annotation/dox_annotation.dart';

import '../lru_cache.dart';
import '../search/provider.dart' show Result;
import '../tokenizer/tokenizer.dart';
import '../types/json_raw.dart';
import '../types/valuer.dart';
import 'excerpt_modifier.dart';
import 'modifiers.dart';

/// Thrown when a modifier fails for the provided data.
class InvalidModifierDataException implements Exception {
  const InvalidModifierDataException(this.cause);

  final Object cause;

  @override
  String toString() =>
      'failed to apply some of the field modifiers for the provided data: $cause';
}

/// Returns a view of [data] containing only the fields from the parsed
/// [rawFields] expression. It writes itself as JSON, or call its `toJson()` to
/// get the plain value.
///
/// [rawFields] is a comma separated string of the fields to include.
/// Nested fields should be listed with dot-notation.
/// Fields value modifiers are also supported using the `:modifier(args)` format
/// (see [modifiers]).
///
/// Throws when [rawFields] is not valid, and an [InvalidModifierDataException] when a modifier fails.
///
/// ```dart
/// pick(<String, Object?>{'a': 1, 'b': 2, 'c': {'c1': 11, 'c2': 22}}, 'a,c.c1');
/// // {"a": 1, "c": {"c1": 11}}
/// ```
Picked pick(Object? data, String rawFields) {
  final _Fields fields = _parseFields(rawFields);
  final Picked picked = Picked._(data, fields);
  // such a modifier has to run before the first byte of the response is written
  return fields.canFail ? Picked._(picked.toJson(), _everything) : picked;
}

final _Fields _everything = _Fields()..all = true;

final LruCache<String, _Fields> _cache = LruCache<String, _Fields>(200);

/// The selected fields of one level.
final class _Fields {
  /// Whether the value itself is selected, with everything in it.
  bool all = false;
  Modifier? modifier;
  Map<String, _Fields>? children;

  /// Only for the root: whether there is a modifier that can fail. (An excerpt never does.)
  bool canFail = false;

  bool get isPlain => all && modifier == null;

  /// The fields of the value with the given key, or null when it is not selected.
  _Fields? of(String key) {
    final Map<String, _Fields>? c = children;
    if (c == null) return null;
    _Fields? found = c[key];
    if (found == null && key.contains('.')) {
      // a key with dots
      found = this;
      for (final String part in key.split('.')) {
        found = found?.children?[part];
      }
    }
    if (found != null) return found;
    final _Fields? any = c['*'];
    return any != null && any.all ? any : null;
  }
}

_Fields _parseFields(String rawFields) {
  final _Fields? cached = _cache.get(rawFields);
  if (cached != null) return cached;

  final _Fields root = _Fields();
  for (final String field in Tokenizer(rawFields).scanAll()) {
    final int colon = field.indexOf(':');
    String path = colon < 0 ? field : field.substring(0, colon);
    final Modifier? modifier = colon < 0
        ? null
        : initModifier(field.substring(colon + 1));
    if (path.length > 1 && path.endsWith('.')) {
      path = path.substring(0, path.length - 1);
    }
    if (modifier != null && modifier is! ExcerptModifier) root.canFail = true;
    _Fields node = root;
    for (final String part in path.split('.')) {
      node = (node.children ??= <String, _Fields>{})[part] ??= _Fields();
    }
    node
      ..all = true
      ..modifier = modifier;
  }
  if (root.children == null) root.all = true; // nothing to pick
  if (rawFields.length <= 2048) _cache.set(rawFields, root);
  return root;
}

/// The data with only the picked fields, see [pick].
final class Picked implements JsonWritable {
  const Picked._(this._data, this._fields);

  final Object? _data;
  final _Fields _fields;

  /// The picked fields as plain JSON values (maps, lists, strings, etc.).
  Object? toJson() {
    final Object? data = _data;
    // keep the same fields format when used with single item or search results
    return data is Result
        ? <String, Object?>{
            ...data.toJson(),
            'items': _copy(data.items, _fields),
          }
        : _copy(data, _fields);
  }

  @override
  void writeJson(JsonWriter writer) {
    final Object? data = _data;
    if (data is Result) {
      writer
        ..startObject()
        ..key('items');
      _write(writer, data.items, _fields);
      data.writeTotals(writer);
      writer.endObject();
    } else {
      _write(writer, data, _fields);
    }
  }
}

Object? _modify(Modifier modifier, Object? value) {
  try {
    return modifier.modify(_plain(value));
  } on Exception catch (e) {
    throw InvalidModifierDataException(e);
  }
}

/// The JSON value of an object that is not one itself.
Object? _plain(Object? v) {
  if (v == null || v is String || v is num || v is bool) return v;
  if (v is Map || v is List) return v;
  if (v is JsonRaw) return v.decoded;
  if (v is Iterable) return v.toList();
  return (v as dynamic).toJson();
}

/// Whether the items of a list are objects. The first one decides.
bool _hasObjects(List<Object?> list) {
  if (list.isEmpty) return false;
  final Object? first = list.first;
  if (first is Map) return true;
  if (first is JsonWritable && first is! Valuer) return true;
  return _plain(first) is Map;
}

Object? _copy(Object? value, _Fields fields) {
  if (fields.all) {
    final Modifier? m = fields.modifier;
    return m == null ? value : _modify(m, value);
  }
  final Object? v = _plain(value);
  if (v is Map) {
    final Map<String, Object?> out = <String, Object?>{};
    v.forEach((Object? k, Object? item) {
      final String key = k.toString();
      final _Fields? f = fields.of(key);
      if (f != null) out[key] = _copy(item, f);
    });
    return out;
  }
  if (v is List && _hasObjects(v)) {
    return <Object?>[for (final Object? item in v) _copy(item, fields)];
  }
  return v;
}

final JsonRun _openList = JsonRun('[');
final JsonRun _closeList = JsonRun(']');

void _write(JsonWriter out, Object? value, _Fields fields) {
  if (fields.all) {
    final Modifier? m = fields.modifier;
    out.value(m == null ? value : _modify(m, value));
    return;
  }
  if (value is JsonWritable && value is! JsonRaw) {
    value.writeJson(_PickWriter(out, fields));
    return;
  }
  final Object? v = _plain(value);
  if (v is Map) {
    out.startObject();
    v.forEach((Object? k, Object? item) {
      final String key = k.toString();
      final _Fields? f = fields.of(key);
      if (f == null) return;
      out.key(key);
      _write(out, item, f);
    });
    out.endObject();
  } else if (v is List && _hasObjects(v)) {
    out.run(_openList);
    for (int i = 0; i < v.length; i++) {
      if (i > 0) out.run(JsonRun.comma);
      _write(out, v[i], fields);
    }
    out.run(_closeList);
  } else {
    out.value(v);
  }
}

/// A writer that has to see each key, so an object can not give it several fields in one [JsonRun].
abstract interface class KeyJsonWriter implements JsonWriter {}

/// Passes on only the picked fields of an object that writes itself.
///
/// The object has to use [key] and then one value. A modifier is applied to the
/// single values, not to an object that is written with a nested [startObject].
final class _PickWriter implements KeyJsonWriter {
  _PickWriter(this._out, _Fields fields) : _next = fields;

  final JsonWriter _out;

  /// The fields of the next value. Null when it is not selected.
  _Fields? _next;

  /// The fields of the open objects.
  final List<_Fields?> _open = <_Fields?>[];

  @override
  void startObject() {
    _open.add(_next);
    if (_next != null) _out.startObject();
  }

  @override
  void key(String key) {
    final _Fields? current = _open.last;
    if (current == null) return;
    _next = current.all ? current : current.of(key);
    if (_next != null) _out.key(key);
  }

  @override
  void endObject() {
    if (_open.removeLast() != null) _out.endObject();
  }

  @override
  void value(Object? value) {
    final _Fields? f = _next;
    if (f == null) return;
    if (f.isPlain) {
      _out.value(value);
    } else {
      _write(_out, value, f);
    }
  }

  @override
  void string(String? value) {
    final _Fields? f = _next;
    if (f == null) return;
    final Modifier? m = f.modifier;
    if (m == null) {
      _out.string(value);
    } else {
      _out.value(_modify(m, value));
    }
  }

  @override
  void integer(int? value) => _scalar(value);

  @override
  void boolean(bool? value) => _scalar(value);

  @override
  void dateTime(DateTime? value) => _scalar(value?.toIso8601String());

  void _scalar(Object? value) {
    final _Fields? f = _next;
    if (f == null) return;
    final Modifier? m = f.modifier;
    _out.value(m == null ? value : _modify(m, value));
  }

  @override
  void run(JsonRun run) {
    final _Fields? f = _next;
    if (f == null) return;
    if (f.isPlain) {
      _out.run(run);
    } else {
      _write(_out, jsonDecode(utf8.decode(run.bytes)), f);
    }
  }
}
