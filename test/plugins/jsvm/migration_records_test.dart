// Dart only: a migration that makes a collection and fills it in a loop. The calls that a script does not wait
// for are sent without a following call here.
import 'dart:io';

import 'package:pocketdox/src/core/record_query.dart';
import 'package:pocketdox/src/plugins/jsvm/jsvm.dart';
import 'package:test/test.dart';

import '../../support/test_app.dart';

const String _migration = r'''
migrate((app) => {
  const c = new Collection({ name: "books", type: "base", listRule: "", viewRule: "", createRule: "", updateRule: "", deleteRule: "",
    fields: [ { name: "title", type: "text", required: true, max: 40 }, { name: "pages", type: "number" }, { name: "tags", type: "select", maxSelect: 3, values: ["a","b","c"] },
      { name: "meta", type: "json" }, { name: "owner", type: "relation", collectionId: "_pb_users_auth_", maxSelect: 1 }, { name: "created", type: "autodate", onCreate: true } ],
    indexes: ["CREATE UNIQUE INDEX idx_books_title ON books (title)"] });
  app.save(c);
  for (let i = 1; i <= 5; i++) { const r = new Record(c); r.set("title", "book " + i); r.set("pages", i * 10); app.save(r) }
}, (app) => { app.delete(app.findCollectionByNameOrId("books")) })
''';

void main() {
  test('a migration with a new collection and its records', () async {
    final TestApp app = await newTestApp();
    final Directory dir = Directory.systemTemp.createTempSync('pocketdox_mig_');
    addTearDown(() async {
      await app.cleanup();
      dir.deleteSync(recursive: true);
    });
    File('${dir.path}/1700000000_books.js').writeAsStringSync(_migration);
    await registerJsvm(app, JsvmConfig(migrationsDir: dir.path, hooksDir: '${dir.path}/hooks'));
    await app.runAppMigrations();

    expect(app.findFirstRecordByData('books', 'title', 'book 5').getInt('pages'), 50);
  });
}
