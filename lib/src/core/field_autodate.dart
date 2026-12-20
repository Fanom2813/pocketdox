// Ported from: core/field_autodate.go
import 'dart:async';

import '../tools/types/types.dart';
import '../tools/validation/validation.dart' as validation;
import 'base.dart';
import 'collection_model.dart';
import 'collection_query.dart';
import '../tools/dbx/dbx.dart' show NoRowsException;
import 'field.dart';
import 'json_load.dart';
import 'record_model.dart';
import 'validators/validators.dart' as validators;

const String fieldTypeAutodate = 'autodate';

/// used to keep track of the last set autodate value
const String _autodateLastKnownPrefix = '${internalCustomFieldKeyPrefix}_last_autodate_';

/// AutodateField defines an "autodate" type field, aka.
/// field which datetime value could be auto set on record create/update.
///
/// This field is usually used for defining timestamp fields like "created" and "updated".
///
/// Requires either both or at least one of the OnCreate or OnUpdate options to be set.
class AutodateField extends Field implements SetterFinder, RecordInterceptor {
  /// OnCreate auto sets the current datetime as field value on record create.
  bool onCreate = false;

  /// OnUpdate auto sets the current datetime as field value on record update.
  bool onUpdate = false;

  @override
  String type() => fieldTypeAutodate;

  // columnType note: sqlite doesn't allow adding new columns with non-constant defaults

  @override
  void loadOptions(JsonObject o) {
    onCreate = o.boolean('onCreate', onCreate);
    onUpdate = o.boolean('onUpdate', onUpdate);
  }

  @override
  Map<String, Object?> options() => <String, Object?>{'onCreate': onCreate, 'onUpdate': onUpdate};

  @override
  Object? prepareValue(Record record, Object? raw) => DateTimeValue.parse(raw);

  @override
  void validateValue(App app, Record record) {}

  @override
  FutureOr<void> validateSettings(App app, Collection collection) {
    bool oldOnCreate = onCreate;
    bool oldOnUpdate = onUpdate;
    try {
      final Field? old = app.findCollectionByNameOrId(collection.id).fields.getById(id);
      if (old is AutodateField) {
        oldOnCreate = old.onCreate;
        oldOnUpdate = old.onUpdate;
      }
    } on NoRowsException {
      // a new collection
    }

    const String message = 'either onCreate or onUpdate must be enabled';
    return validation.validateAll(<validation.Field>[
      validation.Field('id', id, const <validation.Rule>[validation.By(defaultFieldIdValidationRule)]),
      validation.Field('name', name, const <validation.Rule>[validation.By(defaultFieldNameValidationRule)]),
      validation.Field('onCreate', onCreate, <validation.Rule>[
        validation.When(system, <validation.Rule>[validation.By(validators.equal(oldOnCreate))]),
        validation.required.error(message).when(!onUpdate),
      ]),
      validation.Field('onUpdate', onUpdate, <validation.Rule>[
        validation.When(system, <validation.Rule>[validation.By(validators.equal(oldOnUpdate))]),
        validation.required.error(message).when(!onCreate),
      ]),
    ]);
  }

  // return noopSetter to disallow updating the value with record.set()
  @override
  void setValue(Record record, Object? raw) {}

  @override
  SetterFunc? findSetter(String key) => key == name ? setValue : null;

  @override
  FutureOr<void> intercept(App app, Record record, String actionName, FutureOr<void> Function() actionFunc) {
    final bool enabled;
    if (actionName == interceptorActionCreateExecute) {
      enabled = onCreate;
    } else if (actionName == interceptorActionUpdateExecute) {
      enabled = onUpdate;
    } else {
      return actionFunc();
    }

    // ignore if a date different from the old one was manually set with setRaw
    if (enabled && DateTimeValue.parse(record.getRaw(name)).equal(_lastKnownValue(record))) {
      final DateTimeValue now = nowDateTime();
      record
        ..setRaw(name, now)
        ..setRaw('$_autodateLastKnownPrefix$name', now); // eagerly set so that it can be renewed on resave after failure
    }

    void remember() => record.setRaw('$_autodateLastKnownPrefix$name', record.getRaw(name));
    final FutureOr<void> r = actionFunc();
    if (r is Future<void>) return r.then((_) => remember());
    remember();
  }

  DateTimeValue _lastKnownValue(Record record) {
    final Object? v = record.getRaw('$_autodateLastKnownPrefix$name');
    if (v is DateTimeValue && !v.isZero()) return v;
    return DateTimeValue.parse(record.originalRaw(name));
  }
}
