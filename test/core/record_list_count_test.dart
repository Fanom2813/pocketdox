// Dart only: RecordFieldResolver.countQuery gives the same total as the query of PocketBase.
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/field.dart';
import 'package:pocketdox/src/core/field_bool.dart';
import 'package:pocketdox/src/core/field_relation.dart';
import 'package:pocketdox/src/core/field_text.dart';
import 'package:pocketdox/src/core/record_field_resolver.dart';
import 'package:pocketdox/src/tools/cast.dart';
import 'package:pocketdox/src/tools/dbx/dbx.dart';
import 'package:pocketdox/src/tools/search/filter.dart';
import 'package:test/test.dart';

import '../support/test_app.dart';

void main() {
  late TestApp app;
  late Collection posts;

  String id(String prefix, int i) => '$prefix$i'.padRight(15, 'x');

  setUpAll(() async {
    app = await newTestApp();
    Future<Collection> make(String name, List<Field> fields) async {
      final Collection c = newBaseCollection(name);
      c.fields.addAll(fields);
      await app.save(c);
      return c;
    }

    RelationField rel(String name, Collection to, int max) => RelationField()
      ..name = name
      ..collectionId = to.id
      ..maxSelect = max;

    final Collection perms = await make('c_perms', <Field>[TextField()..name = 'name', BoolField()..name = 'active']);
    final Collection orgs = await make('c_orgs', <Field>[TextField()..name = 'name']);
    final Collection users = await make('c_users', <Field>[
      TextField()..name = 'name',
      rel('org', orgs, 1),
      rel('perms', perms, 9),
    ]);
    posts = await make('c_posts', <Field>[TextField()..name = 'title', rel('author', users, 1)]);

    void insert(String table, Map<String, Object?> row) => app.db().insert(table, row).execute();
    for (int i = 0; i < 4; i++) {
      insert('c_perms', <String, Object?>{'id': id('p', i), 'name': i == 3 ? '' : 'n$i', 'active': i.isEven});
    }
    insert('c_orgs', <String, Object?>{'id': id('o', 0), 'name': 'test'});
    insert('c_orgs', <String, Object?>{'id': id('o', 1), 'name': 'other'});
    insert('c_orgs', <String, Object?>{'id': id('o', 2), 'name': ''});
    const List<String> lists = <String>['[]', '[0]', '[1]', '[0,2]', '[0,1]', '[1,3]', '[0,9]'];
    for (int i = 0; i < 21; i++) {
      insert('c_users', <String, Object?>{
        'id': id('u', i),
        'name': 'user${i % 3}',
        'org': i % 5 == 4 ? '' : id('o', i % 5), // o3 does not exist
        'perms': lists[i % 7].replaceAllMapped(RegExp(r'\d'), (Match m) => '"${id('p', int.parse(m[0]!))}"'),
      });
    }
    for (int i = 0; i < 300; i++) {
      // no author, and authors that do not exist
      insert('c_posts', <String, Object?>{'id': id('r', i), 'title': 't${i % 4}', 'author': i % 11 == 0 ? '' : id('u', i % 25)});
    }
  });
  tearDownAll(() => app.cleanup());

  /// The totals of the usual query and of [RecordFieldResolver.countQuery], and the SQL of the second one.
  (int, int?, String) totals(String rule) {
    final RecordFieldResolver r = RecordFieldResolver(app, posts, null, true);
    final SelectQuery q = app.recordQuery(posts);
    if (rule != '') q.andWhere(FilterData(rule).buildExpr(r));
    r.updateQuery(q);
    int run(SelectQuery q) => toInt(q.row()[0]);
    final SelectQuery? fast = r.countQuery(q, rule == '' ? null : rule);
    return (
      run(q.clone().distinct(false).select(<String>['COUNT(DISTINCT [[c_posts._rowid_]])'])),
      fast == null ? null : run(fast),
      fast?.build().$1 ?? '',
    );
  }

  for (final (String rule, String? part) in <(String, String?)>[
    ('', 'COUNT(*)'),
    ("title = 't1'", 'COUNT(*)'),
    ("author.name = 'user1'", ' IN (SELECT'),
    ("author.name != 'user1'", 'IS NOT TRUE'),
    ("author.name ?!= 'user1'", 'IS NOT TRUE'),
    ("author.org.name = 'test'", ' IN (SELECT'),
    ("author.org.name != 'test'", 'IS NOT TRUE'),
    ('author.perms.active = true', ' IN (SELECT'),
    ('author.perms.active ?= true', ' IN (SELECT'),
    ('author.perms.active = false', ' IN (SELECT'),
    ("author.perms.name ?= 'n1'", ' IN (SELECT'),
    // not possible with the related records alone
    ("author.perms.name != 'n1'", null),
    ("author.perms.name ?!= 'n1'", null),
    ("author.perms.active = true && title = 't1'", null),
    // one row for each record, so only without DISTINCT
    ("author.org.name = ''", 'COUNT(*)'),
    ("author.org.name = 'test' && title = 't1'", 'COUNT(*)'),
    ("author.org.name ~ 'e'", 'COUNT(*)'),
    ('author.perms:length = 0', 'COUNT(*)'),
  ]) {
    test('total of "$rule"', () {
      final (int usual, int? fast, String sql) = totals(rule);
      if (part == null) {
        expect(fast, isNull);
        return;
      }
      expect(usual, inExclusiveRange(0, 301));
      expect(fast, usual, reason: sql);
      expect(sql, contains(part));
      expect(sql.contains(' IN (SELECT'), part != 'COUNT(*)');
    });
  }

  test('a big related collection is checked only for the records in use', () {
    app.db().newQuery('''
      WITH RECURSIVE n(i) AS (SELECT 0 UNION ALL SELECT i + 1 FROM n WHERE i < 2100)
      INSERT INTO {{c_users}} ([[id]], [[name]]) SELECT 'z' || printf('%014d', i), 'user1' FROM n''').execute();
    for (final String rule in <String>["author.name = 'user1'", "author.name != 'user1'", 'author.perms.active = true']) {
      final (int usual, int? fast, String sql) = totals(rule);
      expect(fast, usual, reason: sql);
      expect('`author` FROM'.allMatches(sql).length, 1, reason: sql);
    }
  });
}
