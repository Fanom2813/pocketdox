// Dart only: what the core needs on top of tools/errors.dart.
import '../tools/errors.dart' show JoinedException, MessageException;

export '../tools/errors.dart' show JoinedException, MessageException;

typedef AppError = MessageException;
typedef JoinedError = JoinedException;

/// Joins the not null [errors]. One error stays as it is, so it keeps its type.
Object? joinErrors(List<Object?> errors) {
  final List<Object> list = errors.nonNulls.toList();
  return list.isEmpty ? null : (list.length == 1 ? list.first : JoinedException(list));
}

/// The first error of type [T] in the chain of [e] (Go's errors.As).
T? errorAs<T extends Object>(Object? e) {
  if (e is T) return e;
  if (e is MessageException) return errorAs<T>(e.cause);
  if (e is JoinedException) {
    for (final Object x in e.errors) {
      final T? found = errorAs<T>(x);
      if (found != null) return found;
    }
  }
  return null;
}
