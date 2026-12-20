// Ported from: tools/router/error.go
import 'dart:io';

import 'package:dox_annotation/dox_annotation.dart';

import '../../core/errors.dart';
import '../dbx/dbx.dart';
import '../inflector/inflector.dart';
import '../validation/validation.dart';

/// SafeErrorItem defines a common error interface for a printable public safe error.
abstract interface class SafeErrorItem {
  /// Code represents a fixed unique identifier of the error (usually used as translation key).
  String get code;

  /// Error is the default English human readable error message that will be returned.
  String get message;
}

/// SafeErrorResolver defines an optional interface for error items that want to change their own public data.
abstract interface class SafeErrorResolver {
  Object? resolve(Map<String, Object?> errData);
}

/// ApiError defines the struct for a basic api error response.
class ApiError implements Exception, JsonWritable {
  ApiError(this.status, String message, [this.rawData])
    : data = _safeErrorsData(rawData),
      message = sentenize(message == '' ? _statusText(status) : message).trim();

  /// The unformatted error data (could be an internal error, text, etc.)
  final Object? rawData;
  Map<String, Object?> data;
  String message;
  int status;

  Map<String, Object?> toJson() => <String, Object?>{'data': data, 'message': message, 'status': status};

  @override
  void writeJson(JsonWriter w) {
    w
      ..startObject()
      ..key('data')
      ..value(data)
      ..key('message')
      ..string(message)
      ..key('status')
      ..integer(status)
      ..endObject();
  }

  @override
  String toString() => message;
}

/// Creates and returns 404 ApiError.
ApiError newNotFoundError([String message = '', Object? data]) =>
    ApiError(404, message == '' ? "The requested resource wasn't found." : message, data);

/// Creates and returns 400 ApiError.
ApiError newBadRequestError([String message = '', Object? data]) =>
    ApiError(400, message == '' ? 'Something went wrong while processing your request.' : message, data);

/// Creates and returns 403 ApiError.
ApiError newForbiddenError([String message = '', Object? data]) =>
    ApiError(403, message == '' ? 'You are not allowed to perform this request.' : message, data);

/// Creates and returns 401 ApiError.
ApiError newUnauthorizedError([String message = '', Object? data]) =>
    ApiError(401, message == '' ? 'Missing or invalid authentication.' : message, data);

/// Creates and returns 500 ApiError.
ApiError newInternalServerError([String message = '', Object? data]) =>
    ApiError(500, message == '' ? 'Something went wrong while processing your request.' : message, data);

/// Creates and returns 429 ApiError.
ApiError newTooManyRequestsError([String message = '', Object? data]) =>
    ApiError(429, message == '' ? 'Too Many Requests.' : message, data);

/// Wraps [err] into an ApiError instance (if not already).
ApiError toApiError(Object err) => knownApiError(err) ?? newBadRequestError('', err);

/// The ApiError in [err], or a 404 one for a missing record or file. Null for any other error.
ApiError? knownApiError(Object err) {
  final ApiError? api = errorAs<ApiError>(err);
  if (api != null) return api;
  final bool missing = errorAs<NoRowsException>(err) != null || errorAs<PathNotFoundException>(err) != null;
  return missing ? newNotFoundError('', err) : null;
}

Map<String, Object?> _safeErrorsData(Object? data) {
  if (data == null) return <String, Object?>{};
  if (data is Map<Object?, Object?>) {
    // json.Deterministic: the keys are sorted
    final List<String> keys = data.keys.cast<String>().toList()..sort();
    return <String, Object?>{for (final String k in keys) k: _safeErrorItem(data[k])};
  }
  final ValidationErrors? errors = errorAs<ValidationErrors>(data);
  if (errors == null) return <String, Object?>{};
  return <String, Object?>{
    for (final MapEntry<String, Object> e in errors.entries) e.key: _safeErrorItem(e.value),
  };
}

Object? _safeErrorItem(Object? err) {
  if (err is Map<Object?, Object?> || err is ValidationErrors) return _safeErrorsData(err);
  final Map<String, Object?> data = err is SafeErrorItem
      ? <String, Object?>{'code': err.code, 'message': sentenize(err.message)}
      : safeErrorJson(err);
  return err is SafeErrorResolver ? err.resolve(data) : data;
}

String _statusText(int status) => switch (status) {
  400 => 'Bad Request',
  401 => 'Unauthorized',
  402 => 'Payment Required',
  403 => 'Forbidden',
  404 => 'Not Found',
  405 => 'Method Not Allowed',
  406 => 'Not Acceptable',
  408 => 'Request Timeout',
  409 => 'Conflict',
  410 => 'Gone',
  411 => 'Length Required',
  412 => 'Precondition Failed',
  413 => 'Request Entity Too Large',
  414 => 'Request URI Too Long',
  415 => 'Unsupported Media Type',
  416 => 'Requested Range Not Satisfiable',
  417 => 'Expectation Failed',
  418 => "I'm a teapot",
  422 => 'Unprocessable Entity',
  423 => 'Locked',
  424 => 'Failed Dependency',
  425 => 'Too Early',
  426 => 'Upgrade Required',
  428 => 'Precondition Required',
  429 => 'Too Many Requests',
  431 => 'Request Header Fields Too Large',
  451 => 'Unavailable For Legal Reasons',
  500 => 'Internal Server Error',
  501 => 'Not Implemented',
  502 => 'Bad Gateway',
  503 => 'Service Unavailable',
  504 => 'Gateway Timeout',
  507 => 'Insufficient Storage',
  511 => 'Network Authentication Required',
  _ => '',
};
