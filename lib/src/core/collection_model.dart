// Ported from: core/collection_model.go
// Ported from: core/collection_model_base_options.go
// Ported from: core/collection_model_view_options.go
import 'dart:async';
import 'dart:convert';

import '../tools/cast.dart';
import '../tools/dbutils/dbutils.dart';
import '../tools/dbx/dbx.dart' show DbRow, hashExp;
import '../tools/hook/hook.dart';
import '../tools/security/security.dart';
import '../tools/types/types.dart';
import 'app_hooks.dart';
import 'base.dart';
import 'collection_model_auth_options.dart';
import 'collection_query.dart';
import 'collection_record_table_sync.dart';
import 'collection_validate.dart';
import 'db.dart';
import 'db_model.dart';
import 'db_table.dart';
import 'db_tx.dart';
import 'errors.dart';
import 'events.dart';
import 'field.dart';
import 'field_bool.dart';
import 'field_email.dart';
import 'field_password.dart';
import 'field_relation.dart';
import 'field_text.dart';
import 'fields_list.dart';
import 'hook_bridge.dart';
import 'json_load.dart';
import 'record_shape.dart';
import 'view.dart';

export 'collection_model_auth_options.dart';
export 'fields_list.dart';

const String collectionTypeBase = 'base';
const String collectionTypeAuth = 'auth';
const String collectionTypeView = 'view';

const String _systemHookIdCollection = '__pbCollectionSystemHook__';

const String defaultLowercaseRecordIdPattern = r'^[a-z0-9]+$';

void registerCollectionHooks(BaseApp app) {
  CollectionEvent? convert(ModelEvent me) {
    final Model? m = me.model;
    return m is! Collection
        ? null
        : (CollectionEvent()
            ..app = me.app
            ..type = me.type
            ..collection = m);
  }

  CollectionErrorEvent? convertError(ModelErrorEvent me) {
    final Model? m = me.model;
    return m is! Collection
        ? null
        : (CollectionErrorEvent()
            ..app = me.app
            ..type = me.type
            ..error = me.error
            ..collection = m);
  }

  void bridge(Hook<ModelEvent> model, Hook<CollectionEvent> Function(HookSet h) pick) => bridgeModelHook(
    model,
    _systemHookIdCollection,
    pick,
    convert,
    syncModelEventWithCollectionEvent,
    syncCollectionEventWithModelEvent,
  );
  void bridgeError(Hook<ModelErrorEvent> model, Hook<CollectionErrorEvent> Function(HookSet h) pick) =>
      bridgeModelHook(
        model,
        _systemHookIdCollection,
        pick,
        convertError,
        syncModelEventWithCollectionEvent,
        syncCollectionEventWithModelEvent,
      );

  final HookSet hooks = app.hooks;
  bridge(hooks.onModelValidate, (HookSet h) => h.onCollectionValidate);
  bridge(hooks.onModelCreate, (HookSet h) => h.onCollectionCreate);
  bridge(hooks.onModelCreateExecute, (HookSet h) => h.onCollectionCreateExecute);
  bridge(hooks.onModelAfterCreateSuccess, (HookSet h) => h.onCollectionAfterCreateSuccess);
  bridgeError(hooks.onModelAfterCreateError, (HookSet h) => h.onCollectionAfterCreateError);
  bridge(hooks.onModelUpdate, (HookSet h) => h.onCollectionUpdate);
  bridge(hooks.onModelUpdateExecute, (HookSet h) => h.onCollectionUpdateExecute);
  bridge(hooks.onModelAfterUpdateSuccess, (HookSet h) => h.onCollectionAfterUpdateSuccess);
  bridgeError(hooks.onModelAfterUpdateError, (HookSet h) => h.onCollectionAfterUpdateError);
  bridge(hooks.onModelDelete, (HookSet h) => h.onCollectionDelete);
  bridge(hooks.onModelDeleteExecute, (HookSet h) => h.onCollectionDeleteExecute);
  bridge(hooks.onModelAfterDeleteSuccess, (HookSet h) => h.onCollectionAfterDeleteSuccess);
  bridgeError(hooks.onModelAfterDeleteError, (HookSet h) => h.onCollectionAfterDeleteError);

  // --------------------------------------------------------------

  void on(Hook<CollectionEvent> hook, FutureOr<void> Function(CollectionEvent e) func, int priority) =>
      hook.bind(Handler<CollectionEvent>(id: _systemHookIdCollection, func: func, priority: priority));

  on(hooks.onCollectionValidate, onCollectionValidate, 99);
  on(hooks.onCollectionCreate, _onCollectionSave, -99);
  on(hooks.onCollectionUpdate, _onCollectionSave, -99);
  // execute as latest as possible, aka. closer to the db action to minimize the transactions lock time
  on(hooks.onCollectionCreateExecute, _onCollectionSaveExecute, 99);
  on(hooks.onCollectionUpdateExecute, _onCollectionSaveExecute, 99);
  on(hooks.onCollectionDeleteExecute, _onCollectionDeleteExecute, 99);

  // reload cache on failure
  // ---
  for (final Hook<CollectionErrorEvent> hook in <Hook<CollectionErrorEvent>>[
    hooks.onCollectionAfterCreateError,
    hooks.onCollectionAfterUpdateError,
    hooks.onCollectionAfterDeleteError,
  ]) {
    hook.bind(
      Handler<CollectionErrorEvent>(
        id: _systemHookIdCollection,
        priority: -99,
        func: (CollectionErrorEvent e) {
          _reloadCache(e.app, 'Failed to reload collections cache after collection change error');
          return e.next();
        },
      ),
    );
  }
  // ---

  hooks.onBootstrap.bind(
    Handler<BootstrapEvent>(
      id: _systemHookIdCollection,
      priority: 99, // execute as latest as possible
      func: (BootstrapEvent e) async {
        await e.next();
        try {
          e.app.reloadCachedCollections();
        } catch (err) {
          throw AppError('failed to load collections cache: $err', err);
        }
      },
    ),
  );
}

void _reloadCache(App app, String message) {
  try {
    app.reloadCachedCollections();
  } catch (err) {
    app.logger().warn(message, <Object?>['error', err]);
  }
}

/// Collection defines the table, fields and various options related to a set of records.
class Collection extends BaseModel with CollectionAuthOptions implements DBExporter, FilesManager, HookTagger {
  /// A blank collection. Use [newCollection], [newBaseCollection], [newAuthCollection] or [newViewCollection]
  /// for one with the default fields and options.
  Collection();

  /// Reads a collection from the decoded JSON, on top of the defaults of its type.
  factory Collection.fromJson(Map<String, Object?> json) => Collection()..load(json);

  /// Reads a row of the "_collections" table.
  factory Collection.fromRow(DbRow row) {
    final Collection c = Collection()
      ..id = toStringValue(row['id'])
      ..type = toStringValue(row['type'])
      ..name = toStringValue(row['name'])
      ..system = toBool(row['system'])
      ..listRule = row['listRule'] as String?
      ..viewRule = row['viewRule'] as String?
      ..createRule = row['createRule'] as String?
      ..updateRule = row['updateRule'] as String?
      ..deleteRule = row['deleteRule'] as String?
      ..fields = FieldsList.fromJson(toStringValue(row['fields']))
      ..indexes = parseJsonArray<String>(row['indexes'])
      ..created = DateTimeValue.parse(row['created'])
      ..updated = DateTimeValue.parse(row['updated']);
    final String options = toStringValue(row['options']);
    if (options != '') c._loadOptions(options);
    return c..postScan();
  }

  /// The cached layout of the records of this collection.
  RecordShape? shape;

  bool _disableIntegrityChecks = false;
  String _autogeneratedId = '';

  String? listRule;
  String? viewRule;
  String? createRule;
  String? updateRule;
  String? deleteRule;

  String name = '';
  String type = '';
  FieldsList fields = FieldsList();
  List<String> indexes = <String>[];
  DateTimeValue created = DateTimeValue.zero;
  DateTimeValue updated = DateTimeValue.zero;

  /// System prevents the collection rename, deletion and rules change.
  /// It is used primarily for internal purposes for collections like "_superusers", "_externalAuths", etc.
  bool system = false;

  /// CollectionViewOptions: the SELECT query of a "view" collection.
  String viewQuery = '';

  /// TableName returns the Collection model SQL table name.
  @override
  String tableName() => '_collections';

  @override
  List<String> hookTags() => <String>[name, id];

  /// BaseFilesPath returns the storage dir path used by the collection.
  @override
  String baseFilesPath() => id;

  /// IsBase checks if the current collection has "base" type.
  bool isBase() => type == collectionTypeBase;

  /// IsAuth checks if the current collection has "auth" type.
  bool isAuth() => type == collectionTypeAuth;

  /// IsView checks if the current collection has "view" type.
  bool isView() => type == collectionTypeView;

  /// IntegrityChecks toggles the current collection integrity checks (ex. checking references on delete).
  void integrityChecks(bool enable) => _disableIntegrityChecks = !enable;

  void _loadOptions(String raw) {
    final Object? v = jsonDecode(raw);
    if (v is! Map<String, Object?>) return;
    final JsonObject o = JsonObject(v);
    if (isView()) viewQuery = o.string('viewQuery', viewQuery);
    if (isAuth()) loadAuthOptions(o);
  }

  /// Loads the provided decoded JSON on top of the current values (Go's UnmarshalJSON).
  ///
  /// For new/"blank" Collection models it first applies the defaults of the type.
  void load(Map<String, Object?> json) {
    final JsonObject o = JsonObject(json);

    // initialize the default fields
    // (e.g. in case the collection was NOT created using the designated factories)
    if (isNew() && type == '') {
      type = switch (o.string('type', '')) {
        collectionTypeAuth => collectionTypeAuth,
        collectionTypeView => collectionTypeView,
        _ => collectionTypeBase,
      };
      name = o.string('name', '');
      id = o.string('id', '');
      _initDefaults();
    }

    id = o.string('id', id);
    listRule = o.nullableString('listRule', listRule);
    viewRule = o.nullableString('viewRule', viewRule);
    createRule = o.nullableString('createRule', createRule);
    updateRule = o.nullableString('updateRule', updateRule);
    deleteRule = o.nullableString('deleteRule', deleteRule);
    name = o.string('name', name);
    type = o.string('type', type);
    if (json.containsKey('fields')) fields = FieldsList.fromJson(json['fields']);
    indexes = o.strings('indexes', indexes);
    created = o.dateTime('created', created);
    updated = o.dateTime('updated', updated);
    system = o.boolean('system', system);
    viewQuery = o.string('viewQuery', viewQuery);
    loadAuthOptions(o);
  }

  /// A copy that shares the fields and options of this one.
  Collection shallowCopy() => Collection()
    ..id = id
    ..type = type
    ..name = name
    ..system = system
    ..listRule = listRule
    ..viewRule = viewRule
    ..createRule = createRule
    ..updateRule = updateRule
    ..deleteRule = deleteRule
    ..fields = fields
    ..indexes = indexes
    ..created = created
    ..updated = updated
    ..viewQuery = viewQuery
    ..shareAuthOptions(this);

  /// MarshalJSON implements the json.Marshaler interface.
  ///
  /// Note that non-type related fields are ignored from the serialization
  /// (ex. for "view" collections the "auth" fields are skipped).
  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'listRule': listRule,
    'viewRule': viewRule,
    'createRule': createRule,
    'updateRule': updateRule,
    'deleteRule': deleteRule,
    'name': name,
    'type': type,
    'fields': fields.toJson(),
    'indexes': indexes,
    'created': created.toString(),
    'updated': updated.toString(),
    'system': system,
    if (isView()) 'viewQuery': viewQuery,
    if (isAuth()) ...authOptionsJson(withSecrets: false),
  };

  /// String returns a string representation of the current collection.
  @override
  String toString() => encodeJsonStruct(toJson());

  /// DBExport prepares and exports the current collection data for db persistence.
  @override
  Map<String, Object?> dbExport(App app) => <String, Object?>{
    'id': id,
    'type': type,
    'listRule': listRule,
    'viewRule': viewRule,
    'createRule': createRule,
    'updateRule': updateRule,
    'deleteRule': deleteRule,
    'name': name,
    'fields': fields.toString(),
    'indexes': jsonEncode(indexes),
    'system': system,
    'created': created,
    'updated': updated,
    'options': switch (type) {
      collectionTypeView => jsonEncode(<String, Object?>{'viewQuery': viewQuery}),
      collectionTypeAuth => encodeJsonStruct(authOptionsJson(withSecrets: true)),
      _ => '{}',
    },
  };

  /// GetIndex returns s single Collection index expression by its name.
  String getIndex(String name) {
    final int i = _indexOf(name);
    return i < 0 ? '' : indexes[i];
  }

  int _indexOf(String name) =>
      indexes.indexWhere((String idx) => parseIndex(idx).indexName.toLowerCase() == name.toLowerCase());

  /// AddIndex adds a new index into the current collection.
  ///
  /// If the collection has an existing index matching the new name it will be replaced with the new one.
  void addIndex(String name, bool unique, String columnsExpr, [String optWhereExpr = '']) {
    removeIndex(name);
    indexes = <String>[
      ...indexes,
      'CREATE ${unique ? 'UNIQUE ' : ''}INDEX `$name` ON `${this.name}` ($columnsExpr)'
          '${optWhereExpr == '' ? '' : ' WHERE $optWhereExpr'}',
    ];
  }

  /// RemoveIndex removes a single index with the specified name from the current collection.
  void removeIndex(String name) {
    final int i = _indexOf(name);
    if (i >= 0) indexes = <String>[...indexes]..removeAt(i);
  }

  // save helpers
  // -------------------------------------------------------------------

  String _idChecksum() => 'pbc_${crc32Checksum('$type$name')}';

  void _initDefaultId() {
    if (id == '') {
      id = _idChecksum();
      _autogeneratedId = id;
    }
  }

  void updateGeneratedIdIfExists(App app) {
    if (!isNew() ||
        // the id was explicitly cleared
        id == '' ||
        // the id was manually set
        id != _autogeneratedId) {
      return;
    }

    // generate an up-to-date checksum
    final String base = _idChecksum();
    String newId = base;

    // add a number to the current id (if already exists)
    for (int i = 2; i < 1000; i++) {
      if (!app.concurrentDB().exists(tableName(), hashExp(<String, Object?>{'id': newId}))) break;
      newId = '$base$i';
    }

    // no change
    if (id == newId) return;

    // replace the old id in the index names (if any)
    indexes = <String>[
      for (final String idx in indexes)
        (() {
          final Index parsed = parseIndex(idx);
          if (!parsed.indexName.contains(id)) return idx;
          parsed.indexName = parsed.indexName.replaceAll(id, newId);
          return parsed.build();
        })(),
    ];

    // update model id
    id = newId;
  }

  void _initDefaults() {
    _initDefaultId();
    initDefaultFields();
    if (isAuth()) setDefaultAuthOptions();
  }

  void initDefaultFields() {
    switch (type) {
      case collectionTypeBase:
        _initIdField();
      case collectionTypeAuth:
        _initIdField();
        _initPasswordField();
        _initTokenKeyField();
        _initEmailField();
        _initEmailVisibilityField();
        _initVerifiedField();
      case collectionTypeView:
      // view fields are autogenerated
    }
  }

  void _initIdField() {
    final Field? field = fields.getByName(fieldNameId);
    if (field is! TextField) {
      // create default field and prepend it
      fields = FieldsList(<Field>[
        TextField()
          ..name = fieldNameId
          ..system = true
          ..primaryKey = true
          ..required = true
          ..min = 15
          ..max = 15
          ..pattern = defaultLowercaseRecordIdPattern
          ..autogeneratePattern = '[a-z0-9]{15}',
        ...fields,
      ]);
      return;
    }
    // enforce system defaults
    field
      ..system = true
      ..required = true
      ..primaryKey = true
      ..hidden = false;
    if (field.pattern == '') field.pattern = defaultLowercaseRecordIdPattern;
  }

  void _initPasswordField() {
    final Field? field = fields.getByName(fieldNamePassword);
    if (field is! PasswordField) {
      // load default field
      fields.add(
        PasswordField()
          ..name = fieldNamePassword
          ..system = true
          ..hidden = true
          ..required = true
          ..min = 8,
      );
      return;
    }
    // enforce system defaults
    field
      ..system = true
      ..hidden = true
      ..required = true;
  }

  void _initTokenKeyField() {
    final Field? field = fields.getByName(fieldNameTokenKey);
    if (field is! TextField) {
      // load default field
      fields.add(
        TextField()
          ..name = fieldNameTokenKey
          ..system = true
          ..hidden = true
          ..min = 30
          ..max = 60
          ..required = true
          ..autogeneratePattern = '[a-zA-Z0-9]{50}',
      );
    } else {
      // enforce system defaults
      field
        ..system = true
        ..hidden = true
        ..required = true;
    }

    // ensure that there is a unique index for the field
    if (findSingleColumnUniqueIndex(indexes, fieldNameTokenKey) == null) {
      indexes = <String>[
        ...indexes,
        'CREATE UNIQUE INDEX `${_fieldIndexName(fieldNameTokenKey)}` ON `$name` (`$fieldNameTokenKey`)',
      ];
    }
  }

  void _initEmailField() {
    final Field? field = fields.getByName(fieldNameEmail);
    if (field is! EmailField) {
      // load default field
      fields.add(
        EmailField()
          ..name = fieldNameEmail
          ..system = true
          ..required = true,
      );
    } else {
      // enforce system defaults
      field
        ..system = true
        ..hidden = false; // managed by the emailVisibility flag
    }

    // ensure that there is a unique index for the email field
    if (findSingleColumnUniqueIndex(indexes, fieldNameEmail) == null) {
      indexes = <String>[
        ...indexes,
        'CREATE UNIQUE INDEX `${_fieldIndexName(fieldNameEmail)}` ON `$name` (`$fieldNameEmail`)'
            " WHERE `$fieldNameEmail` != ''",
      ];
    }
  }

  void _initEmailVisibilityField() => _initSystemBoolField(fieldNameEmailVisibility);

  void _initVerifiedField() => _initSystemBoolField(fieldNameVerified);

  void _initSystemBoolField(String name) {
    final Field? field = fields.getByName(name);
    if (field is! BoolField) {
      // load default field
      fields.add(
        BoolField()
          ..name = name
          ..system = true,
      );
    } else {
      // enforce system defaults
      field.system = true;
    }
  }

  String _fieldIndexName(String field) {
    final String suffix = id != ''
        ? id
        : (name != '' ? name : pseudorandomStringWithAlphabet(10, defaultIdAlphabet));
    final String full = 'idx_${field}_$suffix';
    return full.length > 64 ? full.substring(0, 64) : full;
  }
}

/// NewCollection initializes and returns a new Collection model with the specified type and name.
///
/// It also loads the minimal default configuration for the collection
/// (eg. system fields, indexes, type specific options, etc.).
Collection newCollection(String type, String name, [String optId = '']) => switch (type) {
  collectionTypeAuth => newAuthCollection(name, optId),
  collectionTypeView => newViewCollection(name, optId),
  _ => newBaseCollection(name, optId),
};

Collection _new(String type, String name, String id) => Collection()
  ..type = type
  ..name = name
  ..id = id
  .._initDefaults();

/// NewBaseCollection initializes and returns a new "base" Collection model.
///
/// It also loads the minimal default configuration for the collection
/// (eg. system fields, indexes, type specific options, etc.).
Collection newBaseCollection(String name, [String optId = '']) => _new(collectionTypeBase, name, optId);

/// NewViewCollection initializes and returns a new "view" Collection model.
///
/// It also loads the minimal default configuration for the collection
/// (eg. system fields, indexes, type specific options, etc.).
Collection newViewCollection(String name, [String optId = '']) => _new(collectionTypeView, name, optId);

/// NewAuthCollection initializes and returns a new "auth" Collection model.
///
/// It also loads the minimal default configuration for the collection
/// (eg. system fields, indexes, type specific options, etc.).
Collection newAuthCollection(String name, [String optId = '']) => _new(collectionTypeAuth, name, optId);

// delete hook
// -------------------------------------------------------------------

Future<void> _onCollectionDeleteExecute(CollectionEvent e) async {
  final Collection collection = e.collection!;
  if (collection.system) throw AppError('[${collection.name}] system collections cannot be deleted');

  final App originalApp = e.app;
  try {
    if (!collection._disableIntegrityChecks) {
      // ensure that there aren't any existing references.
      // note: the select is outside of the transaction to prevent SQLITE_LOCKED error when mixing read&write in a single transaction
      final Map<Collection, List<RelationField>> references = e.app.findCollectionReferences(
        collection,
        <String>[collection.id],
      );
      if (references.isNotEmpty) {
        final String names = references.keys.map((Collection c) => c.name).join(', ');
        throw AppError('[${collection.name}] failed to delete due to existing relation references: $names');
      }
    }

    await e.app.runInTransaction((App txApp) async {
      e.app = txApp;

      // delete the related view or records table
      if (collection.isView()) {
        await txApp.deleteView(collection.name);
      } else {
        await txApp.deleteTable(collection.name);
      }

      if (!collection._disableIntegrityChecks) {
        // trigger views resave to check for dependencies
        try {
          await resaveViewsWithChangedFields(txApp, <String>[collection.id]);
        } catch (err) {
          throw AppError('[${collection.name}] failed to delete due to existing view dependency: $err', err);
        }
      }

      // delete
      await e.next();
    });
  } finally {
    e.app = originalApp;
    _reloadCache(e.app, 'Failed to reload collections cache');
  }
}

// save hook
// -------------------------------------------------------------------

FutureOr<void> _onCollectionSave(CollectionEvent e) {
  final Collection c = e.collection!;
  if (c.type == '') c.type = collectionTypeBase;

  final DateTimeValue now = nowDateTime();
  if (c.isNew()) {
    c
      .._initDefaultId()
      ..created = now;
  }
  c
    ..updated = now
    // recreate the fields list to ensure that all normalizations
    // like default field id are applied
    ..fields = FieldsList(c.fields)
    ..initDefaultFields()
    ..unsetMissingOAuth2MappedFields()
    ..updateGeneratedIdIfExists(e.app)
    // normalize indexes table name
    ..indexes = <String>[for (final String raw in c.indexes) _normalizeIndexTable(raw, c.name)];

  return e.next();
}

String _normalizeIndexTable(String raw, String tableName) {
  final Index parsed = parseIndex(raw);
  // no need to normalize
  if (parsed.tableName == tableName) return raw;
  parsed.tableName = tableName;
  final String normalized = parsed.build();
  // leave to the model validator to decide whether to return an error
  return normalized == '' ? raw : normalized;
}

Future<void> _onCollectionSaveExecute(CollectionEvent e) async {
  final Collection collection = e.collection!;
  final App originalApp = e.app;
  try {
    Collection? old;
    if (!collection.isNew()) {
      old = e.app.findCachedCollectionByNameOrId(collection.id);

      // invalidate previously issued auth tokens on auth rule change
      if (old.authRule != collection.authRule && (old.authRule ?? '') != (collection.authRule ?? '')) {
        collection.authToken.secret = randomString(50);
      }
    }

    await e.app.runInTransaction((App txApp) async {
      e.app = txApp;
      final bool isView = collection.isView();

      // ensures that the view collection shema is properly loaded
      if (isView) {
        // generate collection fields list from the query
        final FieldsList viewFields = await txApp.createViewFields(collection.viewQuery);

        // delete old renamed view
        if (old != null) await txApp.deleteView(old.name);

        // wrap view query if necessary
        final String query;
        try {
          query = await normalizeViewQueryId(txApp, collection.viewQuery);
        } on Exception catch (err) {
          throw AppError('failed to normalize view query id: $err', err);
        }

        // (re)create the view
        await txApp.saveView(collection.name, query);

        // updates newCollection.Fields based on the generated view table info and query
        collection.fields = viewFields;
      }

      // save the Collection model
      await e.next();

      // sync the changes with the related records table
      // note: don't wrap to allow propagating indexes validation.Errors
      if (!isView) await txApp.syncRecordTableSchema(collection, old);
    });

    // trigger an update for all views with changed fields as a result of the current collection save
    // (only log the error to allow users to adjust the problematic view queries from the UI)
    try {
      await resaveViewsWithChangedFields(originalApp, <String>[collection.id]);
    } catch (err) {
      originalApp.logger().warn(
        'Dependent view collection(s) may need to be updated after ${collection.name} collection change',
        <Object?>['error', err],
      );
    }
  } finally {
    e.app = originalApp;
    _reloadCache(originalApp, 'Failed to reload collections cache');
  }
}
