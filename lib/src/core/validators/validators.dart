// Ported from: core/validators/validators.go

/// Some common custom PocketBase validators.
library;

import '../../tools/cast.dart';
import '../../tools/errors.dart';
import '../../tools/validation/errors.dart';

export 'db.dart';
export 'equal.dart';
export 'file.dart';
export 'string.dart';

const ValidationError errUnsupportedValueType = ValidationError(
  'validation_unsupported_value_type',
  'Invalid or unsupported value type.',
);

/// Attempts to join the provided [ValidationErrors] arguments.
///
/// If only one of the arguments is [ValidationErrors], it returns the first
/// non-empty one.
///
/// If both arguments are not [ValidationErrors] then it returns a combined
/// [JoinedException]. It is null when both are null.
Object? joinValidationErrors(Object? errA, Object? errB) {
  if (errA is ValidationErrors && errB is ValidationErrors) {
    final ValidationErrors result = ValidationErrors()
      ..merge(errA)
      ..merge(errB);
    if (result.isNotEmpty) return result;
  }
  if (errA is ValidationErrors && errA.isNotEmpty) return errA;
  if (errB is ValidationErrors && errB.isNotEmpty) return errB;
  return joinErrors(<Object?>[errA, errB]);
}

/// The first [max] bytes of a text.
String cutStr(String str, int max) =>
    byteLength(str) > max ? '${cutBytes(str, max)}...' : str;
