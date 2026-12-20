// Ported from: core/record_query_expand.go
import 'dart:async';

import '../tools/dbutils/dbutils.dart';
import '../tools/dbx/dbx.dart';
import '../tools/list/list.dart';
import 'base.dart';
import 'collection_model.dart';
import 'errors.dart';
import 'field.dart';
import 'field_relation.dart';
import 'record_field_resolver_runner.dart' show maxNestedRels;
import 'record_model.dart';
import 'record_query.dart';

/// ExpandFetchFunc defines the function that is used to fetch the expanded relation records.
/// It gives a Future when an enrich hook of the records waits (eg. one in JavaScript).
typedef ExpandFetchFunc = FutureOr<List<Record>> Function(RelationField relField, List<String> relIds);

final RegExp _indirectExpandRegexOld = RegExp(r'^(\w+)\((\w+)\)$');
final RegExp _indirectExpandRegex = RegExp(r'^(\w+)_via_(\w+)$');

extension AppExpand on BaseApp {
  /// ExpandRecord expands the relations of a single Record model.
  ///
  /// If optFetchFunc is not set, then a default function will be used
  /// that returns all relation records.
  ///
  /// Returns a map with the failed expand parameters and their errors.
  FutureOr<Map<String, Object>> expandRecord(Record record, List<String> expands, [ExpandFetchFunc? optFetchFunc]) =>
      expandRecords(<Record>[record], expands, optFetchFunc);

  /// ExpandRecords expands the relations of the provided Record models list.
  ///
  /// If optFetchFunc is not set, then a default function will be used
  /// that returns all relation records.
  ///
  /// Returns a map with the failed expand parameters and their errors.
  FutureOr<Map<String, Object>> expandRecords(List<Record> records, List<String> expands, [ExpandFetchFunc? optFetchFunc]) {
    final ExpandFetchFunc fetch =
        optFetchFunc ?? (RelationField f, List<String> ids) => findRecordsByIds(f.collectionId, ids);
    final Map<String, Object> failed = <String, Object>{};
    final List<String> paths = normalizeExpands(expands);

    // one path after the other: they can share a part ("a.b", "a.c")
    FutureOr<Map<String, Object>> from(int i) {
      for (; i < paths.length; i++) {
        final String path = paths[i];
        try {
          final FutureOr<void> r = _expandRecords(records, path, fetch, 1);
          if (r is Future<void>) {
            final int next = i + 1;
            return r
                .onError<Exception>((Exception e, _) => failed[path] = e)
                .then((_) => from(next));
          }
        } on Exception catch (e) {
          failed[path] = e;
        }
      }
      return failed;
    }

    return from(0);
  }

  // notes:
  //   - if fetchFunc is null, dbx.Expression will be used
  //   - all records are expected to be from the same collection
  //   - if maxNestedRels(6) is reached, the function returns nil ignoring the remaining expand path
  FutureOr<void> _expandRecords(List<Record> records, String expandPath, ExpandFetchFunc fetch, int level) {
    if (expandPath == '' || level > maxNestedRels || records.isEmpty) return null;

    final Collection main = records.first.collection();
    final int dot = expandPath.indexOf('.');
    final String name = dot < 0 ? expandPath : expandPath.substring(0, dot);

    Match? match;
    // @todo remove the old syntax support
    if (name.contains('(')) {
      match = _indirectExpandRegexOld.firstMatch(name);
      if (match != null) {
        logger().warn('Deprecated expand format', <Object?>[
          'current',
          match[0],
          'recommended',
          '${match[1]}_via_${match[2]}',
        ]);
      }
    } else {
      match = _indirectExpandRegex.firstMatch(name);
    }

    final RelationField relField;
    if (match != null) {
      relField = _loadBackRelations(records, main, name, match[1]!, match[2]!);
    } else {
      final Field? f = main.fields.getByName(name);
      if (f is! RelationField) {
        throw AppError('couldn\'t find relation field "$name" in collection "${main.name}"');
      }
      relField = f;
    }

    // extract the id of the relations to expand
    final List<List<String>> idsOf = <List<String>>[for (final Record r in records) r.getStringSlice(name)];
    final Set<String> relIds = <String>{for (final List<String> ids in idsOf) ...ids};

    // fetch rels
    FutureOr<void> use(List<Record> rels) {
      // expand nested fields
      if (dot >= 0) {
        final FutureOr<void> nested = _expandRecords(rels, expandPath.substring(dot + 1), fetch, level + 1);
        if (nested is Future<void>) return nested.then((_) => _assignRels(records, name, relField, idsOf, rels));
      }
      _assignRels(records, name, relField, idsOf, rels);
    }

    final FutureOr<List<Record>> rels = fetch(relField, relIds.toList());
    return rels is Future<List<Record>> ? rels.then(use) : use(rels);
  }

  void _assignRels(
    List<Record> records,
    String name,
    RelationField relField,
    List<List<String>> idsOf,
    List<Record> rels,
  ) {
    // reindex with the rel id
    final Map<String, Record> indexed = <String, Record>{for (final Record r in rels) r.id: r};

    for (int i = 0; i < records.length; i++) {
      final Record model = records[i];
      // init expand if not already
      // (this is done to ensure that the "expand" key will be returned in the response even if empty)
      if (!model.hasExpand) model.setExpand(null);

      final List<Record> valid = <Record>[for (final String id in idsOf[i]) ?indexed[id]];
      if (valid.isEmpty) continue; // no valid relations

      // normalize access to the previously expanded rel records (if any)
      for (final Record old in model.expandedAll(name) ?? const <Record>[]) {
        // merge expands
        for (final Record rel in valid) {
          if (rel.id == old.id) rel.mergeExpand(old.expand());
        }
      }

      // update the expanded data
      model.setExpand(<String, Object?>{...model.expand(), name: relField.isMultiple() ? valid : valid.first});
    }
  }

  /// Sets the ids of the records of [collectionName] that point to each of [records], under the key [name].
  RelationField _loadBackRelations(
    List<Record> records,
    Collection main,
    String name,
    String collectionName,
    String fieldName,
  ) {
    final Collection back;
    try {
      back = getCollectionByModelOrIdentifier(this, collectionName);
    } on NoRowsException {
      throw AppError('couldn\'t find back-related collection "$collectionName"');
    }
    final Field? f = back.fields.getByName(fieldName);
    if (f is! RelationField || f.collectionId != main.id) {
      throw AppError('couldn\'t find back-relation field "$fieldName" in collection "${back.name}"');
    }

    // add the related id(s) as a dynamic relation field value to
    // allow further expand checks at later stage in a more unified manner
    for (final Record r in records) {
      final Params params = <String, Object?>{'id': r.id};
      final List<String> ids = concurrentDB()
          .select(<String>['id'])
          .from(<String>[back.name])
          .andWhere(
            f.isMultiple()
                ? exists(newExp('SELECT 1 FROM ${jsonEach(f.name)} je WHERE je.value = {:id}', params))
                : newExp('[[${f.name}]] = {:id}', params),
          )
          .limit(1000) // the limit is arbitrary chosen and may change in the future
          .column<String>();
      if (ids.isNotEmpty) r.set(name, ids);
    }

    return RelationField()
      ..name = name
      // if the back-relation has a UNIQUE index then it can be a single record
      ..maxSelect = findSingleColumnUniqueIndex(back.indexes, f.name) != null ? 1 : 2147483647
      ..collectionId = back.id
      ..hidden = f.hidden;
  }
}

/// normalizeExpands normalizes expand strings and merges self containing paths
/// (eg. ["a.b.c", "a.b", "   test  ", "  ", "test"] -> ["a.b.c", "test"]).
List<String> normalizeExpands(List<String> paths) {
  // normalize paths
  final List<String> normalized = <String>[];
  for (String p in paths) {
    p = p.replaceAll(' ', ''); // replace spaces
    int start = 0;
    int end = p.length;
    while (start < end && p[start] == '.') {
      start++;
    }
    while (end > start && p[end - 1] == '.') {
      end--; // trim incomplete paths
    }
    if (end > start) normalized.add(p.substring(start, end));
  }
  // merge containing paths
  return toUniqueStringSlice(<String>[
    for (final String p in normalized)
      if (!normalized.any((String other) => other.startsWith('$p.'))) p,
  ]);
}
