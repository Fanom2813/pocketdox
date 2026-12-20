// Dart only: port of ozzo-validation error.go.
//
// Copyright 2016 Qiang Xue. MIT licence, see LICENSE-POCKETBASE.md.

import 'dart:collection';

import 'package:dox_annotation/dox_annotation.dart';

import '../cast.dart';
import '../inflector/inflector.dart';
import '../types/valuer.dart';

/// A validation error with a fixed code and a message.
///
/// The message can have `{{.name}}` parts that are filled from [params].
class ValidationError implements Exception, JsonWritable {
  const ValidationError(
    this.code,
    this.message, {
    this.params = const <String, Object?>{},
  });

  /// A fixed identifier, usually used as a translation key.
  final String code;

  /// The message template.
  final String message;

  final Map<String, Object?> params;

  ValidationError setCode(String code) =>
      ValidationError(code, message, params: params);

  ValidationError setMessage(String message) =>
      ValidationError(code, message, params: params);

  ValidationError setParams(Map<String, Object?> params) =>
      ValidationError(code, message, params: params);

  ValidationError addParam(String name, Object? value) => ValidationError(
    code,
    message,
    params: <String, Object?>{...params, name: value},
  );

  static final RegExp _placeholder = RegExp(r'\{\{-?\s*\.(\w+)\s*-?\}\}');

  /// The message with its params filled in.
  @override
  String toString() {
    if (params.isEmpty || !message.contains('{{')) return message;
    return message.replaceAllMapped(_placeholder, (Match m) {
      final String name = m[1]!;
      if (!params.containsKey(name)) return '<no value>';
      final Object? v = params[name];
      return v == null ? '<no value>' : formatValue(v);
    });
  }

  /// The public form of the error in the `data` of an API error.
  Map<String, Object?> toJson() => <String, Object?>{
    'code': code,
    'message': sentenize(toString()),
    if (params.isNotEmpty) 'params': _jsonParams(),
  };

  @override
  void writeJson(JsonWriter writer) {
    writer
      ..startObject()
      ..key('code')
      ..string(code)
      ..key('message')
      ..string(sentenize(toString()));
    if (params.isNotEmpty) {
      writer
        ..key('params')
        ..value(_jsonParams());
    }
    writer.endObject();
  }

  Map<String, Object?> _jsonParams() => <String, Object?>{
    for (final String k in params.keys.toList()..sort())
      k: switch (params[k]) {
        final double v => jsonNumber(v),
        final JsonWritable v => v,
        final Valuer v => v.value(),
        final DateTime v => v.toUtc().toIso8601String(),
        final Object? v => v,
      },
  };
}

/// Validation errors by field name, ordered by name.
///
/// A value is a [ValidationError], nested [ValidationErrors] or any other
/// exception. The last one is public as "Invalid value." only.
class ValidationErrors implements Exception, JsonWritable {
  ValidationErrors([Map<String, Object?>? errors]) {
    if (errors != null) addAll(errors);
  }

  final SplayTreeMap<String, Object> _errors = SplayTreeMap<String, Object>();

  Object? operator [](String name) => _errors[name];

  /// Sets the error of a field. Null removes it.
  void operator []=(String name, Object? error) {
    if (error == null) {
      _errors.remove(name);
    } else {
      _errors[name] = error;
    }
  }

  bool get isEmpty => _errors.isEmpty;
  bool get isNotEmpty => _errors.isNotEmpty;
  int get length => _errors.length;
  Iterable<String> get keys => _errors.keys;
  Iterable<Object> get values => _errors.values;
  Iterable<MapEntry<String, Object>> get entries => _errors.entries;
  bool containsKey(String name) => _errors.containsKey(name);
  Object? remove(String name) => _errors.remove(name);

  void addAll(Map<String, Object?> errors) => errors.forEach(
    (String name, Object? error) => this[name] = error,
  );

  /// Copies the errors of [other] over these.
  void merge(ValidationErrors other) => _errors.addAll(other._errors);

  Map<String, Object> toMap() => Map<String, Object>.of(_errors);

  /// Throws these errors when there is at least one.
  void throwIfNotEmpty() {
    if (_errors.isNotEmpty) throw this;
  }

  @override
  String toString() {
    if (_errors.isEmpty) return '';
    final StringBuffer s = StringBuffer();
    _errors.forEach((String name, Object error) {
      if (s.isNotEmpty) s.write('; ');
      s
        ..write(name)
        ..write(error is ValidationErrors ? ': ($error)' : ': $error');
    });
    s.write('.');
    return s.toString();
  }

  /// The public form of the errors, as in the `data` of an API error.
  Map<String, Object?> toJson() => <String, Object?>{
    for (final MapEntry<String, Object> e in _errors.entries)
      e.key: safeErrorJson(e.value),
  };

  @override
  void writeJson(JsonWriter writer) {
    writer.startObject();
    _errors.forEach((String name, Object error) {
      writer.key(name);
      if (error is JsonWritable) {
        error.writeJson(writer);
      } else {
        writer.value(safeErrorJson(error));
      }
    });
    writer.endObject();
  }
}

/// The public JSON of one error. The details of an unknown error are hidden.
Map<String, Object?> safeErrorJson(Object? error) => switch (error) {
  final ValidationErrors e => e.toJson(),
  final ValidationError e => e.toJson(),
  _ => const <String, Object?>{
    'code': 'validation_invalid_value',
    'message': 'Invalid value.',
  },
};
