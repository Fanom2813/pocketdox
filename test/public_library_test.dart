// Dart only: the public libraries have what an own program needs, without names that clash.
import 'dart:io';

import 'package:pocketdox/dbx.dart' as dbx;
import 'package:pocketdox/pocketdox.dart';
import 'package:pocketdox/security.dart' as security;
import 'package:test/test.dart';

void main() {
  test('an app with its own collection, hook and query', () async {
    final Directory dir = Directory.systemTemp.createTempSync('pocketdox_public_');
    final BaseApp app = BaseApp(BaseAppConfig(dataDir: dir.path));
    addTearDown(() {
      app.clearBootstrap();
      dir.deleteSync(recursive: true);
    });
    await app.bootstrap();
    await app.runAllMigrations();

    final Collection posts = newBaseCollection('posts')..fields.add(TextField()..name = 'title');
    await app.save(posts);
    app.onRecordCreate(<String>['posts']).bindFunc((RecordEvent e) {
      e.record!.set('title', '${e.record!.getString('title')}!');
      return e.next();
    });
    await app.save(Record(posts)..set('title', 'one'));

    expect(security.randomString(10), hasLength(10));
    expect(app.findFirstRecordByData('posts', 'title', 'one!').getString('title'), 'one!');
    expect(app.countRecords('posts', <dbx.Expression>[dbx.hashExp(<String, Object?>{'title': 'one!'})]), 1);
  });
}
