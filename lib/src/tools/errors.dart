// Dart only: small counterparts of Go's errors.New and errors.Join.

/// A plain error with a message (Go's `errors.New`).
///
/// Declare it `const` to get a sentinel that can be compared with `==`.
class MessageException implements Exception {
  const MessageException(this.message, [this.cause]);

  final String message;

  /// The wrapped error, if any (Go's `%w`).
  final Object? cause;

  @override
  String toString() => message;
}

/// Several errors, one per line (Go's `errors.Join`).
class JoinedException implements Exception {
  const JoinedException(this.errors);

  final List<Object> errors;

  @override
  String toString() => errors.join('\n');
}

/// Joins the not null [errors]. Returns null when there are none.
JoinedException? joinErrors(List<Object?> errors) {
  final List<Object> found = errors.nonNulls.toList();
  return found.isEmpty ? null : JoinedException(found);
}
