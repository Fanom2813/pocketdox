// Ported from: core/field_relation.go
import 'dart:async';
import 'dart:math' as math;

import '../tools/cast.dart';
import '../tools/dbx/dbx.dart';
import '../tools/list/list.dart';
import '../tools/validation/validation.dart' as validation;
import 'base.dart';
import 'collection_model.dart';
import 'collection_query.dart';
import 'field.dart';
import 'field_select.dart';
import 'json_load.dart';
import 'record_model.dart';

const String fieldTypeRelation = 'relation';

/// RelationField defines "relation" type field for storing single or
/// multiple collection record references.
///
/// Requires the CollectionId option to be set.
///
/// If MaxSelect is not set or <= 1, then the field value is expected to be a single record id.
///
/// If MaxSelect is > 1, then the field value is expected to be a slice of record ids.
///
/// The respective zero record field value is either empty string (single) or empty string slice (multiple).
///
/// ---
///
/// The following additional setter keys are available:
///
/// - "fieldName+" - append one or more values to the existing record one. For example: record.set("categories+", ["new1", "new2"])
/// - "+fieldName" - prepend one or more values to the existing record one. For example: record.set("+categories", ["new1", "new2"])
/// - "fieldName-" - subtract one or more values from the existing record one. For example: record.set("categories-", "old1")
class RelationField extends StringsField {
  /// CollectionId is the id of the related collection.
  String collectionId = '';

  /// CascadeDelete indicates whether the root model should be deleted
  /// in case of delete of all linked relations.
  bool cascadeDelete = false;

  /// MinSelect indicates the min number of allowed relation records
  /// that could be linked to the main model.
  ///
  /// No min limit is applied if it is zero or negative value.
  int minSelect = 0;

  @override
  String type() => fieldTypeRelation;

  @override
  void loadOptions(JsonObject o) {
    super.loadOptions(o);
    collectionId = o.string('collectionId', collectionId);
    cascadeDelete = o.boolean('cascadeDelete', cascadeDelete);
    minSelect = o.integer('minSelect', minSelect);
    maxSelect = o.integer('maxSelect', maxSelect);
  }

  @override
  Map<String, Object?> options() => <String, Object?>{
    ...super.options(),
    'collectionId': collectionId,
    'cascadeDelete': cascadeDelete,
    'minSelect': minSelect,
    'maxSelect': maxSelect,
  };

  @override
  void validateValue(App app, Record record) {
    final List<String> ids = toUniqueStringSlice(record.getRaw(name));
    if (ids.isEmpty) {
      if (required) throw validation.errRequired;
      return; // nothing to check
    }
    if (minSelect > 0 && ids.length < minSelect) {
      throw validation.ValidationError(
        'validation_not_enough_values',
        'Select at least {{.minSelect}}',
        params: <String, Object?>{'minSelect': minSelect},
      );
    }
    final int max = math.max(maxSelect, 1);
    if (ids.length > max) {
      throw validation.ValidationError(
        'validation_too_many_values',
        'Select no more than {{.maxSelect}}',
        params: <String, Object?>{'maxSelect': max},
      );
    }

    // check if the related records exist
    // ---
    final Collection rel;
    try {
      rel = app.findCachedCollectionByNameOrId(collectionId);
    } on NoRowsException {
      throw const validation.ValidationError(
        'validation_missing_rel_collection',
        'Relation connection is missing or cannot be accessed',
      );
    }
    int total = 0;
    try {
      total = toInt(
        app
            .concurrentDB()
            .select(<String>['count(*)'])
            .from(<String>[rel.name])
            .andWhere(inExp('id', ids))
            .rows()
            .rows
            .first
            .first,
      );
    } on Exception {
      // the same as missing records
    }
    if (total != ids.length) {
      throw const validation.ValidationError(
        'validation_missing_rel_records',
        'Failed to find all relation records with the provided ids',
      );
    }
    // ---
  }

  @override
  FutureOr<void> validateSettings(App app, Collection collection) => validation.validateAll(<validation.Field>[
    ...commonSettingsRules(),
    validation.Field('collectionId', collectionId, <validation.Rule>[
      validation.required,
      validation.By(_checkCollectionId(app, collection)),
    ]),
    validation.Field('minSelect', minSelect, const <validation.Rule>[validation.Min(0)]),
    validation.Field('maxSelect', maxSelect, <validation.Rule>[
      validation.When(minSelect > 0, const <validation.Rule>[validation.required]),
      validation.Min(minSelect),
    ]),
  ]);

  void Function(Object? value) _checkCollectionId(App app, Collection collection) => (Object? value) {
    if (value is! String || value == '') return; // nothing to check

    if (!collection.isNew()) {
      final Field? old = app.findCachedCollectionByNameOrId(collection.id).fields.getById(id);
      // prevent collectionId change
      if (old is RelationField && old.collectionId != value) {
        throw const validation.ValidationError(
          'validation_field_relation_change',
          'The relation collection cannot be changed.',
        );
      }
    }

    Collection? rel;
    try {
      rel = app.findCachedCollectionByNameOrId(value);
    } on NoRowsException {
      // reported below
    }
    // validate collectionId
    if (rel == null || rel.id != value) {
      throw const validation.ValidationError(
        'validation_field_relation_missing_collection',
        "The relation collection doesn't exist.",
      );
    }
    // allow only views to have relations to other views
    // (see https://ganigeorgiev.com/pocketbase/issues/3000)
    if (!collection.isView() && rel.isView()) {
      throw const validation.ValidationError(
        'validation_relation_field_non_view_base_collection',
        'Only view collections are allowed to have relations to other views.',
      );
    }
  };
}
