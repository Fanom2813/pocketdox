// Ported from: core/collection_validate.go
import '../tools/cast.dart';
import '../tools/dbutils/dbutils.dart';
import '../tools/dbx/dbx.dart' show QueryRows, hashExp, newExp;
import '../tools/search/search.dart' show FilterData;
import '../tools/validation/validation.dart' as validation;
import 'base.dart';
import 'collection_model.dart';
import 'collection_query.dart';
import 'db.dart';
import 'db_table.dart';
import 'errors.dart';
import 'event_request.dart';
import 'events.dart';
import 'field.dart';
import 'field_bool.dart';
import 'field_email.dart';
import 'field_password.dart';
import 'field_text.dart';
import 'record_field_resolver.dart';
import 'validators/validators.dart' as validators;
import 'view.dart';

final RegExp _collectionNameRegex = RegExp(r'^\w+$');
const List<String> _reservedAuthKeys = <String>['passwordConfirm', 'oldPassword'];

Future<void> onCollectionValidate(CollectionEvent e) async {
  final Collection c = e.collection!;
  Collection? original;
  if (!c.isNew()) {
    try {
      original = e.app.findCollectionById(toStringValue(c.lastSavedPK()));
    } on Exception catch (err) {
      throw AppError('failed to fetch old collection state: $err', err);
    }
  }
  await CollectionValidator(e.app, c, original).run();
  await e.next();
}

Never _fail(String code, String message, [Map<String, Object?> params = const <String, Object?>{}]) =>
    throw validation.ValidationError(code, message, params: params);

validation.ValidationErrors _at(Object key, Object error) =>
    validation.ValidationErrors(<String, Object?>{'$key': error});

class CollectionValidator {
  CollectionValidator(this.app, this.current, Collection? original)
    // load old/original collection
    : original = original ?? newCollection(current.type, '');

  final App app;

  /// The collection that is validated.
  final Collection current;
  final Collection original;

  Future<void> run() async {
    if (original.isNew()) current.updateGeneratedIdIfExists(app);

    // generate fields from the query (overwriting any explicit user defined fields)
    if (current.isView()) {
      try {
        current.fields = await app.createViewFields(current.viewQuery);
      } on Exception {
        current.fields = FieldsList(); // the query is checked below
      }
    }

    // validate base fields
    Object? baseErr;
    try {
      await _validateBase();
    } on Exception catch (e) {
      baseErr = e;
    }
    Object? optionsErr;
    try {
      await _validateOptions();
    } on Exception catch (e) {
      optionsErr = e;
    }
    final Object? err = validators.joinValidationErrors(baseErr, optionsErr);
    if (err != null) throw err;
  }

  Future<void> _validateBase() async {
    final bool isView = current.isView();

    validation.Field rule(String name, String? value, String? old, {bool write = false}) =>
        validation.Field(name, value, <validation.Rule>[
          if (write && isView) validation.nil,
          validation.By(checkRule),
          validation.By(ensureNoSystemRuleChange(old)),
        ]);

    await validation.validateAll(<validation.Field>[
      validation.Field('id', current.id, <validation.Rule>[
        validation.required,
        if (original.isNew()) ...<validation.Rule>[
          const validation.Length(1, 100),
          validation.Match(defaultIdRegex),
          validation.By(validators.uniqueId(app.concurrentDB(), current.tableName())),
        ] else
          validation.By(validators.equal(original.id)),
      ]),
      validation.Field('system', current.system, <validation.Rule>[validation.By(_ensureNoSystemFlagChange)]),
      validation.Field('type', current.type, <validation.Rule>[
        validation.required,
        const validation.In(<String>[collectionTypeBase, collectionTypeAuth, collectionTypeView]),
        validation.By(_ensureNoTypeChange),
      ]),
      validation.Field('name', current.name, <validation.Rule>[
        validation.required,
        const validation.Length(1, 255),
        const validation.By(checkForVia),
        validation.Match(_collectionNameRegex),
        validation.By(_ensureNoSystemNameChange),
        validation.By(_checkUniqueName),
      ]),
      validation.Field('fields', current.fields, <validation.Rule>[
        validation.By(_checkFieldDuplicates),
        validation.By(_checkMinFields),
        if (!isView) ...<validation.Rule>[
          validation.By(_ensureNoSystemFieldsChange),
          validation.By(_ensureNoFieldsTypeChange),
        ],
        if (current.isAuth()) validation.By(_checkReservedAuthKeys),
        validation.By(_checkFieldValidators),
      ]),
      rule('listRule', current.listRule, original.listRule),
      rule('viewRule', current.viewRule, original.viewRule),
      rule('createRule', current.createRule, original.createRule, write: true),
      rule('updateRule', current.updateRule, original.updateRule, write: true),
      rule('deleteRule', current.deleteRule, original.deleteRule, write: true),
      validation.Field('indexes', current.indexes, <validation.Rule>[validation.By(_checkIndexes)]),
    ]);
  }

  Future<void> _validateOptions() async {
    if (current.isAuth()) {
      await current.validateAuthOptions(this);
    } else if (current.isView()) {
      await validation.validateAll(<validation.Field>[
        validation.Field('viewQuery', current.viewQuery, <validation.Rule>[
          validation.required,
          validation.By(_checkViewQuery),
        ]),
      ]);
    }
  }

  void _checkUniqueName(Object? value) {
    final String v = value! as String;

    // ensure unique collection name
    if (!app.isCollectionNameUnique(v, <String>[original.id])) {
      _fail('validation_collection_name_exists', 'Collection name must be unique (case insensitive).');
    }

    // ensure that the collection name doesn't collide with the id of any collection
    if (app.concurrentDB().exists(current.tableName(), hashExp(<String, Object?>{'id': v}))) {
      _fail('validation_collection_name_id_duplicate', 'The name must not match an existing collection id.');
    }

    // ensure that there is no existing internal table with the provided name
    if (original.name != v && // has changed
        app.isCollectionNameUnique(v) && // is not a collection (in case it was presaved)
        app.hasTable(v)) {
      _fail('validation_collection_name_invalid', "The name shouldn't match with an existing internal table.");
    }
  }

  void _ensureNoSystemNameChange(Object? v) {
    if (!original.isNew() && original.system && v != original.name) {
      _fail('validation_collection_system_name_change', 'System collection name cannot be changed.');
    }
  }

  void _ensureNoSystemFlagChange(Object? v) {
    if (!original.isNew() && v != original.system) {
      _fail('validation_collection_system_flag_change', 'System collection state cannot be changed.');
    }
  }

  void _ensureNoTypeChange(Object? v) {
    if (!original.isNew() && v != original.type) {
      _fail('validation_collection_type_change', 'Collection type cannot be changed.');
    }
  }

  void _ensureNoFieldsTypeChange(Object? _) {
    final validation.ValidationErrors errs = validation.ValidationErrors();
    for (final (int i, Field field) in current.fields.indexed) {
      final Field? old = original.fields.getById(field.id);
      if (old != null && old.type() != field.type()) {
        errs['$i'] = const validation.ValidationError(
          'validation_field_type_change',
          'Field type cannot be changed.',
        );
      }
    }
    errs.throwIfNotEmpty();
  }

  void _checkFieldDuplicates(Object? _) {
    final Set<String> ids = <String>{};
    final Set<String> names = <String>{};
    for (final (int i, Field field) in current.fields.indexed) {
      if (!ids.add(field.id)) {
        throw _at(
          i,
          _at(
            'id',
            validation.ValidationError(
              'validation_duplicated_field_id',
              'Duplicated or invalid field id ${goQuote(field.id)}',
            ),
          ),
        );
      }
      // field names are used as db columns and should be case insensitive
      if (!names.add(field.name.toLowerCase())) {
        throw _at(
          i,
          _at(
            'name',
            validation.ValidationError(
              'validation_duplicated_field_name',
              'Duplicated or invalid field name {{.fieldName}}',
              params: <String, Object?>{'fieldName': field.name},
            ),
          ),
        );
      }
    }
  }

  Future<void> _checkFieldValidators(Object? _) async {
    final validation.ValidationErrors errs = validation.ValidationErrors();
    for (final (int i, Field field) in current.fields.indexed) {
      try {
        await field.validateSettings(app, current);
      } on Exception catch (e) {
        errs['$i'] = e;
      }
    }
    errs.throwIfNotEmpty();
  }

  Future<void> _checkViewQuery(Object? value) async {
    if (value is! String || value == '') return; // nothing to check
    try {
      await app.dryRunView(value, 10);
    } on Exception catch (e) {
      // restrict just as an extra precaution
      final String raw = '$e';
      _fail(
        'validation_invalid_view_query',
        'Invalid query - ${byteLength(raw) > 500 ? cutBytes(raw, 500) : raw}',
      );
    }
  }

  void _checkReservedAuthKeys(Object? _) {
    final validation.ValidationErrors errs = validation.ValidationErrors();
    for (final (int i, Field field) in current.fields.indexed) {
      if (_reservedAuthKeys.contains(field.name)) {
        errs['$i'] = _at(
          'name',
          const validation.ValidationError(
            'validation_reserved_field_name',
            'The field name is reserved and cannot be used.',
          ),
        );
      }
    }
    errs.throwIfNotEmpty();
  }

  void _checkMinFields(Object? _) {
    final FieldsList fields = current.fields;
    if (fields.isEmpty) throw validation.errRequired;

    // all collections must have an "id" PK field
    final Field? id = fields.getByName(fieldNameId);
    if (id is! TextField || !id.primaryKey) {
      _fail('validation_missing_primary_key', 'Missing or invalid "id" PK field.');
    }
    if (!current.isAuth()) return;

    void check<T extends Field>(String name, {required bool hidden}) {
      final Field? f = fields.getByName(name);
      if (f is! T) _fail('validation_missing_${name}_field', 'System "$name" field is required.');
      if (hidden && !(f.hidden && f.system)) throw _at(name, errMustBeSystemAndHidden);
      if (!f.system) throw _at(name, errMustBeSystem);
    }

    check<PasswordField>(fieldNamePassword, hidden: true);
    check<TextField>(fieldNameTokenKey, hidden: true);
    check<EmailField>(fieldNameEmail, hidden: false);
    check<BoolField>(fieldNameEmailVisibility, hidden: false);
    check<BoolField>(fieldNameVerified, hidden: false);
  }

  void _ensureNoSystemFieldsChange(Object? _) {
    if (original.isNew()) return; // not an update
    for (final Field old in original.fields) {
      if (old.system && current.fields.getById(old.id)?.name != old.name) {
        _fail('validation_system_field_change', 'System fields cannot be deleted or renamed.');
      }
    }
  }

  void checkFieldsForUniqueIndex(List<String> names) {
    for (final String name in names) {
      if (current.fields.getByName(name) == null) {
        _fail('validation_missing_field', 'Invalid or missing field {{.fieldName}}', <String, Object?>{
          'fieldName': name,
        });
      }
      if (findSingleColumnUniqueIndex(current.indexes, name) == null) {
        _fail(
          'validation_missing_unique_constraint',
          "The field {{.fieldName}} doesn't have a UNIQUE constraint.",
          <String, Object?>{'fieldName': name},
        );
      }
    }
  }

  void checkRule(Object? value) {
    if (value == null || value == '') return; // nothing to check
    if (value is! String) throw validators.errUnsupportedValueType;
    try {
      FilterData(value).buildExpr(RecordFieldResolver(app, current, RequestInfo(), true));
    } on Exception catch (e) {
      _fail('validation_invalid_rule', 'Invalid rule. Raw error: $e');
    }
  }

  validation.RuleFunc ensureNoSystemRuleChange(String? oldRule) => (Object? rule) {
    if (original.isNew() || !original.system) return; // not an update of a system collection
    if (rule != oldRule) {
      _fail('validation_collection_system_rule_change', 'System collection API rule cannot be changed.');
    }
  };

  void _checkIndexes(Object? _) {
    final List<String> indexes = current.indexes;
    if (current.isView() && indexes.isNotEmpty) {
      _fail('validation_indexes_not_supported', "View collections don't support indexes.");
    }

    final Set<String> names = <String>{};
    final Set<String> definitions = <String>{};
    for (final (int i, String raw) in indexes.indexed) {
      final Index parsed = parseIndex(raw)
        // always set a table name because it is ignored anyway in order to keep it in sync with the collection name
        ..tableName = 'validator';
      if (!parsed.isValid()) {
        throw _at(
          i,
          const validation.ValidationError('validation_invalid_index_expression', 'Invalid CREATE INDEX expression.'),
        );
      }
      if (!names.add(parsed.indexName.toLowerCase())) {
        throw _at(
          i,
          const validation.ValidationError('validation_duplicated_index_name', 'The index name already exists.'),
        );
      }

      // ensure that the index name is not used in another collection
      final QueryRows used = app
          .concurrentDB()
          .select(<String>['tbl_name'])
          .from(<String>['sqlite_master'])
          .andWhere(hashExp(<String, Object?>{'type': 'index'}))
          .andWhere(newExp('LOWER([[tbl_name]])!=LOWER({:oldName})', <String, Object?>{'oldName': original.name}))
          .andWhere(newExp('LOWER([[tbl_name]])!=LOWER({:newName})', <String, Object?>{'newName': current.name}))
          .andWhere(newExp('LOWER([[name]])=LOWER({:indexName})', <String, Object?>{'indexName': parsed.indexName}))
          .limit(1)
          .rows();
      if (used.isNotEmpty) {
        throw _at(
          i,
          validation.ValidationError(
            'validation_existing_index_name',
            'The index name is already used in {{.usedTableName}} collection.',
            params: <String, Object?>{'usedTableName': used.rows.first.first},
          ),
        );
      }

      // reset non-important identifiers
      parsed
        ..schemaName = 'validator'
        ..indexName = 'validator';
      if (!definitions.add(parsed.build())) {
        throw _at(
          i,
          const validation.ValidationError(
            'validation_duplicated_index_definition',
            'The index definition already exists.',
          ),
        );
      }

      // note: we don't check the index table name because it is always
      // overwritten by the syncRecordTableSchema to allow
      // easier partial modifications (eg. changing only the collection name).
    }

    if (!original.isNew()) _checkSystemUniqueIndexes(indexes);

    // check for required indexes
    //
    // note: this is in case the indexes were removed manually when creating/importing new auth collections
    // and technically it is not necessary because on app.save() the missing indexes will be reinserted by the system collection hook
    if (current.isAuth()) {
      for (final String name in const <String>[fieldNameTokenKey, fieldNameEmail]) {
        if (findSingleColumnUniqueIndex(indexes, name) == null) {
          _fail(
            'validation_missing_required_unique_index',
            'Missing required unique index for field "{{.fieldName}}".',
            <String, Object?>{'fieldName': name},
          );
        }
      }
    }
  }

  /// ensure that unique indexes on system fields are not changed or removed
  void _checkSystemUniqueIndexes(List<String> indexes) {
    // the parts that are important for the unique constraint (without the names, partial constraints, collate and sort)
    String constraintOf(Index index) => (index
          ..schemaName = ''
          ..indexName = 'validator'
          ..tableName = 'validator'
          ..where = ''
          ..optional = false
          ..columns = <IndexColumn>[for (final IndexColumn c in index.columns) IndexColumn(name: c.name)])
        .build();

    Set<String>? now;
    for (final String oldRaw in original.indexes) {
      final Index old = parseIndex(oldRaw);
      if (!old.unique) continue;
      final Set<String> columns = <String>{for (final IndexColumn c in old.columns) c.name.toLowerCase()};
      final Field? field = original.fields
          .where((Field f) => f.system && columns.contains(f.name.toLowerCase()))
          .firstOrNull;
      if (field == null) continue;

      now ??= <String>{for (final String raw in indexes) constraintOf(parseIndex(raw))};
      if (!now.contains(constraintOf(old))) {
        _fail(
          'validation_invalid_unique_system_field_index',
          'Unique index definition on system fields ({{.fieldName}}) is invalid or missing.',
          <String, Object?>{'fieldName': field.name},
        );
      }
    }
  }
}
