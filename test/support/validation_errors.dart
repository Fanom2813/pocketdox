// Ported from: tests/validation_errors.go
import 'package:pocketdox/src/tools/validation/validation.dart';
import 'package:test/test.dart';

/// testValidationErrors checks whether the provided rawErrors are
/// instance of [ValidationErrors] and contains the expectedErrors keys.
void testValidationErrors(Object? rawErrors, List<String> expectedErrors) {
  ValidationErrors? errs;

  if (rawErrors != null) {
    if (rawErrors is! ValidationErrors) {
      fail('Failed to parse errors, expected to find ValidationErrors, got ${rawErrors.runtimeType}\n$rawErrors');
    }
    errs = rawErrors;
  }

  final ValidationErrors map = errs ?? ValidationErrors();

  if (map.length != expectedErrors.length) {
    fail('Expected error keys \n$expectedErrors\ngot\n${map.keys.toList()}\n$errs');
  }

  for (final String k in expectedErrors) {
    if (!map.containsKey(k)) {
      fail('Missing expected error key "$k" in $errs');
    }
  }
}
