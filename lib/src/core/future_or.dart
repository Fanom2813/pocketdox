// Dart only: Go's `defer` for code that is synchronous when it can be.
import 'dart:async';

/// Runs [body] and then always [after], also when [body] fails.
/// It gives a Future only when [body] does.
FutureOr<void> withDefer(FutureOr<void> Function() body, void Function() after) {
  final FutureOr<void> r;
  try {
    r = body();
  } catch (_) {
    after();
    rethrow;
  }
  if (r is Future<void>) return r.whenComplete(after);
  after();
}
