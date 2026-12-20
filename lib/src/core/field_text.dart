// Ported from: core/field_text.go
import 'dart:async';

import '../tools/cast.dart';
import '../tools/dbx/dbx.dart';
import '../tools/security/security.dart';
import '../tools/validation/validation.dart' as validation;
import 'base.dart';
import 'collection_model.dart';
import 'db.dart';
import 'errors.dart';
import 'field.dart';
import 'json_load.dart';
import 'record_model.dart';
import 'regex.dart';
import 'validators/validators.dart' as validators;

const String fieldTypeText = 'text';

const String autogenerateModifier = ':autogenerate';

/// @todo consider exporting
const List<String> _forbiddenPKCharacters = <String>[
  '.', '/', r'\', '|', '"', "'", '`', //
  '<', '>', ':', '?', '*', '%', r'$',
  '\x00', '\t', '\n', '\r', ' ',
];

/// (see largestReservedPKLength)
const List<String> _caseInsensitiveReservedPKs = <String>[
  // reserved Windows files names
  'CON', 'PRN', 'AUX', 'NUL',
  'COM1', 'COM2', 'COM3', 'COM4', 'COM5', 'COM6', 'COM7', 'COM8', 'COM9',
  'LPT1', 'LPT2', 'LPT3', 'LPT4', 'LPT5', 'LPT6', 'LPT7', 'LPT8', 'LPT9',
];

const int _largestReservedPKLength = 4;

/// TextField defines "text" type field for storing any string value.
///
/// The respective zero record field value is empty string.
///
/// The following additional setter keys are available:
///
/// - "fieldName:autogenerate" - autogenerate field value if AutogeneratePattern is set. For example:
///
///	record.set("slug:autogenerate", "") // [random value]
///	record.set("slug:autogenerate", "abc-") // abc-[random value]
class TextField extends Field implements SetterFinder, RecordInterceptor {
  /// Min specifies the minimum required string characters.
  ///
  /// if zero value, no min limit is applied.
  int min = 0;

  /// Max specifies the maximum allowed string characters.
  ///
  /// If zero, a default limit of 5000 is applied.
  int max = 0;

  /// Pattern specifies an optional regex pattern to match against the field value.
  ///
  /// Leave it empty to skip the pattern check.
  String pattern = '';

  /// AutogeneratePattern specifies an optional regex pattern that could
  /// be used to generate random string from it and set it automatically
  /// on record create if no explicit value is set or when the `:autogenerate` modifier is used.
  ///
  /// Note: the generated value still needs to satisfy min, max, pattern (if set)
  String autogeneratePattern = '';

  /// PrimaryKey will mark the field as primary key.
  ///
  /// A single collection can have only 1 field marked as primary key.
  bool primaryKey = false;

  @override
  String type() => fieldTypeText;

  @override
  String columnType(App app) => primaryKey
      // note: the default is just a last resort fallback to avoid empty
      // string values in case the record was inserted with raw sql and
      // it is not actually used when operating with the db abstraction
      ? "TEXT PRIMARY KEY DEFAULT ('r'||lower(hex(randomblob(7)))) NOT NULL"
      : "TEXT DEFAULT '' NOT NULL";

  @override
  void loadOptions(JsonObject o) {
    super.loadOptions(o);
    min = o.integer('min', min);
    max = o.integer('max', max);
    pattern = o.string('pattern', pattern);
    autogeneratePattern = o.string('autogeneratePattern', autogeneratePattern);
    primaryKey = o.boolean('primaryKey', primaryKey);
  }

  @override
  Map<String, Object?> options() => <String, Object?>{
    ...super.options(),
    'min': min,
    'max': max,
    'pattern': pattern,
    'autogeneratePattern': autogeneratePattern,
    'primaryKey': primaryKey,
  };

  @override
  Object? prepareValue(Record record, Object? raw) => raw is String ? raw : toStringValue(raw);

  @override
  void validateValue(App app, Record record) {
    final Object? newVal = record.getRaw(name);
    if (newVal is! String) throw validators.errUnsupportedValueType;

    // disallow PK change
    if (primaryKey) {
      if (!record.isNew()) {
        final Object? oldVal = record.lastSavedPK();
        if (oldVal != newVal) {
          throw const validation.ValidationError(
            'validation_pk_change',
            'The record primary key cannot be changed.',
          );
        }
        // no need to further validate since the id can't be updated
        // and because the id could have been inserted manually by migration from another system
        // that may not comply with the user defined PocketBase validations
        if (oldVal != '') return;
      } else if (pattern != defaultLowercaseRecordIdPattern) {
        // this technically shouldn't be necessary but again to
        // minimize misuse of the Pattern validator that could cause
        // side-effects on some platforms check for duplicates in a case-insensitive manner
        //
        // (@todo eventually may get replaced in the future with a system unique constraint to avoid races or wrapping the request in a transaction)
        if (app.concurrentDB().exists(
          record.tableName(),
          newExp('id = {:id} COLLATE NOCASE', <String, Object?>{'id': newVal}),
        )) {
          throw const validation.ValidationError(
            'validation_pk_invalid',
            'The record primary key is invalid or already exists.',
          );
        }
      }
    }
    validatePlainValue(newVal);
  }

  /// ValidatePlainValue validates the provided string against the field options.
  void validatePlainValue(String value) {
    if (required || primaryKey) validation.required.validate(value);
    if (value == '') return; // nothing to check

    // note: casted to []rune to count multi-byte chars as one
    final int length = value.runes.length;

    if (min > 0 && length < min) {
      throw validation.ValidationError(
        'validation_min_text_constraint',
        'Must be at least {{.min}} character(s).',
        params: <String, Object?>{'min': min},
      );
    }

    final int limit = max == 0 ? 5000 : max;
    if (limit > 0 && length > limit) {
      throw validation.ValidationError(
        'validation_max_text_constraint',
        'Must be no more than {{.max}} character(s).',
        params: <String, Object?>{'max': limit},
      );
    }

    if (pattern != '' && !matchesRegex(pattern, value)) {
      throw const validation.ValidationError('validation_invalid_format', 'Invalid value format.');
    }

    // additional primary key checks to minimize eventual filesystem compatibility issues
    // because the primary key is often used as a file/directory name
    if (primaryKey && pattern != defaultLowercaseRecordIdPattern) {
      for (final String ch in _forbiddenPKCharacters) {
        if (value.contains(ch)) {
          throw validation.ValidationError(
            'validation_forbidden_pk_character',
            "'{{.ch}}' is not a valid primary key character.",
            params: <String, Object?>{'ch': ch},
          );
        }
      }
      if (_largestReservedPKLength >= length) {
        final String upper = value.toUpperCase();
        for (final String reserved in _caseInsensitiveReservedPKs) {
          if (upper == reserved) {
            throw validation.ValidationError(
              'validation_reserved_pk',
              "The primary key '{{.reserved}}' is reserved and cannot be used.",
              params: <String, Object?>{'reserved': reserved},
            );
          }
        }
      }
    }
  }

  @override
  FutureOr<void> validateSettings(App app, Collection collection) => validation.validateAll(<validation.Field>[
    validation.Field('id', id, const <validation.Rule>[validation.By(defaultFieldIdValidationRule)]),
    validation.Field('name', name, <validation.Rule>[
      const validation.By(defaultFieldNameValidationRule),
      validation.When(primaryKey, <validation.Rule>[
        const validation.In(<String>[idColumn]).error('The primary key must be named "id".'),
      ]),
    ]),
    validation.Field('help', help, const <validation.Rule>[validation.By(defaultFieldHelpValidationRule)]),
    validation.Field('primaryKey', primaryKey, <validation.Rule>[validation.By(_checkOtherFieldsForPK(collection))]),
    validation.Field('min', min, const <validation.Rule>[validation.Min(0), validation.Max(maxSafeJSONInt)]),
    validation.Field('max', max, <validation.Rule>[validation.Min(min), const validation.Max(maxSafeJSONInt)]),
    validation.Field('pattern', pattern, <validation.Rule>[
      validation.When(primaryKey, const <validation.Rule>[validation.required]),
      const validation.By(validators.isRegex),
    ]),
    validation.Field('hidden', hidden, <validation.Rule>[
      validation.When(primaryKey, const <validation.Rule>[validation.empty]),
    ]),
    validation.Field('required', required, <validation.Rule>[
      validation.When(primaryKey, const <validation.Rule>[validation.required]),
    ]),
    validation.Field('autogeneratePattern', autogeneratePattern, <validation.Rule>[
      const validation.By(validators.isRegex),
      validation.By(_checkAutogeneratePattern),
    ]),
  ]);

  void Function(Object? value) _checkOtherFieldsForPK(Collection collection) => (Object? value) {
    if (value != true) return; // not a pk
    if (collection.fields.where((Field f) => f is TextField && f.primaryKey).length > 1) {
      throw const validation.ValidationError(
        'validation_unsupported_composite_pk',
        'Composite PKs are not supported and the collection must have only 1 PK.',
      );
    }
  };

  void _checkAutogeneratePattern(Object? value) {
    if (value is! String || value == '') return; // nothing to check

    // run 10 tests to check for conflicts with the other field validators
    for (int i = 0; i < 10; i++) {
      final String generated;
      try {
        generated = randomStringByRegex(value);
      } on Exception catch (e) {
        throw validation.ValidationError('validation_invalid_autogenerate_pattern', '$e');
      }
      // loosely check whether the generated pattern satisfies the current field settings
      try {
        validatePlainValue(generated);
      } on Exception {
        throw validation.ValidationError(
          'validation_invalid_autogenerate_pattern_value',
          'The provided autogenerate pattern could produce invalid field values, ex.: "$generated"',
        );
      }
    }
  }

  @override
  FutureOr<void> intercept(App app, Record record, String actionName, FutureOr<void> Function() actionFunc) {
    // set autogenerated value if missing for new records
    if ((actionName == interceptorActionValidate || actionName == interceptorActionCreate) &&
        autogeneratePattern != '' &&
        record.isNew() &&
        _hasZeroValue(record)) {
      try {
        record.setRaw(name, randomStringByRegex(autogeneratePattern));
      } on Exception catch (e) {
        throw AppError('failed to autogenerate "$name" value: $e', e);
      }
    }
    return actionFunc();
  }

  bool _hasZeroValue(Record record) {
    final Object? v = record.getRaw(name);
    return v is! String || v == '';
  }

  @override
  SetterFunc? findSetter(String key) {
    if (key == name) return setValue;
    if (key != '$name$autogenerateModifier') return null;
    return (Record record, Object? raw) {
      String v = toStringValue(raw);
      if (autogeneratePattern != '') {
        try {
          v += randomStringByRegex(autogeneratePattern);
        } on Exception {
          // keep only the prefix
        }
      }
      record.setRaw(name, v);
    };
  }
}

/// Whether [value] has a match of [pattern]. A wrong pattern never matches.
bool matchesRegex(String pattern, String value) {
  try {
    return compileRegex(pattern).hasMatch(value);
  } on FormatException {
    return false;
  }
}
