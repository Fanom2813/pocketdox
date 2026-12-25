// Dart only: the thread that writes the logs (lib/src/core/log_writer.dart, native/pd_logs.c).
import 'dart:convert';
import 'dart:io';

import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/tools/dbx/dbx.dart';
import 'package:pocketdox/src/tools/types/types.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

import '../support/test_app.dart';

void main() {
  late BaseApp app;
  setUp(() async {
    // (a TestApp has hooks for models, and then the logs are models too)
    app = BaseApp(BaseAppConfig(dataDir: await tempDirClone(testDataDir), encryptionEnv: 'pb_test_env'));
    await app.bootstrap();
    await app.runAllMigrations();
    app.settings().logs
      ..maxDays = 5
      ..minLevel = 0;
    await app.save(app.settings());
    expect(app.hasModelHooks(), isFalse);
  });
  tearDown(() async {
    await app.resetBootstrapState();
    await Directory(app.dataDir()).delete(recursive: true);
  });

  Future<List<DbRow>> rows() async {
    await app.logger().handler.writeAll(block: true);
    return app.auxDB().newQuery("SELECT * FROM _logs WHERE message LIKE 'w:%' ORDER BY rowid").all();
  }

  test('the rows are the same as the ones of a model save', () async {
    final Map<String, Object?> data = <String, Object?>{
      'z': 1, 'a': 'plain', 'B': 'quote " slash \\ line\n tab\t del\x7f', 'é': 'ünï €😀', 'half': 1.5, 'whole': 2.0, //
      'big': 9007199254740993, 'no': null, 'yes': true, 'list': <Object?>[1, 'x', null], 'map': <String, Object?>{'b': 1, 'a': 2},
      'control': '\x01', 'half pair': '\ud800', 'time': DateTime.utc(2026, 1, 2),
    };
    final List<Object?> attrs = <Object?>[for (final MapEntry<String, Object?> e in data.entries) ...<Object?>[e.key, e.value]];
    app.logger().warn('w: é "1"', attrs);
    app.logger().info('w:empty');
    final List<DbRow> native = await rows();
    expect(native.length, 2);

    // a hook for the logs makes them models
    app.onModelCreate(<String>['_logs']).bindFunc((ModelEvent e) => e.next());
    app.logger().warn('w: é "1"', attrs);
    app.logger().info('w:empty');
    final List<DbRow> all = await rows();
    expect(all.length, 4);
    for (int i = 0; i < 2; i++) {
      final DbRow a = all[i], b = all[i + 2];
      for (final String k in <String>['level', 'message', 'data']) {
        expect(a[k], b[k], reason: k);
      }
      expect('${a['id']}', matches(RegExp(r'^[a-z0-9]{15}$')));
      expect('${a['created']}'.length, '${b['created']}'.length);
      expect(DateTimeValue.parse(a['created']).toString(), a['created']);
      final Duration age = DateTime.now().difference(DateTime.parse('${a['created']}'));
      expect(age.inSeconds.abs(), lessThan(10));
    }
  });

  test('a big entry is cut like in a model save', () async {
    app.logger().info('w:${'m' * 9000}', <Object?>['text', 'é' * 20000]);
    final DbRow r = (await rows()).single;
    expect('${r['message']}'.length, 8000);
    final Map<String, Object?> data = jsonDecode('${r['data']}') as Map<String, Object?>;
    expect(data['__pb_truncated__'], isTrue);
    expect(utf8.encode('${r['data']}').length, lessThan(17 << 10));
  });

  test('many logs are all written once, next to a transaction of the same database', () async {
    final Future<void> tx = app.auxRunInTransaction((App txApp) async {
      for (int i = 0; i < 5000; i++) {
        app.logger().info('w:$i');
      }
      await Future<void>.delayed(const Duration(milliseconds: 150));
    });
    await tx;
    final List<DbRow> all = await rows();
    expect(all.map((DbRow r) => r['message']).toSet().length, 5000);
    expect(all.length, 5000);
    expect(all.map((DbRow r) => r['id']).toSet().length, 5000);
  });

  test('the logs are written before the app stops, and no retention keeps none', () async {
    app.logger().info('w:last');
    final String path = '${app.dataDir()}/auxiliary.db';
    await app.resetBootstrapState();
    final Database db = sqlite3.open(path);
    addTearDown(db.close);
    expect(db.select("SELECT * FROM _logs WHERE message = 'w:last'").length, 1);
    await app.bootstrap();

    app.logger().info('w:dropped');
    app.settings().logs.maxDays = 0;
    expect((await rows()).map((DbRow r) => r['message']), <String>['w:last']);
  });
}
