// Ported from: core/fields_list.go
import 'dart:collection';
import 'dart:convert';

import 'db.dart';
import 'errors.dart';
import 'field.dart';
import 'field_autodate.dart';
import 'field_bool.dart';
import 'field_date.dart';
import 'field_editor.dart';
import 'field_email.dart';
import 'field_file.dart';
import 'field_geo_point.dart';
import 'field_json.dart';
import 'field_number.dart';
import 'field_password.dart';
import 'field_relation.dart';
import 'field_select.dart';
import 'field_text.dart';
import 'field_url.dart';

/// Fields holds all available collection fields.
final Map<String, Field Function()> fields = <String, Field Function()>{
  fieldTypeText: TextField.new,
  fieldTypeNumber: NumberField.new,
  fieldTypeBool: BoolField.new,
  fieldTypePassword: PasswordField.new,
  fieldTypeAutodate: AutodateField.new,
  fieldTypeDate: DateField.new,
  fieldTypeEmail: EmailField.new,
  fieldTypeURL: URLField.new,
  fieldTypeEditor: EditorField.new,
  fieldTypeGeoPoint: GeoPointField.new,
  fieldTypeJSON: JSONField.new,
  fieldTypeSelect: SelectField.new,
  fieldTypeRelation: RelationField.new,
  fieldTypeFile: FileField.new,
};

/// Creates a field from its JSON object, with the type from the "type" key.
Field fieldFromJson(Object? json) {
  if (json is! Map<String, Object?>) throw AppError('failed to unmarshal field type: expected an object');
  final Field Function()? factory = fields[json['type']];
  if (factory == null) throw AppError('missing or unknown field type in ${jsonEncode(json)}');
  try {
    return factory()..fromJson(json);
  } on AppError catch (e) {
    throw AppError('failed to unmarshal field: $e', e);
  }
}

/// FieldsList defines a Collection slice of fields.
class FieldsList extends ListBase<Field> {
  /// NewFieldsList creates a new FieldsList instance with the provided fields.
  FieldsList([Iterable<Field> fields = const <Field>[]]) {
    for (final Field f in fields) {
      _add(-1, f);
    }
  }

  /// Reads the JSON text or the decoded JSON list of fields.
  factory FieldsList.fromJson(Object? json) {
    final Object? data = json is String ? (json.isEmpty ? null : jsonDecode(json)) : json;
    if (data == null) return FieldsList();
    if (data is! List) throw AppError('failed to unmarshal FieldsList value: expected an array');
    return FieldsList(data.map(fieldFromJson));
  }

  final List<Field> _items = <Field>[];

  /// Counts the changes of this list, for [RecordShape].
  int version = 0;

  @override
  int get length => _items.length;

  @override
  set length(int v) {
    version++;
    _items.length = v;
  }

  @override
  Field operator [](int index) => _items[index];

  @override
  void operator []=(int index, Field value) {
    version++;
    _items[index] = value..attached = true;
  }

  /// Clone creates a deep clone of the current list.
  FieldsList clone() => FieldsList(_items.map((Field f) => fieldFromJson(f.toJson())));

  /// FieldNames returns a slice with the name of all list fields.
  List<String> fieldNames() => <String>[for (final Field f in _items) f.name];

  /// AsMap returns a map with all registered list field.
  /// The returned map is indexed with each field name.
  Map<String, Field> asFieldMap() => <String, Field>{for (final Field f in _items) f.name: f};

  /// GetById returns a single field by its id.
  Field? getById(String fieldId) {
    for (final Field f in _items) {
      if (f.id == fieldId) return f;
    }
    return null;
  }

  /// GetByName returns a single field by its name.
  Field? getByName(String fieldName) {
    for (final Field f in _items) {
      if (f.name == fieldName) return f;
    }
    return null;
  }

  /// RemoveById removes a single field by its id.
  ///
  /// This method does nothing if field with the specified id doesn't exist.
  void removeById(String fieldId) => _removeFirst((Field f) => f.id == fieldId);

  /// RemoveByName removes a single field by its name.
  ///
  /// This method does nothing if field with the specified name doesn't exist.
  void removeByName(String fieldName) => _removeFirst((Field f) => f.name == fieldName);

  void _removeFirst(bool Function(Field f) test) {
    final int i = _items.indexWhere(test);
    if (i < 0) return;
    version++;
    _items.removeAt(i);
  }

  /// Add adds one or more fields to the current list.
  ///
  /// By default this method will try to REPLACE existing fields with
  /// the new ones by their id or by their name if the new field doesn't have an explicit id.
  ///
  /// If no matching existing field is found, it will APPEND the field to the end of the list.
  ///
  /// In all cases, if any of the new fields don't have an explicit id it will auto generate a default one for them
  /// (the id value doesn't really matter and it is mostly used as a stable identifier in case of a field rename).
  @override
  void add(Field element) => _add(-1, element);

  @override
  void addAll(Iterable<Field> iterable) => iterable.toList().forEach(add);

  /// AddAt is the same as [add] but insert/move the fields at the specific position.
  ///
  /// If pos < 0, then this method acts the same as [add].
  ///
  /// If pos > FieldsList total items, then the specified fields are inserted/moved at the end of the list.
  void addAt(int pos, List<Field> fields) {
    final int total = length;
    for (int i = 0; i < fields.length; i++) {
      _add(pos < 0 ? -1 : (pos > total ? total : pos) + i, fields[i]);
    }
  }

  /// AddMarshaledJSON parses the provided raw json data and adds the
  /// found fields into the current list (following the same rule as the add method).
  ///
  /// The rawJSON argument could be one of:
  ///   - serialized array of field objects
  ///   - single field object.
  void addMarshaledJSON(String rawJSON) => addAll(_parse(rawJSON));

  /// AddMarshaledJSONAt is the same as [addMarshaledJSON] but insert/move the fields at the specific position.
  void addMarshaledJSONAt(int pos, String rawJSON) => addAt(pos, _parse(rawJSON));

  static FieldsList _parse(String rawJSON) {
    if (rawJSON.isEmpty) return FieldsList();
    try {
      final Object? data = jsonDecode(rawJSON);
      return FieldsList.fromJson(data is Map ? <Object?>[data] : data);
    } on Exception catch (e) {
      throw AppError(
        'failed to unmarshal the provided JSON - expects array of objects or just single object: $e',
        e,
      );
    }
  }

  void _add(int pos, Field newField) {
    version++;
    newField.attached = true;
    final bool replaceInPlace = pos < 0;
    int at = pos < 0 || pos > _items.length ? _items.length : pos;

    // set default id
    final bool replaceByName = newField.id == '';
    if (replaceByName) {
      final String baseId = newField.type() + crc32Checksum(newField.name);
      String newId = baseId;
      for (int i = 2; i < 1000 && getById(newId) != null; i++) {
        newId = '$baseId$i';
      }
      newField.id = newId;
    }

    // try to replace existing
    final int i = _items.indexWhere(
      replaceByName
          ? (Field f) => newField.name != '' && f.name == newField.name
          : (Field f) => f.id == newField.id,
    );
    if (i >= 0) {
      if (replaceByName) newField.id = _items[i].id; // reuse the original id
      if (replaceInPlace) {
        _items[i] = newField;
        return;
      }
      // remove the current one so that it is inserted at the new position
      _items.removeAt(i);
      if (at > _items.length) at = _items.length;
    }
    _items.insert(at, newField);
  }

  /// The fields with their type, as in the API and the database.
  List<Map<String, Object?>> toJson() => <Map<String, Object?>>[for (final Field f in _items) f.toJson()];

  /// String returns the string representation of the current list.
  @override
  String toString() => jsonEncode(toJson());
}
