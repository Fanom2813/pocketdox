// Dart only: what all records of one collection have in common. Go looks the
// fields up by name for every record value, here that work is done once.
import 'dart:convert';

import 'package:dox_annotation/dox_annotation.dart' show JsonRun;

import 'collection_model.dart';
import 'field.dart';
import 'record_model.dart';

/// A property of the exported JSON: a field, or one of the added properties when [index] is negative.
typedef ExportItem = ({String name, int index, bool hidden});

/// The JSON of a record without changed visibility: the fixed parts, and the property that comes after each of them.
class RecordJson {
  RecordJson._(this.collectionId, this.collectionName, List<ExportItem> export, bool withExpand) {
    final StringBuffer text = StringBuffer('{');
    bool first = true;
    for (final ExportItem item in export) {
      if (item.hidden || item.index == RecordShape.exportExpand && !withExpand) continue;
      if (!first) text.write(',');
      first = false;
      text.write('${jsonEncode(item.name)}:');
      switch (item.index) {
        case RecordShape.exportCollectionId:
          text.write(jsonEncode(collectionId));
        case RecordShape.exportCollectionName:
          text.write(jsonEncode(collectionName));
        default:
          before.add(JsonRun(text.toString()));
          items.add(item);
          text.clear();
      }
    }
    text.write('}');
    end = JsonRun(text.toString());
  }

  final String collectionId;
  final String collectionName;
  final List<JsonRun> before = <JsonRun>[];
  final List<ExportItem> items = <ExportItem>[];
  late final JsonRun end;
}

class RecordShape {
  RecordShape._(Collection c)
    : _list = c.fields,
      _version = c.fields.version,
      _generation = Field.generation,
      isAuth = c.isAuth(),
      fields = List<Field>.of(c.fields, growable: false) {
    for (int i = 0; i < fields.length; i++) {
      final Field f = fields[i];
      indexes.putIfAbsent(f.name, () => i);
      if (f case final RecordInterceptor i) interceptors.add(i);
      if (f case final GetterFinder g) getterFinders.add(g);
      if (f is SetterFinder) setterFinders.add(f);
    }
    getters = <GetterFunc?>[
      for (final Field f in fields)
        if (f case final GetterFinder g) g.findGetter(f.name) else null,
    ];
    idIndex = indexes[fieldNameId] ?? -1;
    export = <ExportItem>[
      for (final MapEntry<String, int> e in indexes.entries)
        if (!isAuth || (e.key != fieldNamePassword && e.key != fieldNameTokenKey))
          (name: e.key, index: e.value, hidden: fields[e.value].hidden),
      (name: fieldNameCollectionId, index: exportCollectionId, hidden: false),
      (name: fieldNameCollectionName, index: exportCollectionName, hidden: false),
      (name: fieldNameExpand, index: exportExpand, hidden: false),
    ]..sort((ExportItem a, ExportItem b) => a.name.compareTo(b.name));
  }

  /// The up to date shape of [c].
  factory RecordShape.of(Collection c) {
    final RecordShape? s = c.shape;
    if (s != null &&
        identical(s._list, c.fields) &&
        s._version == s._list.version &&
        s._generation == Field.generation) {
      return s;
    }
    return c.shape = RecordShape._(c);
  }

  static const int exportCollectionId = -1;
  static const int exportCollectionName = -2;
  static const int exportExpand = -3;

  final FieldsList _list;
  final int _version;
  final int _generation;

  final bool isAuth;
  final List<Field> fields;

  /// The position of each field by its name.
  final Map<String, int> indexes = <String, int>{};

  final List<RecordInterceptor> interceptors = <RecordInterceptor>[];
  final List<GetterFinder> getterFinders = <GetterFinder>[];

  /// The fields that have setters for keys with a modifier.
  final List<Field> setterFinders = <Field>[];

  /// The custom getter of each field for its own name.
  late final List<GetterFunc?> getters;

  late final int idIndex;

  /// The exported properties, sorted by name.
  late final List<ExportItem> export;

  RecordJson? _json;
  RecordJson? _jsonWithExpand;

  /// The fixed parts of the JSON of the records of [c].
  RecordJson json(Collection c, {required bool withExpand}) {
    final RecordJson? known = withExpand ? _jsonWithExpand : _json;
    // (a rename does not change the shape)
    if (known != null && known.collectionName == c.name && known.collectionId == c.id) return known;
    final RecordJson made = RecordJson._(c.id, c.name, export, withExpand);
    return withExpand ? _jsonWithExpand = made : _json = made;
  }

  List<Object?>? _defaults;

  /// The values of a new record. The id has none.
  List<Object?> newValues(Record record) {
    final List<Object?> defaults = _defaults ??= <Object?>[
      for (final Field f in fields)
        if (f.name == fieldNameId) null else _frozen(f.prepareValue(record, null)),
    ];
    final List<Object?> values = List<Object?>.of(defaults, growable: false);
    for (int i = 0; i < values.length; i++) {
      // these have their own state for each record
      if (fields[i].type() == _typePassword) values[i] = fields[i].prepareValue(record, null);
    }
    return values;
  }

  static const String _typePassword = 'password';

  static Object? _frozen(Object? v) => v is List<String> ? List<String>.unmodifiable(v) : v;
}
