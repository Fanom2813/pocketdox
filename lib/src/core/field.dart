// Ported from: core/field.go
import 'dart:async';
import 'dart:convert';

import '../tools/types/types.dart';
import '../tools/validation/validation.dart' as validation;
import 'base.dart';
import 'collection_model.dart';
import 'json_load.dart';
import 'record_model.dart';
import 'validators/validators.dart' as validators;

final RegExp _fieldNameRegex = RegExp(r'^\w+$');

/// maxSafeJSONInt is the max safe integer that JavaScript can hold.
const int maxSafeJSONInt = (1 << 53) - 1;

/// Commonly used field names.
const String fieldNameId = 'id';
const String fieldNameCollectionId = 'collectionId';
const String fieldNameCollectionName = 'collectionName';
const String fieldNameExpand = 'expand';
const String fieldNameEmail = 'email';
const String fieldNameEmailVisibility = 'emailVisibility';
const String fieldNameVerified = 'verified';
const String fieldNameTokenKey = 'tokenKey';
const String fieldNamePassword = 'password';

/// SystemDynamicFieldNames are special system fields that are usually
/// dynamically resolved and exported.
const List<String> systemDynamicFieldNames = <String>[
  fieldNameCollectionId,
  fieldNameCollectionName,
  fieldNameExpand,
];

/// Common RecordInterceptor action names.
const String interceptorActionValidate = 'validate';
const String interceptorActionDelete = 'delete';
const String interceptorActionDeleteExecute = 'deleteExecute';
const String interceptorActionAfterDelete = 'afterDelete';
const String interceptorActionAfterDeleteError = 'afterDeleteError';
const String interceptorActionCreate = 'create';
const String interceptorActionCreateExecute = 'createExecute';
const String interceptorActionAfterCreate = 'afterCreate';
const String interceptorActionAfterCreateError = 'afterCreateFailure';
const String interceptorActionUpdate = 'update';
const String interceptorActionUpdateExecute = 'updateExecute';
const String interceptorActionAfterUpdate = 'afterUpdate';
const String interceptorActionAfterUpdateError = 'afterUpdateError';

/// Common field errors.
const validation.ValidationError errUnknownField = validation.ValidationError(
  'validation_unknown_field',
  'Unknown or invalid field.',
);
const validation.ValidationError errInvalidFieldValue = validation.ValidationError(
  'validation_invalid_field_value',
  'Invalid field value.',
);
const validation.ValidationError errMustBeSystemAndHidden = validation.ValidationError(
  'validation_must_be_system_and_hidden',
  'The field must be marked as "System" and "Hidden".',
);
const validation.ValidationError errMustBeSystem = validation.ValidationError(
  'validation_must_be_system',
  'The field must be marked as "System".',
);

/// Field defines a common interface that all Collection fields should implement.
///
/// The getters and setters of Go's interface (GetName, SetName...) are the plain fields [id], [name], [system]
/// and [hidden].
abstract class Field {
  /// Counts the name and hidden changes of the fields that are part of a list, for [RecordShape].
  static int generation = 0;

  /// Whether the field is, or was, part of a [FieldsList].
  bool attached = false;

  /// Name (required) is the unique name of the field.
  String get name => _name;
  set name(String v) {
    _name = v;
    if (attached) generation++;
  }

  String _name = '';

  /// Id is the unique stable field identifier.
  ///
  /// It is automatically generated from the name when adding to a collection FieldsList.
  String id = '';

  /// System prevents the renaming and removal of the field.
  bool system = false;

  /// Hidden hides the field from the API response.
  bool get hidden => _hidden;
  set hidden(bool v) {
    _hidden = v;
    if (attached) generation++;
  }

  bool _hidden = false;

  /// Presentable hints the Dashboard UI to use the underlying
  /// field record value in the relation preview label.
  bool presentable = false;

  /// Help is an extra text explaining what the field is about.
  String help = '';

  /// Required will require the field value to be non-zero. Not used by [AutodateField].
  bool required = false;

  /// Type returns the unique type of the field.
  String type();

  /// ColumnType returns the DB column definition of the field.
  String columnType(App app) => "TEXT DEFAULT '' NOT NULL";

  /// PrepareValue returns a properly formatted field value based on the provided raw one.
  ///
  /// This method is also called on record construction to initialize its default field value.
  Object? prepareValue(Record record, Object? raw);

  /// Same as [prepareValue], for a value that comes straight from the database.
  Object? scanValue(Record record, Object? raw) => prepareValue(record, raw);

  /// The default setter of the field (the key is exactly the field name).
  void setValue(Record record, Object? raw) => record.setRaw(name, prepareValue(record, raw));

  /// DriverValue exports a single field value for persistence in the database.
  Object? driverValue(Record record) => toDriverValue(record.getRaw(name));

  /// ValidateValue validates the current record field value.
  FutureOr<void> validateValue(App app, Record record);

  /// ValidateSettings validates the current field settings of the provided collection.
  FutureOr<void> validateSettings(App app, Collection collection);

  /// The id, name and help rules, which are the same for most of the fields.
  List<validation.Field> commonSettingsRules() => <validation.Field>[
    validation.Field('id', id, const <validation.Rule>[validation.By(defaultFieldIdValidationRule)]),
    validation.Field('name', name, const <validation.Rule>[validation.By(defaultFieldNameValidationRule)]),
    validation.Field('help', help, const <validation.Rule>[validation.By(defaultFieldHelpValidationRule)]),
  ];

  /// Loads the properties from a decoded JSON object. Missing keys keep their value.
  void fromJson(Map<String, Object?> json) {
    final JsonObject o = JsonObject(json);
    name = o.string('name', name);
    id = o.string('id', id);
    system = o.boolean('system', system);
    hidden = o.boolean('hidden', hidden);
    presentable = o.boolean('presentable', presentable);
    loadOptions(o);
  }

  void loadOptions(JsonObject o) {
    help = o.string('help', help);
    required = o.boolean('required', required);
  }

  /// The type specific properties.
  Map<String, Object?> options() => <String, Object?>{'help': help, 'required': required};

  /// All properties with the field type, sorted by name.
  Map<String, Object?> toJson() {
    final Map<String, Object?> all = <String, Object?>{
      'hidden': hidden,
      'id': id,
      'name': name,
      'presentable': presentable,
      'system': system,
      'type': type(),
      ...options(),
    };
    return <String, Object?>{for (final String k in all.keys.toList()..sort()) k: all[k]};
  }
}

/// MaxBodySizeCalculator defines an optional field interface for
/// specifying the max size of a field value.
abstract interface class MaxBodySizeCalculator {
  /// CalculateMaxBodySize returns the approximate max body size of a field value.
  int calculateMaxBodySize();
}

typedef SetterFunc = void Function(Record record, Object? raw);
typedef GetterFunc = Object? Function(Record record);

/// SetterFinder defines a field interface for registering custom field value setters.
abstract interface class SetterFinder {
  /// FindSetter returns a single field value setter function
  /// by performing pattern-like field matching using the specified key.
  ///
  /// The key is usually just the field name but it could also
  /// contains "modifier" characters based on which you can perform custom set operations
  /// (ex. "users+" could be mapped to a function that will append new user to the existing field value).
  ///
  /// Return null if you want to fallback to the default field value setter.
  SetterFunc? findSetter(String key);
}

/// GetterFinder defines a field interface for registering custom field value getters.
abstract interface class GetterFinder {
  /// FindGetter returns a single field value getter function
  /// by performing pattern-like field matching using the specified key.
  ///
  /// Return null if you want to fallback to the default field value getter.
  GetterFunc? findGetter(String key);
}

/// MultiValuer defines a field interface that every multi-valued (eg. with MaxSelect) field has.
abstract interface class MultiValuer {
  /// IsMultiple checks whether the field is configured to support multiple or single values.
  bool isMultiple();
}

/// Whether [field] can have several values.
bool isMultipleField(Field? field) => switch (field) {
  final MultiValuer f => f.isMultiple(),
  _ => false,
};

/// RecordInterceptor defines a field interface for reacting to various
/// Record related operations (create, delete, validate, etc.).
abstract interface class RecordInterceptor {
  /// Intercept is invoked when a specific record action occurs
  /// allowing you to perform extra validations and normalization
  /// (ex. uploading or deleting files).
  ///
  /// Note that users must call actionFunc() manually if they want to
  /// execute the specific record action.
  FutureOr<void> intercept(App app, Record record, String actionName, FutureOr<void> Function() actionFunc);
}

/// The SQLite form of a prepared field value.
Object? toDriverValue(Object? v) => switch (v) {
  // (a bool as Go's DBExport gives it, the SQLite binding stores it as 1/0)
  null || String() || num() || bool() => v,
  Valuer() => v.value(),
  List<Object?>() || Map<Object?, Object?>() => encodeJson(v),
  _ => jsonEncode(v),
};

/// DefaultFieldHelpValidationRule performs base validation on a field help string.
void defaultFieldHelpValidationRule(Object? value) {
  if (value is! String) throw validators.errUnsupportedValueType;
  const validation.Length(1, 300).validate(value);
}

/// DefaultFieldIdValidationRule performs base validation on a field id value.
void defaultFieldIdValidationRule(Object? value) {
  if (value is! String) throw validators.errUnsupportedValueType;
  validation.required.validate(value);
  const validation.Length(1, 100).validate(value);
}

/// exclude special filter and system literals
const List<String> _excludeNames = <String>['null', 'true', 'false', '_rowid_', ...systemDynamicFieldNames];

/// DefaultFieldNameValidationRule performs base validation on a field name value.
void defaultFieldNameValidationRule(Object? value) {
  if (value is! String) throw validators.errUnsupportedValueType;
  validation.required.validate(value);
  const validation.Length(1, 100).validate(value);
  validation.Match(_fieldNameRegex).validate(value);
  const validation.NotIn(_excludeNames).validate(value);
  checkForVia(value);
}

void checkForVia(Object? value) {
  if (value is String && value.toLowerCase().contains('_via_')) {
    throw const validation.ValidationError('validation_found_via', 'The value cannot contain "_via_".');
  }
}
