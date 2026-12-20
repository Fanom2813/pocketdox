// Dart only: what all records of one collection have in common. Go looks the
// fields up by name for every record value, here that work is done once.
import 'collection_model.dart';
import 'field.dart';
import 'record_model.dart';

/// A property of the exported JSON: a field, or one of the added properties when [index] is negative.
typedef ExportItem = ({String name, int index, bool hidden});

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
      if (f is RecordInterceptor) interceptors.add(f as RecordInterceptor);
      if (f is GetterFinder) getterFinders.add(f as GetterFinder);
      if (f is SetterFinder) setterFinders.add(f);
    }
    getters = <GetterFunc?>[
      for (final Field f in fields) f is GetterFinder ? (f as GetterFinder).findGetter(f.name) : null,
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
