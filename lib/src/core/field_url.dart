// Ported from: core/field_url.go
import '../tools/cast.dart';
import '../tools/validation/is.dart' as is_;
import '../tools/validation/validation.dart' as validation;
import 'base.dart';
import 'field.dart';
import 'field_email.dart';
import 'record_model.dart';
import 'validators/validators.dart' as validators;

const String fieldTypeURL = 'url';

/// URLField defines "url" type field for storing a single URL string value.
///
/// The respective zero record field value is empty string.
class URLField extends Field with DomainOptions {
  @override
  String type() => fieldTypeURL;

  @override
  Object? prepareValue(Record record, Object? raw) => raw is String ? raw : toStringValue(raw);

  @override
  void validateValue(App app, Record record) {
    final Object? val = record.getRaw(name);
    if (val is! String) throw validators.errUnsupportedValueType;
    if (required) validation.required.validate(val);
    if (val == '') return; // nothing to check

    try {
      is_.url.validate(val);
    } on Exception {
      throw const validation.ValidationError('validation_invalid_url', 'Must be a valid url');
    }
    // extract host/domain
    if ((onlyDomains.isNotEmpty || exceptDomains.isNotEmpty) && !isDomainAllowed(_host(val))) {
      throw const validation.ValidationError('validation_url_domain_not_allowed', 'Url domain is not allowed');
    }
  }

  /// The host with the port, as it is written (Go's url.Host).
  static String _host(String url) {
    int start = url.indexOf('//');
    if (start < 0) return '';
    start += 2;
    int end = url.length;
    for (int i = start; i < end; i++) {
      final int c = url.codeUnitAt(i);
      if (c == 0x2F || c == 0x3F || c == 0x23) end = i; // / ? #
    }
    final String authority = url.substring(start, end);
    return authority.substring(authority.lastIndexOf('@') + 1);
  }
}
