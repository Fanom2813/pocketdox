// Dart only: the counterpart of Go's database/sql/driver.Valuer.

/// A type that knows the plain value to store in the database.
abstract interface class Valuer {
  /// Returns a `null`, `String`, `num`, `bool` or `Uint8List`.
  Object? value();
}
