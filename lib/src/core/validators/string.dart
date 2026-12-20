// Ported from: core/validators/string.go

import '../../tools/go_regexp.dart';
import '../../tools/netip.dart';
import '../../tools/validation/errors.dart';
import 'validators.dart';

/// Checks whether the validated value is a valid regular expression pattern.
///
/// Example: `Field('pattern', pattern, <Rule>[By(isRegex)])`
void isRegex(Object? value) {
  if (value is! String) throw errUnsupportedValueType;
  if (value.isEmpty) return; // nothing to check
  try {
    compileRegExp(value);
  } on RegExpSyntaxException catch (e) {
    throw ValidationError('validation_invalid_regex', e.toString());
  }
}

/// Checks whether the validated value is an individual IPv4/IPv6 or CIDR subnet.
void ipOrSubnet(Object? value) {
  if (value is! String) throw errUnsupportedValueType;
  if (value.isEmpty) return; // nothing to check
  if (Prefix.tryParse(value) == null &&
      parseAddr(value, allowZone: true) == null) {
    throw const ValidationError(
      'validation_invlaid_ip_or_subnet',
      'invalid IP or CIDR subnet',
    );
  }
}
