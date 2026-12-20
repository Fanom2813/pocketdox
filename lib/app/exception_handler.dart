// Dart only: PocketBase makes these errors in its own router.
import 'dart:io';

import 'package:dox_core/dox_core.dart';

import 'package:pocketdox/app/http/middleware/body_limit.middleware.dart';
import 'package:pocketdox/src/core/errors.dart';
import 'package:pocketdox/src/tools/router/error.dart';
import 'package:pocketdox/src/tools/validation/validation.dart' show ValidationError, ValidationErrors;

/// The errors outside of the routes of PocketDox, in the format of PocketBase: the ones that Dox finds before a route
/// runs, and the ones of your own Dox routes.
///
/// The routes of PocketDox answer their errors in DoxRoutes, because the answer keeps the headers that hooks and
/// middlewares have set. Both use [knownApiError].
class PocketExceptionHandler extends ExceptionHandler {
  const PocketExceptionHandler();

  @override
  void report(Object error, StackTrace stackTrace) {
    // (like Dox does for its own 4xx exceptions)
    if (_toApiError(error).status >= 500) super.report(error, stackTrace);
  }

  @override
  dynamic render(Object error, HttpRequest req) {
    final ApiError api = _toApiError(error);
    return DoxResponse(req.method == 'HEAD' ? null : api.toJson()).statusCode(api.status);
  }

  static ApiError _toApiError(Object error) => switch (error) {
    PayloadTooLargeException() => errRequestEntityTooLarge(),
    ValidationException() => ApiError(error.code, '', _fieldErrors(error)),
    IHttpException(:final int code) when code != 500 => ApiError(code, code == 404 ? newNotFoundError().message : ''),
    _ when errorAs<ValidationErrors>(error) != null => toApiError(error),
    // (not the 400 of PocketBase: the client did nothing wrong when the server has a bug)
    _ => knownApiError(error) ?? newInternalServerError(),
  };

  /// The first error of each field.
  static Map<String, Object?> _fieldErrors(ValidationException e) {
    final Map<String, Object?> out = <String, Object?>{};
    for (final ValidationIssue i in e.issues) {
      out.putIfAbsent(i.dottedPath, () => ValidationError(i.code, i.message));
    }
    if (out.isEmpty && e.message is Map<Object?, Object?>) {
      (e.message as Map<Object?, Object?>).forEach((Object? k, Object? v) {
        out['$k'] = ValidationError(e.errorCode, '$v');
      });
    }
    return out;
  }
}
