// Ported from: core/record_model.go
import 'dart:async';

import 'package:dox_annotation/dox_annotation.dart' show JsonRun, JsonWritable, JsonWriter;

import '../tools/cast.dart';
import '../tools/dbutils/dbutils.dart';
import '../tools/dbx/dbx.dart';
import '../tools/filesystem/filesystem.dart' as filesystem;
import '../tools/hook/hook.dart';
import '../tools/inflector/inflector.dart';
import '../tools/list/list.dart';
import '../tools/picker/pick.dart' show KeyJsonWriter;
import '../tools/types/types.dart';
import '../tools/validation/validation.dart' show ValidationError, ValidationErrors;
import 'base.dart';
import 'db_model.dart';
import 'errors.dart';
import 'events.dart';
import 'field.dart';
import 'field_file.dart';
import 'field_relation.dart';
import 'hook_bridge.dart';
import 'record_model_auth.dart';
import 'record_shape.dart';
import 'validators/validators.dart' as validators;

export 'record_model_auth.dart';

/// used as a workaround by some fields for persisting local state between various events
/// (for now is kept private and cannot be changed or cloned outside of the core package)
const String internalCustomFieldKeyPrefix = '@pbInternal';

const String _systemHookIdRecord = '__pbRecordSystemHook__';

void registerRecordHooks(BaseApp app) {
  RecordEvent? convert(ModelEvent me) {
    final Record? r = recordOfModelEvent(me);
    return r == null
        ? null
        : (RecordEvent()
            ..app = me.app
            ..type = me.type
            ..record = r);
  }

  RecordErrorEvent? convertError(ModelErrorEvent me) {
    final Record? r = recordOfModelEvent(me);
    return r == null
        ? null
        : (RecordErrorEvent()
            ..app = me.app
            ..type = me.type
            ..error = me.error
            ..record = r);
  }

  void bridge(Hook<ModelEvent> model, Hook<RecordEvent> Function(HookSet h) pick) => bridgeModelHook(
    model,
    _systemHookIdRecord,
    pick,
    convert,
    syncModelEventWithRecordEvent,
    syncRecordEventWithModelEvent,
  );
  void bridgeError(Hook<ModelErrorEvent> model, Hook<RecordErrorEvent> Function(HookSet h) pick) => bridgeModelHook(
    model,
    _systemHookIdRecord,
    pick,
    convertError,
    syncModelEventWithRecordEvent,
    syncRecordEventWithModelEvent,
  );

  final HookSet hooks = app.hooks;
  bridge(hooks.onModelValidate, (HookSet h) => h.onRecordValidate);
  bridge(hooks.onModelCreate, (HookSet h) => h.onRecordCreate);
  bridge(hooks.onModelCreateExecute, (HookSet h) => h.onRecordCreateExecute);
  bridge(hooks.onModelAfterCreateSuccess, (HookSet h) => h.onRecordAfterCreateSuccess);
  bridgeError(hooks.onModelAfterCreateError, (HookSet h) => h.onRecordAfterCreateError);
  bridge(hooks.onModelUpdate, (HookSet h) => h.onRecordUpdate);
  bridge(hooks.onModelUpdateExecute, (HookSet h) => h.onRecordUpdateExecute);
  bridge(hooks.onModelAfterUpdateSuccess, (HookSet h) => h.onRecordAfterUpdateSuccess);
  bridgeError(hooks.onModelAfterUpdateError, (HookSet h) => h.onRecordAfterUpdateError);
  bridge(hooks.onModelDelete, (HookSet h) => h.onRecordDelete);
  bridge(hooks.onModelDeleteExecute, (HookSet h) => h.onRecordDeleteExecute);
  bridge(hooks.onModelAfterDeleteSuccess, (HookSet h) => h.onRecordAfterDeleteSuccess);
  bridgeError(hooks.onModelAfterDeleteError, (HookSet h) => h.onRecordAfterDeleteError);

  // ---------------------------------------------------------------

  void intercept<E extends RecordEvent>(
    Hook<E> hook,
    String action, [
    FutureOr<void> Function(E e)? execute,
    int priority = -99,
  ]) => hook.bind(
    Handler<E>(
      id: _systemHookIdRecord,
      priority: priority,
      func: (E e) => e.record!.callFieldInterceptors(
        e.app,
        action,
        execute == null ? e.next : () => execute(e),
      ),
    ),
  );

  intercept(hooks.onRecordValidate, interceptorActionValidate, _onRecordValidate, 99);
  intercept(hooks.onRecordCreate, interceptorActionCreate);
  intercept(hooks.onRecordCreateExecute, interceptorActionCreateExecute, _onRecordSaveExecute, 99);
  intercept(hooks.onRecordAfterCreateSuccess, interceptorActionAfterCreate);
  intercept(hooks.onRecordAfterCreateError, interceptorActionAfterCreateError);
  intercept(hooks.onRecordUpdate, interceptorActionUpdate);
  intercept(hooks.onRecordUpdateExecute, interceptorActionUpdateExecute, _onRecordSaveExecute, 99);
  intercept(hooks.onRecordAfterUpdateSuccess, interceptorActionAfterUpdate);
  intercept(hooks.onRecordAfterUpdateError, interceptorActionAfterUpdateError);
  intercept(hooks.onRecordDelete, interceptorActionDelete, (RecordEvent e) {
    if (e.record!.collection().isView()) throw const AppError('view records cannot be deleted');
    return e.next();
  });
  intercept(hooks.onRecordDeleteExecute, interceptorActionDeleteExecute, _onRecordDeleteExecute, 99);
  intercept(hooks.onRecordAfterDeleteSuccess, interceptorActionAfterDelete);
  intercept(hooks.onRecordAfterDeleteError, interceptorActionAfterDeleteError);
}

// -------------------------------------------------------------------

/// Makes the records of raw database rows.
List<Record> newRecordsFromRows(Collection collection, QueryRows rows) {
  if (rows.isEmpty) return <Record>[];
  final RecordShape shape = RecordShape.of(collection);
  final List<Field> fields = shape.fields;
  final int total = fields.length;
  final List<int> columns = <int>[for (final Field f in fields) rows.indexes[f.name] ?? -1];
  return <Record>[
    for (final List<Object?> row in rows.rows)
      (() {
        // we load only the original data to avoid unnecessary copying the same data into the record.data store
        final Record record = Record._(collection, shape);
        final List<Object?> values = record._original = List<Object?>.filled(total, null);
        for (int i = 0; i < total; i++) {
          final int c = columns[i];
          values[i] = fields[i].scanValue(record, c < 0 ? null : row[c]);
        }
        if (shape.idIndex >= 0) record.id = toStringValue(values[shape.idIndex]);
        record.markAsNotNew();
        return record;
      })(),
  ];
}

// -------------------------------------------------------------------

/// NewRecord initializes a new empty Record model.
Record newRecord(Collection collection) => Record(collection);

/// A row of a collection.
class Record extends BaseModel implements DBExporter, HookTagger, FilesManager, JsonWritable {
  Record(Collection collection) : this._withDefaults(collection, RecordShape.of(collection));

  Record._withDefaults(this._collection, this._shape) {
    _original = _shape.newValues(this);
  }

  Record._(this._collection, this._shape);

  final Collection _collection;
  RecordShape _shape;

  /// The values from the database, in the order of the fields.
  late List<Object?> _original;

  /// The changed and the custom values.
  Map<String, Object?>? _data;
  Map<String, bool>? _visibility;
  Map<String, Object?>? _expand;

  bool _exportCustomData = false;
  bool _ignoreEmailVisibility = false;
  bool _ignoreUnchangedFields = false;

  /// The shape of the collection. It only changes when somebody changes the collection fields.
  RecordShape get _current {
    final RecordShape s = RecordShape.of(_collection);
    if (identical(s, _shape)) return s;
    _original = <Object?>[
      for (final Field f in s.fields)
        if (_shape.indexes[f.name] case final int i) _original[i] else null,
    ];
    return _shape = s;
  }

  /// Collection returns the Collection model associated with the current Record model.
  ///
  /// NB! The returned collection is only for read purposes and it shouldn't be modified
  /// because it could have unintended side-effects on other Record models from the same collection.
  Collection collection() => _collection;

  /// TableName returns the table name associated with the current Record model.
  @override
  String tableName() => _collection.name;

  /// PostScan essentially refreshes/updates the current Record original state
  /// as if the model was fetched from the databases for the first time.
  ///
  /// Or in other words, it means that original().fieldsData() will have
  /// the same values as record.fieldsData().
  @override
  void postScan() {
    if (id == '') throw const AppError('missing record primary key');
    super.postScan();
    _original = <Object?>[for (final Field f in _current.fields) getRaw(f.name)];
  }

  /// HookTags returns the hook tags associated with the current record.
  @override
  List<String> hookTags() => <String>[_collection.name, _collection.id];

  /// BaseFilesPath returns the storage dir path used by the record.
  @override
  String baseFilesPath() {
    final String pk = toStringValue(lastSavedPK());
    return '${_collection.baseFilesPath()}/${pk == '' ? id : pk}';
  }

  /// Original returns a shallow copy of the current record model populated
  /// with its ORIGINAL db data state (aka. right after postScan())
  /// and everything else reset to the defaults.
  ///
  /// If record was created using newRecord() the original will be always
  /// a blank record (until postScan() is invoked).
  Record original() {
    final RecordShape s = _current;
    final Record r = Record._(_collection, s).._original = List<Object?>.of(_original, growable: false);
    final Object? oldId = s.idIndex < 0 ? null : _original[s.idIndex];
    if (oldId != null) {
      r
        ..id = toStringValue(oldId)
        ..markAsNotNew();
    }
    return r;
  }

  /// The original database value of a field, without making the whole [original] record.
  Object? originalRaw(String name) {
    final int? i = _current.indexes[name];
    return i == null ? null : _original[i];
  }

  /// Fresh returns a shallow copy of the current record model populated
  /// with its LATEST data state and everything else reset to the defaults
  /// (aka. no expand, no unknown fields and with default visibility flags).
  Record fresh() {
    final Record r = original();
    final Map<String, Object?>? data = _data;
    if (data != null) {
      for (final Field f in _shape.fields) {
        if (data.containsKey(f.name)) r.setRaw(f.name, data[f.name]);
      }
    }
    r.id = id;
    return r;
  }

  /// Clone returns a shallow copy of the current record model with all of
  /// its collection and unknown fields data, expand and flags copied.
  ///
  /// use [fresh] instead if you want a copy with only the latest
  /// collection fields data and everything else reset to the defaults.
  Record clone() {
    final Map<String, Object?>? data = _data;
    final Map<String, bool>? visibility = _visibility;
    final Map<String, Object?>? expand = _expand;
    return original()
      ..id = id
      .._exportCustomData = _exportCustomData
      .._ignoreEmailVisibility = _ignoreEmailVisibility
      .._ignoreUnchangedFields = _ignoreUnchangedFields
      .._visibility = visibility == null ? null : <String, bool>{...visibility}
      .._data = data == null ? null : <String, Object?>{...data}
      .._expand = expand == null ? null : <String, Object?>{...expand};
  }

  /// Expand returns a shallow copy of the current Record model expand data (if any).
  Map<String, Object?> expand() => <String, Object?>{...?_expand};

  /// Whether there is expand data, also when it is empty.
  bool get hasExpand => _expand != null;

  /// SetExpand replaces the current Record's expand with the provided expand arg data (shallow copied).
  void setExpand(Map<String, Object?>? expand) => _expand = <String, Object?>{...?expand};

  /// Sets one relation of the expand data.
  void putExpand(String name, Object value) => (_expand ??= <String, Object?>{})[name] = value;

  /// MergeExpand merges recursively the provided expand data into
  /// the current model's expand (if any).
  ///
  /// Note that if an expanded prop with the same key is a slice (old or new expand)
  /// then both old and new records will be merged into a new slice (aka. a :merge: [b,c] => [a,b,c]).
  /// Otherwise the "old" expanded record will be replace with the "new" one (aka. a :merge: aNew => aNew).
  void mergeExpand(Map<String, Object?> expand) {
    // nothing to merge
    if (expand.isEmpty) return;

    // no old expand
    final Map<String, Object?>? oldExpand = _expand;
    if (oldExpand == null) {
      _expand = <String, Object?>{...expand};
      return;
    }

    expand.forEach((String key, Object? value) {
      final List<Record>? oldList = _recordList(oldExpand[key]);
      if (oldList == null) {
        // missing or invalid old expand data -> assign directly the new
        // (no matter whether new is valid or not)
        oldExpand[key] = value;
        return;
      }
      final List<Record>? newList = _recordList(value);
      if (newList == null) return; // invalid new expand data -> skip

      final Map<String, Record> indexed = <String, Record>{for (final Record r in oldList) r.id: r};
      final List<Record> merged = <Record>[...oldList];
      for (final Record r in newList) {
        final Record? old = indexed[r.id];
        if (old == null) {
          merged.add(r); // missing new entry
        } else {
          // note: there is no need to update the list since old is a reference
          old.mergeExpand(r.expand());
        }
      }
      final bool isList = oldExpand[key] is List || value is List || merged.isEmpty;
      oldExpand[key] = isList ? merged : merged.first;
    });
  }

  static List<Record>? _recordList(Object? v) => switch (v) {
    final Record r => <Record>[r],
    final List<Record> l => l,
    _ => null,
  };

  /// The shape of the collection (a Dart addition, for the code that reads all fields with no map).
  RecordShape get currentShape => _current;

  /// [get] of the field at [i] of [currentShape] (a Dart addition).
  Object? getAt(int i) {
    final RecordShape s = _current;
    final GetterFunc? getter = s.getters[i];
    return getter == null ? getRaw(s.fields[i].name) : getter(this);
  }

  /// FieldsData returns a shallow copy ONLY of the collection's fields record's data.
  Map<String, Object?> fieldsData() => <String, Object?>{for (final Field f in _current.fields) f.name: get(f.name)};

  /// CustomData returns a shallow copy ONLY of the custom record fields data,
  /// aka. fields that are neither defined by the collection, nor special system ones.
  ///
  /// Note that custom fields prefixed with "@pbInternal" are always skipped.
  Map<String, Object?> customData() {
    final Map<String, int> known = _current.indexes;
    return <String, Object?>{
      if (_data case final Map<String, Object?> data)
        for (final MapEntry<String, Object?> e in data.entries)
          if (!known.containsKey(e.key) && !e.key.startsWith(internalCustomFieldKeyPrefix)) e.key: e.value,
    };
  }

  /// WithCustomData toggles the export/serialization of custom data fields
  /// (false by default).
  Record withCustomData(bool state) {
    _exportCustomData = state;
    return this;
  }

  /// IgnoreEmailVisibility toggles the flag to ignore the auth record email visibility check.
  Record ignoreEmailVisibility(bool state) {
    _ignoreEmailVisibility = state;
    return this;
  }

  /// IgnoreUnchangedFields toggles the flag to ignore the unchanged fields
  /// from the DB export for the UPDATE SQL query.
  ///
  /// This could be used if you want to save only the record fields that you've changed
  /// without overwrite other untouched fields in case of concurrent update.
  ///
  /// Note that the fields change comparison is based on the current fields against original()
  /// (aka. if you have performed save on the same Record instance multiple times you may have to refetch it,
  /// so that original() could reflect the last saved change).
  Record ignoreUnchangedFields(bool state) {
    _ignoreUnchangedFields = state;
    return this;
  }

  /// SetRaw sets the provided key-value data pair into the current Record
  /// model directly as it is WITHOUT NORMALIZATIONS.
  ///
  /// See also [set].
  void setRaw(String key, Object? value) {
    if (key == fieldNameId) id = toStringValue(value);
    (_data ??= <String, Object?>{})[key] = value;
  }

  /// SetIfFieldExists sets the provided key-value data pair into the current Record model
  /// ONLY if key is existing Collection field name/modifier.
  ///
  /// This method does nothing if key is not a known Collection field name/modifier.
  ///
  /// On success returns the matched Field, otherwise - null.
  ///
  /// To set any key-value, including custom/unknown fields, use the [set] method.
  Field? setIfFieldExists(String key, Object? value) {
    final RecordShape s = _current;
    final int? i = s.indexes[key];
    if (i != null) return s.fields[i]..setValue(this, value);

    for (final Field f in s.setterFinders) {
      final SetterFunc? setter = (f as SetterFinder).findSetter(key);
      if (setter != null) {
        setter(this, value);
        return f;
      }
    }
    return null;
  }

  /// Set sets the provided key-value data pair into the current Record model.
  ///
  /// If the record collection has field with name matching the provided "key",
  /// the value will be further normalized according to the field setter(s).
  void set(String key, Object? value) {
    if (key == fieldNameExpand) {
      // for backward-compatibility with earlier versions
      setExpand(toStringMap(value));
    } else if (setIfFieldExists(key, value) == null) {
      // custom key - set it without any transformations
      setRaw(key, value);
    }
  }

  Object? getRaw(String key) {
    if (key == fieldNameId) return id;
    final Map<String, Object?>? data = _data;
    if (data != null) {
      final Object? v = data[key];
      if (v != null || data.containsKey(key)) return v;
    }
    final int? i = _current.indexes[key];
    return i == null ? null : _original[i];
  }

  /// Get returns a normalized single record model data value for "key".
  Object? get(String key) {
    // for backward-compatibility with earlier versions
    if (key == fieldNameExpand) return expand();

    final RecordShape s = _current;
    final int? i = s.indexes[key];
    if (i != null) {
      final GetterFunc? getter = s.getters[i];
      return getter == null ? getRaw(key) : getter(this);
    }
    for (final GetterFinder f in s.getterFinders) {
      final GetterFunc? getter = f.findGetter(key);
      if (getter != null) return getter(this);
    }
    return getRaw(key);
  }

  /// Load bulk loads the provided data into the current Record model.
  void load(Map<String, Object?> data) => data.forEach(set);

  /// GetBool returns the data value for "key" as a bool.
  bool getBool(String key) => toBool(get(key));

  /// GetString returns the data value for "key" as a string.
  String getString(String key) => toStringValue(get(key));

  /// GetInt returns the data value for "key" as an int.
  int getInt(String key) => toInt(get(key));

  /// GetFloat returns the data value for "key" as a double.
  double getFloat(String key) => toDouble(get(key));

  /// GetDateTime returns the data value for "key" as a DateTime instance.
  DateTimeValue getDateTime(String key) => DateTimeValue.parse(get(key));

  /// GetGeoPoint returns the data value for "key" as a GeoPoint instance.
  GeoPoint getGeoPoint(String key) {
    try {
      return GeoPoint.parse(get(key));
    } on Exception {
      return GeoPoint();
    }
  }

  /// GetStringSlice returns the data value for "key" as a slice of non-zero unique strings.
  List<String> getStringSlice(String key) => toUniqueStringSlice(get(key));

  /// GetUnsavedFiles returns the uploaded files for the provided "file" field key,
  /// (aka. the current filesystem.File values) so that you can apply further
  /// validations or modifications (including changing the file name or content before persisting).
  ///
  /// Example:
  ///
  ///	for (final f in record.getUnsavedFiles("documents")) {
  ///	    f.name = "doc_" + f.name // add a prefix to each file name
  ///	}
  ///	app.save(record) // the applied changes will transparently reflect on the record value
  List<filesystem.File> getUnsavedFiles(String key) {
    final Object? v = get(key.endsWith(':unsaved') ? key : '$key:unsaved');
    return v is List<filesystem.File> ? v : <filesystem.File>[];
  }

  /// ExpandedOne retrieves a single relation Record from the already
  /// loaded expand data of the current model.
  ///
  /// If the requested expand relation is multiple, this method returns
  /// only first available Record from the expanded relation.
  ///
  /// Returns null if there is no such expand relation loaded.
  Record? expandedOne(String relField) => _recordList(_expand?[relField])?.firstOrNull;

  /// ExpandedAll retrieves a slice of relation Records from the already
  /// loaded expand data of the current model.
  ///
  /// If the requested expand relation is single, this method normalizes
  /// the return result and will wrap the single model as a slice.
  ///
  /// Returns null if there is no such expand relation loaded.
  List<Record>? expandedAll(String relField) => _recordList(_expand?[relField]);

  /// FindFileFieldByFile returns the first file type field for which
  /// any of the record's data contains the provided filename.
  FileField? findFileFieldByFile(String filename) {
    for (final Field f in _current.fields) {
      if (f is FileField && getStringSlice(f.name).contains(filename)) return f;
    }
    return null;
  }

  /// DBExport implements the [DBExporter] interface and returns a key-value
  /// map with the data to be persisted when saving the Record in the database.
  @override
  Map<String, Object?> dbExport(App app) {
    final List<Field> fields = _current.fields;
    if (isNew() || !_ignoreUnchangedFields) {
      return <String, Object?>{for (final Field f in fields) f.name: f.driverValue(this)};
    }

    // remove exported fields that haven't changed
    // (with exception of the id column)
    final Record old = original();
    final Map<String, Object?> result = <String, Object?>{};
    for (final Field f in fields) {
      final Object? v = f.driverValue(this);
      if (f.name == idColumn || v != f.driverValue(old)) result[f.name] = v;
    }
    return result;
  }

  /// Hide hides the specified fields from the public safe serialization of the record.
  Record hide(List<String> fieldNames) => _setVisibility(fieldNames, false);

  /// Unhide forces to unhide the specified fields from the public safe serialization
  /// of the record (even when the collection field itself is marked as hidden).
  Record unhide(List<String> fieldNames) => _setVisibility(fieldNames, true);

  Record _setVisibility(List<String> names, bool visible) {
    final Map<String, bool> map = _visibility ??= <String, bool>{};
    for (final String name in names) {
      map[name] = visible;
    }
    return this;
  }

  /// Whether a property of [RecordShape.export] is part of the exported data.
  bool _isExported(ExportItem item) {
    if (!(_visibility?[item.name] ?? !item.hidden)) return false;
    if (item.index == RecordShape.exportExpand) return _expand != null;
    return item.name != fieldNameEmail ||
        !_shape.isAuth ||
        _ignoreEmailVisibility ||
        getBool(fieldNameEmailVisibility);
  }

  Object? _exportValue(ExportItem item) => switch (item.index) {
    RecordShape.exportCollectionId => _collection.id,
    RecordShape.exportCollectionName => _collection.name,
    RecordShape.exportExpand => expand(),
    _ => get(item.name),
  };

  /// PublicExport exports only the record fields that are safe to be public.
  ///
  /// To export unknown data fields you need to set record.withCustomData(true).
  ///
  /// For auth records, to force the export of the email field you need to set
  /// record.ignoreEmailVisibility(true).
  Map<String, Object?> publicExport() {
    final RecordShape s = _current;
    final Map<String, Object?> result = <String, Object?>{};
    if (_exportCustomData) {
      customData().forEach((String k, Object? v) {
        if (_visibility?[k] ?? true) result[k] = v;
      });
      if (s.isAuth) {
        // always hide the password and tokenKey fields
        result
          ..remove(fieldNamePassword)
          ..remove(fieldNameTokenKey);
      }
    }
    for (final ExportItem item in s.export) {
      if (_isExported(item)) result[item.name] = _exportValue(item);
    }
    return result;
  }

  /// Only the data exported by [publicExport] will be serialized.
  Map<String, Object?> toJson() => publicExport();

  /// Writes the same as [publicExport], with sorted keys.
  @override
  void writeJson(JsonWriter writer) {
    final RecordShape s = _current;
    if (_exportCustomData) {
      s.isAuth ? writeJsonValue(writer, publicExport()) : _writeWithCustomData(writer, s);
      return;
    }
    // (the email of an auth record depends on the record)
    if (_visibility == null && !s.isAuth && writer is! KeyJsonWriter) {
      final RecordJson json = s.json(_collection, withExpand: _expand != null);
      final List<ExportItem> items = json.items;
      final bool plain = _data == null;
      for (int i = 0; i < items.length; i++) {
        writer.run(json.before[i]);
        final int at = items[i].index;
        writeJsonValue(
          writer,
          at == RecordShape.exportExpand
              ? _expand
              : plain && at != s.idIndex && s.getters[at] == null
              ? _original[at]
              : get(items[i].name),
        );
      }
      writer.run(json.end);
      return;
    }
    writer.startObject();
    for (final ExportItem item in s.export) {
      if (!_isExported(item)) continue;
      writer.key(item.name);
      writeJsonValue(writer, _exportValue(item));
    }
    writer.endObject();
  }

  /// The same as [publicExport] with sorted keys, with no map in between. Both lists of names are sorted.
  void _writeWithCustomData(JsonWriter writer, RecordShape s) {
    final Map<String, Object?> data = customData();
    final List<String> names = <String>[
      for (final String k in data.keys)
        if (_visibility?[k] ?? true) k,
    ];
    if (names.length > 1) names.sort();
    int at = 0;
    void custom() {
      writer.key(names[at]);
      writeJsonValue(writer, data[names[at++]]);
    }

    writer.startObject();
    for (final ExportItem item in s.export) {
      if (!_isExported(item)) continue;
      while (at < names.length && names[at].compareTo(item.name) < 0) {
        custom();
      }
      // (the own property is the one that counts)
      if (at < names.length && names[at] == item.name) at++;
      writer.key(item.name);
      writeJsonValue(writer, _exportValue(item));
    }
    while (at < names.length) {
      custom();
    }
    writer.endObject();
  }

  /// ReplaceModifiers returns a new map with applied modifier
  /// values based on the current record and the specified data.
  ///
  /// The resolved modifier keys will be removed.
  ///
  /// Multiple modifiers will be applied one after another,
  /// while reusing the previous base key value result (ex. 1; -5; +2 => -2).
  ///
  /// Shorter keys are applied first for a more consistent and reproducible behavior.
  ///
  /// Example usage:
  ///
  ///	final newData = record.replaceModifiers(data)
  ///	// record: {"field": 10}
  ///	// data:   {"field+": 5}
  ///	// result: {"field": 15}
  Map<String, Object?> replaceModifiers(Map<String, Object?> data) {
    if (data.isEmpty) return data;
    final Map<String, Object?> result = <String, Object?>{...data};
    final Record copy = fresh();

    // groups the keys by length, and keeps the order of the keys with the same length
    final Map<int, List<String>> byLength = <int, List<String>>{};
    for (final String k in data.keys) {
      (byLength[k.length] ??= <String>[]).add(k);
    }
    for (final int length in byLength.keys.toList()..sort()) {
      for (final String k in byLength[length]!) {
        final Field? field = copy.setIfFieldExists(k, data[k]);
        if (field != null) {
          // delete the original key in case it is with a modifer (ex. "items+")
          result.remove(k);
          // store the transformed value under the field name
          result[field.name] = copy.get(field.name);
        }
      }
    }
    return result;
  }

  /// Runs [actionFunc] inside of the interceptors of all fields.
  FutureOr<void> callFieldInterceptors(App app, String actionName, FutureOr<void> Function() actionFunc) {
    // the firing order of the fields doesn't matter
    final List<RecordInterceptor> list = _current.interceptors;
    FutureOr<void> run(int i) =>
        i < 0 ? actionFunc() : list[i].intercept(app, this, actionName, () => run(i - 1));
    return run(list.length - 1);
  }
}

/// Writes any record value like Go's json.Marshal with sorted keys.
void writeJsonValue(JsonWriter writer, Object? v) {
  switch (v) {
    case null:
      writer.value(null);
    case String():
      writer.string(v);
    case int():
      writer.integer(v);
    case bool():
      writer.boolean(v);
    case double():
      writer.value(jsonNumber(v));
    case JsonWritable():
      v.writeJson(writer);
    case List<String>() || List<int>():
      writer.value(v);
    case Map<String, Object?>():
      writer.startObject();
      for (final String k in v.keys.toList()..sort()) {
        writer.key(k);
        writeJsonValue(writer, v[k]);
      }
      writer.endObject();
    case List<JsonWritable>():
      writer.value(v);
    default:
      // rare, so it can take the longer way
      writer.run(JsonRun(encodeJson(v)));
  }
}

// -------------------------------------------------------------------

FutureOr<void> _onRecordValidate(RecordEvent e) {
  final Record record = e.record!;
  final ValidationErrors errs = ValidationErrors();
  List<Future<void>>? waiting;
  for (final Field f in record._current.fields) {
    try {
      final FutureOr<void> r = f.validateValue(e.app, record);
      if (r is Future<void>) {
        (waiting ??= <Future<void>>[]).add(
          r.onError<Exception>((Exception err, StackTrace _) => errs[f.name] = err),
        );
      }
    } on Exception catch (err) {
      errs[f.name] = err;
    }
  }
  FutureOr<void> finish() {
    errs.throwIfNotEmpty();
    return e.next();
  }

  return waiting == null ? finish() : Future.wait(waiting).then((_) => finish());
}

Future<void> _onRecordSaveExecute(RecordEvent e) async {
  final Record record = e.record!;
  final Collection collection = record.collection();

  if (collection.isAuth()) {
    if (!record.isNew()) {
      final Record last = e.app.findRecordById(collection, record.id);
      // ensure that the token key is regenerated on password change or email change
      if (last.tokenKey() == record.tokenKey() &&
          (last.get(fieldNamePassword) != record.get(fieldNamePassword) || last.email() != record.email())) {
        record.refreshTokenKey();
      }
    }

    // loosely cross-check that the auth record id is unique across all auth collections
    // to minimize impact of mistakes in API rules when multiple auth collections are used
    //
    // Difference: the cached collections are used, because Go reads and parses all of them on every save.
    for (final Collection c in e.app.cachedCollections?.list ?? e.app.findAllCollections()) {
      // skip current collection (sqlite will do the check for us)
      if (!c.isAuth() || c.id == collection.id) continue;
      bool exists = false;
      try {
        exists = e.app.concurrentDB().exists(c.name, hashExp(<String, Object?>{idColumn: record.id}));
      } on Exception {
        // the same as a missing record
      }
      if (exists) {
        throw ValidationErrors(<String, Object?>{
          fieldNameId: const ValidationError('validation_invalid_auth_id', 'Invalid or duplicated auth record id.'),
        });
      }
    }
  }

  try {
    await e.next();
  } on Exception catch (err, st) {
    Error.throwWithStackTrace(
      validators.normalizeUniqueIndexError(err, collection.name, collection.fields.fieldNames())!,
      st,
    );
  }
}

Future<void> _onRecordDeleteExecute(RecordEvent e) async {
  // fetch rel references (if any)
  //
  // note: the select is outside of the transaction to minimize
  // SQLITE_BUSY errors when mixing read&write in a single transaction
  final Map<Collection, List<RelationField>> refs = e.app.findCachedCollectionReferences(e.record!.collection());

  final App originalApp = e.app;
  try {
    await e.app.runInTransaction((App txApp) async {
      e.app = txApp;
      // delete the record before the relation references to ensure that there
      // will be no "A<->B" relations to prevent deadlock when calling DeleteRecord recursively
      await e.next();
      await _cascadeRecordDelete(txApp, e.record!, refs);
    });
  } finally {
    e.app = originalApp;
  }
}

/// cascadeRecordDelete triggers cascade deletion for the provided references.
///
/// NB! This method is expected to be called from inside of a transaction.
Future<void> _cascadeRecordDelete(App app, Record main, Map<Collection, List<RelationField>> refs) async {
  // Sort the refs keys to ensure that the cascade events firing order is always the same.
  // This is not necessary for the operation to function correctly but it helps having deterministic output during testing.
  final List<Collection> sorted = refs.keys.toList()
    ..sort((Collection a, Collection b) => a.name.compareTo(b.name));

  for (final Collection ref in sorted) {
    if (ref.isView()) continue; // skip view collections
    final String table = columnify(ref.name);
    for (final RelationField field in refs[ref]!) {
      final String column = '$table.${columnify(field.name)}';

      // fetch only the related ids because they will be queried anyway right
      // before delete to ensure that we are working with fresh record data
      final SelectQuery query = app.db().select(<String>['$table.id']).from(<String>[table]);
      if (field.isMultiple()) {
        query.andWhere(
          exists(
            newExp(
              'SELECT 1 FROM ${jsonEach(column)} {{__je__}} WHERE [[__je__.value]]={:jevalue}',
              <String, Object?>{'jevalue': main.id},
            ),
          ),
        );
      } else {
        query.andWhere(hashExp(<String, Object?>{column: main.id}));
      }
      if (ref.id == main.collection().id) {
        query.andWhere(not(hashExp(<String, Object?>{'$table.id': main.id})));
      }

      // trigger cascade for each batchSize rel items until there is none
      const int batchSize = 8000;
      query.limit(batchSize);
      while (true) {
        final List<String> ids = query.column<String>();
        if (ids.isEmpty) break;
        await _deleteRefRecords(app, main, ref, ids, field);
        if (ids.length < batchSize) break; // no more items
      }
    }
  }
}

/// deleteRefRecords checks if related records has to be deleted (if `cascadeDelete` is set)
/// OR
/// just unset the record id from any relation field values (if they are not required).
///
/// NB! This method is expected to be called from inside of a transaction.
Future<void> _deleteRefRecords(
  App app,
  Record main,
  Collection refCollection,
  List<String> refIds,
  RelationField field,
) async {
  for (final String refId in refIds) {
    final Record ref;
    try {
      ref = app.findRecordById(refCollection, refId);
    } on NoRowsException {
      continue; // already deleted
    }

    // unset the record id
    final List<String> ids = <String>[...ref.getStringSlice(field.name)]..remove(main.id);

    // cascade delete the reference
    // (only if there are no other active references in case of multiple select)
    if (field.cascadeDelete && ids.isEmpty) {
      await app.delete(ref);
      // no further actions are needed (the reference is deleted)
      continue;
    }

    if (field.required && ids.isEmpty) {
      throw AppError(
        'the record cannot be deleted because it is part of a required reference in record '
        '${ref.id} (${refCollection.name} collection)',
      );
    }

    // save the reference changes
    // (without validation because it is possible that another relation field to have a reference to a previous deleted record)
    ref.set(field.name, ids);
    await app.saveNoValidate(ref);
  }
}
