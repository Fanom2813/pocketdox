// Dart only: PocketBase makes these errors in its own router.
import 'dart:io';

import 'package:dox_core/dox_core.dart';

import 'package:pocketdox/app/http/middleware/body_limit.middleware.dart';
import 'package:pocketdox/src/tools/router/error.dart';

/// The errors that Dox finds before a route runs, in the format of PocketBase.
class PocketExceptionHandler extends ExceptionHandler {
  const PocketExceptionHandler();

  @override
  dynamic render(Object error, HttpRequest req) {
    final ApiError api = switch (error) {
      PayloadTooLargeException() => errRequestEntityTooLarge(),
      IHttpException(:final int code) when code != 500 => ApiError(code, code == 404 ? newNotFoundError().message : ''),
      _ => newInternalServerError(),
    };
    return DoxResponse(req.method == 'HEAD' ? null : api.toJson()).statusCode(api.status);
  }
}
