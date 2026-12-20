// Partial port of: plugins/migratecmd/templates.go (missing: the Go templates)
import 'dart:convert';

import '../../core/collection_model.dart';
import '../../core/errors.dart';
import '../../core/field.dart';
import '../../tools/types/types.dart';

// note: this usually should be configurable similar to the jsvm plugin,
// but for simplicity is static as users can easily change the
// reference path if they use custom dirs structure
const String _jsTypesDirective = '/// <reference path="../pb_data/types.d.ts" />\n';

String jsBlankTemplate() =>
    '${_jsTypesDirective}migrate((app) => {\n'
    '  // add up queries...\n'
    '}, (app) => {\n'
    '  // add down queries...\n'
    '})\n';

String jsSnapshotTemplate(List<Collection> collections) =>
    '${_jsTypesDirective}migrate((app) => {\n'
    '  const snapshot = ${_json(<Object?>[for (final Collection c in collections) _export(c)])};\n'
    '\n'
    '  return app.importCollections(snapshot, false);\n'
    '}, (app) => {\n'
    '  return null;\n'
    '})\n';

String _jsCreateTemplate(Collection c) =>
    '${_jsTypesDirective}migrate((app) => {\n'
    '  const collection = new Collection(${_json(_export(c))});\n'
    '\n'
    '  return app.save(collection);\n'
    '}, (app) => {\n'
    '  const collection = app.findCollectionByNameOrId(${jsonEncode(c.id)});\n'
    '\n'
    '  return app.delete(collection);\n'
    '})\n';

String _jsDeleteTemplate(Collection c) =>
    '${_jsTypesDirective}migrate((app) => {\n'
    '  const collection = app.findCollectionByNameOrId(${jsonEncode(c.id)});\n'
    '\n'
    '  return app.delete(collection);\n'
    '}, (app) => {\n'
    '  const collection = new Collection(${_json(_export(c))});\n'
    '\n'
    '  return app.save(collection);\n'
    '})\n';

/// The migration from [old] to [current]. Null when there is no change.
String? jsDiffTemplate(Collection? current, Collection? old) {
  if (current == null && old == null) {
    throw const AppError('the diff template require at least one of the collection to be non-nil');
  }
  if (current == null) return _jsDeleteTemplate(old!);
  if (old == null) return _jsCreateTemplate(current);

  final List<String> up = <String>[];
  final List<String> down = <String>[];
  const String varName = 'collection';
  final Map<String, Object?> newMap = _toMap(current);
  final Map<String, Object?> oldMap = _toMap(old);

  // non-fields
  // -----------------------------------------------------------------

  const List<String> exclude = <String>['fields', 'created', 'updated'];
  final Map<String, Object?> upDiff = _diffMaps(oldMap, newMap, exclude);
  if (upDiff.isNotEmpty) {
    final Map<String, Object?> downDiff = _diffMaps(newMap, oldMap, exclude);
    up
      ..add('// update collection data')
      ..add('unmarshal(${_json(upDiff)}, $varName)\n');
    down
      ..add('// update collection data')
      ..add('unmarshal(${_json(downDiff)}, $varName)\n');
  }

  // fields
  // -----------------------------------------------------------------

  final List<Field> oldFields = old.fields.toList();
  final List<Field> newFields = current.fields.toList();
  final List<String> oldRaw = <String>[for (final Object? f in oldMap['fields']! as List<Object?>) _json(f)];
  final List<String> newRaw = <String>[for (final Object? f in newMap['fields']! as List<Object?>) _json(f)];

  String add(int i, String raw) => '$varName.fields.addAt($i, new Field($raw))\n';
  String remove(Field f) => '$varName.fields.removeById(${jsonEncode(f.id)})\n';

  // deleted fields
  for (int i = 0; i < oldFields.length; i++) {
    if (current.fields.getById(oldFields[i].id) != null) continue; // exist
    up
      ..add('// remove field')
      ..add(remove(oldFields[i]));
    down
      ..add('// add field')
      ..add(add(i, oldRaw[i]));
  }

  // created fields
  for (int i = 0; i < newFields.length; i++) {
    if (old.fields.getById(newFields[i].id) != null) continue; // exist
    up
      ..add('// add field')
      ..add(add(i, newRaw[i]));
    down
      ..add('// remove field')
      ..add(remove(newFields[i]));
  }

  // modified fields
  // (note currently ignoring order-only changes as it comes with too many edge-cases)
  for (int i = 0; i < newFields.length; i++) {
    final int j = oldFields.indexWhere((Field f) => f.id == newFields[i].id);
    if (j < 0 || oldRaw[j] == newRaw[i]) continue; // new field or no change
    up
      ..add('// update field')
      ..add(add(i, newRaw[i]));
    down
      ..add('// update field')
      ..add(add(j, oldRaw[j]));
  }

  // -----------------------------------------------------------------

  if (up.isEmpty && down.isEmpty) return null;

  return '${_jsTypesDirective}migrate((app) => {\n'
      '  const collection = app.findCollectionByNameOrId(${jsonEncode(old.id)})\n'
      '\n'
      '  ${up.join('\n  ').trim()}\n'
      '\n'
      '  return app.save(collection)\n'
      '}, (app) => {\n'
      '  const collection = app.findCollectionByNameOrId(${jsonEncode(current.id)})\n'
      '\n'
      '  ${down.join('\n  ').trim()}\n'
      '\n'
      '  return app.save(collection)\n'
      '})\n';
}

/// The JSON of [value], indented for its place in a template.
String _json(Object? value) =>
    const JsonEncoder.withIndent('  ').convert(goJsonValue(value)).replaceAll('\n', '\n  ');

Map<String, Object?> _toMap(Collection c) => goJsonValue(c.toJson())! as Map<String, Object?>;

/// The collection without timestamp fields and OAuth2 configs.
Map<String, Object?> _export(Collection c) {
  final Map<String, Object?> data = _toMap(c)
    ..remove('created')
    ..remove('updated');
  if (data['oauth2'] case final Map<String, Object?> oauth2) oauth2.remove('providers');
  return data;
}

Map<String, Object?> _diffMaps(Map<String, Object?> old, Map<String, Object?> current, [List<String> exclude = const <String>[]]) {
  final Map<String, Object?> diff = <String, Object?>{};
  current.forEach((String k, Object? vNew) {
    if (exclude.contains(k)) return;
    final Object? vOld = old[k];
    if (!old.containsKey(k)) {
      diff[k] = vNew; // new field
    } else if (jsonEncode(vOld) != jsonEncode(vNew)) {
      // if both are maps add recursively only the changed fields
      if (vOld is Map<String, Object?> && vNew is Map<String, Object?>) {
        final Map<String, Object?> sub = _diffMaps(vOld, vNew);
        if (sub.isNotEmpty) diff[k] = sub;
      } else {
        diff[k] = vNew;
      }
    }
  });
  // unset missing fields
  for (final String k in old.keys) {
    if (!current.containsKey(k) && !exclude.contains(k)) diff[k] = null;
  }
  return diff;
}
