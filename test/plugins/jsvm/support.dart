// Dart only: scripts for the tests of this folder.
import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:pocketdox/src/plugins/jsvm/jsvm.dart';
import 'package:test/test.dart';

import '../../support/test_app.dart';

/// An app with JS files. The folders are removed with the app.
class JsApp {
  JsApp(this.app, this.dir);

  final TestApp app;
  final Directory dir;

  /// The engine that was made last.
  late ScriptHost host;

  String get hooksDir => p.join(dir.path, 'pb_hooks');
  String get migrationsDir => p.join(dir.path, 'pb_migrations');

  void write(String name, String source) => File(p.join(dir.path, name))
    ..parent.createSync(recursive: true)
    ..writeAsStringSync(source);

  /// Runs a script and gives its last value.
  Future<Object?> run(String js) async => host.evaluate(js);

  Future<void> close() async {
    await app.cleanup();
    await dir.delete(recursive: true);
  }
}

/// Registers the plugin with [files], eg. `{'pb_hooks/a.pb.js': '...'}`. [globals] are set before the files run.
Future<JsApp> newJsApp({
  Map<String, String> files = const <String, String>{'pb_hooks/main.pb.js': '//'},
  Map<String, Object?> globals = const <String, Object?>{},
  Map<String, Object?> Function(TestApp app)? globalsOf,
  bool watch = false,
  TestApp? app,
}) async {
  final JsApp js = JsApp(app ?? await newTestApp(), await Directory.systemTemp.createTemp('pb_jsvm_'));
  files.forEach(js.write);
  try {
    await registerJsvm(
      js.app,
      JsvmConfig(
        hooksDir: js.hooksDir,
        migrationsDir: js.migrationsDir,
        hooksWatch: watch,
        onInit: (ScriptHost host) {
          js.host = host;
          <String, Object?>{...globals, ...?globalsOf?.call(js.app)}.forEach(host.set);
        },
      ),
    );
  } catch (_) {
    await js.close();
    rethrow;
  }
  return js;
}

/// [newJsApp] that ends with the test.
Future<JsApp> testJsApp({
  Map<String, String> files = const <String, String>{'pb_hooks/main.pb.js': '//'},
  Map<String, Object?> globals = const <String, Object?>{},
  Map<String, Object?> Function(TestApp app)? globalsOf,
}) async {
  final JsApp js = await newJsApp(files: files, globals: globals, globalsOf: globalsOf);
  addTearDown(js.close);
  return js;
}

Matcher throwsMessage(Object message) =>
    throwsA(isA<Exception>().having((Exception e) => '$e', 'message', message));
