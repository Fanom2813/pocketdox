// Ported from: core/validators/equal.go

import '../../tools/validation/errors.dart';
import '../../tools/validation/rules.dart' show RuleFunc;

/// Checks whether the validated value matches another one.
///
/// Note that empty/zero values are also compared (this differ from the other
/// rules).
///
/// Example: `Field('passwordConfirm', v, <Rule>[By(equal(password))])`
RuleFunc equal(Object? valueToCompare) => (Object? value) {
  if (value != valueToCompare) {
    throw const ValidationError(
      'validation_values_mismatch',
      "Values don't match.",
    );
  }
};
