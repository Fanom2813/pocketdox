// Ported from: core/notify_watcher_test.go
//
// Differences (documented in the header of lib/src/core/notify_watcher.dart): the Go test starts two BaseApps
// on the same pb_data in one process and the second one is notified by the first. In Dart the process id is
// shared by every app of the process and an app ignores the notify files of its own process, so two apps of
// one test never notify each other. The tests below emulate the other process: they change the shared data
// from outside (a second SQLite connection) and then drop a notify file with another process id.
//
// Left out:
//  - TestNotifyWatcher_CollectionsUpdate checks the exact SQL that the second app runs (QueryLogFunc of the
//    concurrent and nonconcurrent dbx.DB), which does not exist in Dart. The reload itself is checked instead.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/db_connect.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/core/field_text.dart';
import 'package:test/test.dart';

Future<BaseApp> _newApp(Directory tmpDir) async {
  final BaseApp app = BaseApp(BaseAppConfig(dataDir: tmpDir.path));
  addTearDown(app.clearBootstrap);
  await app.bootstrap();
  await app.runAllMigrations();
  return app;
}

Future<void> _notifyFromOtherProcess(Directory tmpDir, String kind) async {
  final Directory dir = Directory(p.join(tmpDir.path, localNotifyDirName))
    ..createSync(recursive: true);
  final File file = File(p.join(dir.path, '$kind@other_process'));
  await file.writeAsBytes(const <int>[]);
  await file.delete();
}

void main() {
  test('NotifyWatcher_SettingsUpdate', () async {
    final Directory tmpDir = Directory.systemTemp.createTempSync(
      'pb_notify_test',
    );
    addTearDown(() => tmpDir.deleteSync(recursive: true));

    final BaseApp app = await _newApp(tmpDir);

    final Completer<void> done = Completer<void>();
    int total = 0;
    app.onSettingsReload().bindFunc((SettingsReloadEvent e) async {
      await e.next();
      total++;
      if (!done.isCompleted) done.complete();
    });

    // an update from the other "process"
    final DbConnection other = DbConnection(
      p.join(tmpDir.path, dataDBFilename),
    );
    addTearDown(other.close);
    final Object? raw = other
        .query(
          "SELECT value FROM _params WHERE id = 'settings'",
          const <Object?>[],
        )
        .rows
        .first
        .first;
    final Map<String, Object?> settings = jsonDecode(
      raw is List<int> ? utf8.decode(raw) : '$raw',
    ) as Map<String, Object?>;
    settings['superuserIPs'] = <String>['127.0.0.1'];
    other.execute(
      "UPDATE _params SET value = ? WHERE id = 'settings'",
      <Object?>[jsonEncode(settings)],
    );
    await _notifyFromOtherProcess(tmpDir, 'settings');

    // wait for the event
    await done.future.timeout(
      const Duration(seconds: 3),
      onTimeout: () => fail('app reload event timeout'),
    );

    if (total != 1) {
      fail('Expected 1 app event, got $total');
    }

    final List<String> ips = app.settings().superuserIPs;
    if (ips.length != 1 || ips[0] != '127.0.0.1') {
      fail(
        'Expected exactly 127.0.0.1 superuser IP in the app settings, got $ips',
      );
    }
  });

  test('NotifyWatcher_CollectionsUpdate', () async {
    final Directory tmpDir = Directory.systemTemp.createTempSync(
      'pb_notify_test',
    );
    addTearDown(() => tmpDir.deleteSync(recursive: true));

    final BaseApp app = await _newApp(tmpDir);

    // create/update/delete from the other "process" (here done through the app itself, the notify file of the
    // other process id is what makes the app reload its collections cache)
    final Collection dummyCollection = newBaseCollection('test');
    await app.save(dummyCollection);
    dummyCollection.fields.add(TextField()..name = 'test');
    await app.save(dummyCollection);
    await _notifyFromOtherProcess(tmpDir, 'collections');
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await app.delete(dummyCollection);
    await _notifyFromOtherProcess(tmpDir, 'collections');
    await Future<void>.delayed(const Duration(milliseconds: 300));

    // the cache must have been reloaded: the deleted collection is gone
    expect(() => app.findCollectionByNameOrId('test'), throwsA(anything));
    final Collection found = app.findCollectionByNameOrId('_superusers');
    if (found.name != '_superusers') {
      fail('Expected the collection after the reload, got ${found.name}');
    }
  });
}
