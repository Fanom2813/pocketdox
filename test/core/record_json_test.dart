// Dart only: the JSON of a record in fixed parts (lib/src/core/record_shape.dart) is the one of its export.
import 'dart:convert';

import 'package:dox_core/dox_core.dart';
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/field.dart';
import 'package:pocketdox/src/core/field_relation.dart';
import 'package:pocketdox/src/core/field_text.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:test/test.dart';

import '../support/test_app.dart';

void main() {
  late TestApp app;
  setUp(() async => app = await newTestApp());
  tearDown(() => app.cleanup());

  String fast(Object? v) => utf8.decode(JSON.bytes(v));

  /// The same data as maps, which have no fixed parts.
  Object? plain(Object? v) => switch (v) {
    final Record r => plain(r.publicExport()),
    final Map<String, Object?> m => <String, Object?>{for (final String k in m.keys.toList()..sort()) k: plain(m[k])},
    final List<Record> l => l.map(plain).toList(),
    _ => v,
  };
  void same(Record r, String reason) => expect(fast(r), fast(plain(r)), reason: reason);

  test('all records, as they are, changed and with expand', () async {
    int count = 0;
    for (final Collection c in app.findAllCollections()) {
      final List<Record> records = app.findAllRecords(c);
      final List<String> relations = <String>[
        for (final Field f in c.fields)
          if (f is RelationField) f.name,
      ];
      for (final Record r in records) {
        count++;
        same(r, c.name);
        await app.expandRecord(r, relations);
        same(r, '${c.name} expand');
        r.set('no_field', 'x');
        for (final Field f in c.fields) {
          if (f.type() == 'text' && f.name != 'id') r.set(f.name, 'changed " \\ \n é <&>');
        }
        same(r, '${c.name} changed');
        r.hide(<String>['id']);
        same(r, '${c.name} hidden');
        r.withCustomData(true);
        same(r, '${c.name} custom');
        for (final String k in <String>['a', 'zzz', 'Upper', 'collectionName', 'expand', 'title2']) {
          r.setRaw(k, <String, Object?>{'z': 1, 'b': k});
          same(r, '${c.name} custom $k');
        }
        r.hide(<String>['zzz', 'collectionId']);
        same(r, '${c.name} custom hidden');
      }
      same(newRecord(c), '${c.name} new');
    }
    expect(count, greaterThan(20));
  });

  test('a renamed collection and a new field', () {
    final Collection c = app.findCollectionByNameOrId('demo2');
    final Record r = app.findAllRecords(c).first;
    same(r, 'before');
    c.name = 'renamed';
    expect(fast(r), contains('"collectionName":"renamed"'));
    c.fields.add(TextField()..name = 'aaa');
    same(newRecord(c), 'field');
    c.fields.getByName('title')!.hidden = true;
    expect(fast(newRecord(c)), isNot(contains('"title"')));
  });

  test('findRecordsByIds with one, several, unknown and no ids', () {
    final List<String> ids = <String>[for (final Record r in app.findAllRecords('demo2')) r.id];
    expect(ids.length, greaterThan(2));
    List<String> find(List<String> x) => <String>[for (final Record r in app.findRecordsByIds('demo2', x)) r.id]..sort();
    expect(find(ids), <String>[...ids]..sort());
    expect(find(<String>[ids[1], 'missing', "x' OR 1=1"]), <String>[ids[1]]);
    expect(find(<String>[ids[0]]), <String>[ids[0]]);
    expect(find(<String>[]), isEmpty);
  });
}
