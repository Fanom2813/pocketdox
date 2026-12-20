// Ported from: core/field_email.go
import 'dart:async';

import '../tools/cast.dart';
import '../tools/validation/is.dart' as is_;
import '../tools/validation/validation.dart' as validation;
import 'base.dart';
import 'collection_model.dart';
import 'field.dart';
import 'json_load.dart';
import 'record_model.dart';
import 'validators/validators.dart' as validators;

const String fieldTypeEmail = 'email';

/// The options and settings rules that the email and url fields have in common.
mixin DomainOptions on Field {
  /// ExceptDomains will require the domain of the value to NOT be included in the listed ones.
  ///
  /// This validator can be set only if OnlyDomains is empty.
  List<String> exceptDomains = <String>[];

  /// OnlyDomains will require the domain of the value to be included in the listed ones.
  ///
  /// This validator can be set only if ExceptDomains is empty.
  List<String> onlyDomains = <String>[];

  @override
  void loadOptions(JsonObject o) {
    super.loadOptions(o);
    exceptDomains = o.strings('exceptDomains', exceptDomains);
    onlyDomains = o.strings('onlyDomains', onlyDomains);
  }

  @override
  Map<String, Object?> options() => <String, Object?>{
    ...super.options(),
    'exceptDomains': exceptDomains,
    'onlyDomains': onlyDomains,
  };

  /// Whether the options allow [domain].
  bool isDomainAllowed(String domain) =>
      (onlyDomains.isEmpty || onlyDomains.contains(domain)) && !exceptDomains.contains(domain);

  @override
  FutureOr<void> validateSettings(App app, Collection collection) {
    const List<validation.Rule> domains = <validation.Rule>[
      validation.Each(<validation.Rule>[is_.domain]),
    ];
    const List<validation.Rule> none = <validation.Rule>[validation.empty];
    return validation.validateAll(<validation.Field>[
      ...commonSettingsRules(),
      validation.Field('exceptDomains', exceptDomains, <validation.Rule>[
        validation.When(onlyDomains.isNotEmpty, none, elseRules: domains),
      ]),
      validation.Field('onlyDomains', onlyDomains, <validation.Rule>[
        validation.When(exceptDomains.isNotEmpty, none, elseRules: domains),
      ]),
    ]);
  }
}

/// EmailField defines "email" type field for storing a single email string address.
///
/// The respective zero record field value is empty string.
class EmailField extends Field with DomainOptions {
  @override
  String type() => fieldTypeEmail;

  @override
  Object? prepareValue(Record record, Object? raw) => raw is String ? raw : toStringValue(raw);

  @override
  void validateValue(App app, Record record) {
    final Object? val = record.getRaw(name);
    if (val is! String) throw validators.errUnsupportedValueType;
    if (required) validation.required.validate(val);
    if (val == '') return; // nothing to check

    is_.emailFormat.validate(val);
    if (!isDomainAllowed(val.substring(val.lastIndexOf('@') + 1))) {
      throw const validation.ValidationError('validation_email_domain_not_allowed', 'Email domain is not allowed');
    }
  }
}
