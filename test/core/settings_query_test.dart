// Ported from: core/settings_query_test.go
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/tools/dbx/dbx.dart';
import 'package:pocketdox/src/tools/osutils/env.dart' as osutils;
import 'package:test/test.dart';

import '../support/test_app.dart';

void main() {
  test('ReloadSettings', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    // cleanup all stored settings
    // ---
    await app.db().newQuery('DELETE from _params;').execute();

    // check if the new settings are saved in the db
    // ---
    app.settings().meta.appName = 'test_name_after_delete';

    app.resetEventCalls();
    await app.reloadSettings();
    testEventCalls(app, <String, int>{
      'OnModelCreate': 1,
      'OnModelCreateExecute': 1,
      'OnModelAfterCreateSuccess': 1,
      'OnModelValidate': 1,
      'OnSettingsReload': 1,
    });

    final Param param = _loadSettingsParam(app);

    if (!param.value.contains('test_name_after_delete')) {
      fail(
        'Expected to find AppName test_name_after_delete in\n${param.value}',
      );
    }

    // change the db entry and reload the app settings (ensure that there was no db update)
    // ---
    param.value = '{"meta": {"appName":"test_name_after_update"}}';
    await app.save(param);

    app.resetEventCalls();
    await app.reloadSettings();
    testEventCalls(app, <String, int>{'OnSettingsReload': 1});

    // try to reload again without doing any changes
    // ---
    app.resetEventCalls();
    await app.reloadSettings();
    testEventCalls(app, <String, int>{'OnSettingsReload': 1});

    if (app.settings().meta.appName != 'test_name_after_update') {
      fail(
        'Expected AppName test_name_after_update, got ${app.settings().meta.appName}',
      );
    }
  });

  test('ReloadSettingsWithEncryption', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    osutils.environment['pb_test_env'] = 'a' * 32;

    // cleanup all stored settings
    // ---
    await app.db().newQuery('DELETE from _params;').execute();

    // check if the new settings are saved in the db
    // ---
    app.settings().meta.appName = 'test_name_after_delete';

    app.resetEventCalls();
    await app.reloadSettings();
    testEventCalls(app, <String, int>{
      'OnModelCreate': 1,
      'OnModelCreateExecute': 1,
      'OnModelAfterCreateSuccess': 1,
      'OnModelValidate': 1,
      'OnSettingsReload': 1,
    });

    final Param param = _loadSettingsParam(app);
    String rawValue = param.value;
    if (rawValue == '' || rawValue.contains('test_name')) {
      fail('Expected inserted settings to be encrypted, found\n$rawValue');
    }

    // change and reload the app settings (ensure that there was no db update)
    // ---
    app.settings().meta.appName = 'test_name_after_update';
    await app.save(app.settings());

    // try to reload again without doing any changes
    // ---
    app.resetEventCalls();
    await app.reloadSettings();
    testEventCalls(app, <String, int>{'OnSettingsReload': 1});

    // refetch the settings param to ensure that the new value was stored encrypted
    rawValue = _loadSettingsParam(app).value;
    if (rawValue == '' || rawValue.contains('test_name')) {
      fail('Expected updated settings to be encrypted, found\n$rawValue');
    }

    if (app.settings().meta.appName != 'test_name_after_update') {
      fail(
        'Expected AppName test_name_after_update, got ${app.settings().meta.appName}',
      );
    }
  });

  // Dart only: the isolates reload on their own, so one that fails must not stay behind the others.
  test('a failed reload for a change of another isolate is tried again', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    Future<void> until(bool Function() check) async {
      final Stopwatch time = Stopwatch()..start();
      while (!check()) {
        if (time.elapsed > const Duration(seconds: 10)) fail('timeout');
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await app.syncShared();
      }
    }

    await app.db().newQuery("UPDATE _params SET value = 'broken' WHERE id = 'settings'").execute();
    app.settingsVersion.bumpAll();
    await app.syncShared();
    await app.db().newQuery('''UPDATE _params SET value = '{"meta":{"appName":"repaired"}}' WHERE id = 'settings' ''').execute();
    await until(() => app.settings().meta.appName == 'repaired');

    await app.db().newQuery("UPDATE _collections SET listRule = 'id = 1' WHERE name = 'demo2'").execute();
    await app.db().newQuery('ALTER TABLE _collections RENAME TO _hidden').execute();
    app.collectionsVersion.bumpAll();
    await app.syncShared();
    await app.db().newQuery('ALTER TABLE _hidden RENAME TO _collections').execute();
    await until(() => app.findCachedCollectionByNameOrId('demo2').listRule == 'id = 1');
  });
}

// Go: app.ModelQuery(param).Model("settings", param)
Param _loadSettingsParam(App app) =>
    Param()..fromRow(app.modelQuery(Param()).andWhere(hashExp(<String, Object?>{'id': 'settings'})).limit(1).one());

void testEventCalls(TestApp app, Map<String, int> events) {
  if (events.length != app.eventCalls.length) {
    fail('Expected events doesn\'t match:\n$events\ngot\n${app.eventCalls}');
  }

  events.forEach((String name, int total) {
    final int? v = app.eventCalls[name];
    if (v == null || v != total) {
      fail(
        'Expected events doesn\'t exist or match:\n$events\ngot\n${app.eventCalls}',
      );
    }
  });
}
