// Ported from: examples/base/main.go
import 'package:path/path.dart' as p;
import 'package:pocketdox/src/cmd/command.dart';

import 'package:pocketdox/src/serve.dart';
import 'package:pocketdox/app/services/static_files.service.dart';
import 'core/base.dart';
import 'core/serve_event.dart';
import 'plugins/ghupdate/ghupdate.dart';
import 'plugins/jsvm/jsvm.dart';
import 'plugins/migratecmd/migratecmd.dart';
import 'native/bindings.dart' show raiseOpenFiles;
import 'pocketbase.dart';
import 'tools/hook/hook.dart';

/// The program with all default plugins: hooks and migrations in JavaScript, the migrate command and pb_public.
///
/// [setup] adds your own Dart code, see [PocketBase.start].
///
/// [embedded] are the hooks and migrations that `dart run pocketdox:embed` has put into the program, see
/// [JsvmConfig.embedded].
///
/// [update] adds the update command. It has no default, because the releases of PocketBase itself are another program.
Future<void> runPocketBase(
  List<String> args, {
  AppSetup? setup,
  Map<String, String> embedded = const <String, String>{},
  GithubUpdateConfig? update,
}) async {
  // Go raises the soft limit of open files at the start of every program, so does this (it belongs to the process,
  // so once in the main isolate is enough). Before the server binds and the databases open.
  raiseOpenFiles();

  final PocketBase app = PocketBase(args);

  // ---------------------------------------------------------------
  // Optional plugin flags:
  // ---------------------------------------------------------------

  final FlagSet flags = app.rootCmd.persistentFlags
    ..stringVar('hooksDir', '', 'the directory with the JS app hooks')
    ..boolVar('hooksWatch', true, 'reload the JS app hooks on pb_hooks file change')
    ..intVar('hooksPool', 15, 'has no effect, the JS app hooks have no limit of parallel executions')
    ..stringVar('migrationsDir', '', 'the directory with the user defined migrations')
    ..boolVar('automigrate', true, 'enable/disable auto migrations')
    ..stringVar('publicDir', p.join(baseDir(), 'pb_public'), 'the directory to serve static files')
    ..boolVar(
      'indexFallback',
      true,
      'fallback the request to index.html on missing static path, e.g. when pretty urls are used with SPA',
    );
  parseFlagsEarly(app.rootCmd, args);

  if (update != null) registerGithubUpdateCmd(app, app.rootCmd, update);
  await app.start(
    setup: defaultPlugins(
      hooksDir: flags.getString('hooksDir'),
      hooksWatch: flags.getBool('hooksWatch'),
      migrationsDir: flags.getString('migrationsDir'),
      automigrate: flags.getBool('automigrate'),
      publicDir: flags.getString('publicDir'),
      indexFallback: flags.getBool('indexFallback'),
      embedded: embedded,
      setup: setup,
    ),
  );
}

/// The default plugins as an [AppSetup], for `PocketProvider(setup: ...)` of a Dox app: hooks and migrations in
/// JavaScript, and the files of [publicDir] when there is one.
///
/// An empty [hooksDir] or [migrationsDir] means the pb_hooks or pb_migrations folder next to the data folder.
///
/// Every isolate of the server gets a copy, so [setup] must be a top-level or static function.
AppSetup defaultPlugins({
  String hooksDir = '',
  bool hooksWatch = true,
  String migrationsDir = '',
  bool automigrate = true,
  String publicDir = '',
  bool indexFallback = true,
  Map<String, String> embedded = const <String, String>{},
  AppSetup? setup,
}) => (BaseApp app) async {
  // ---------------------------------------------------------------
  // Plugins and hooks:
  // ---------------------------------------------------------------

  // load jsvm (pb_hooks and pb_migrations)
  await registerJsvm(
    app,
    JsvmConfig(
      hooksDir: hooksDir,
      hooksWatch: hooksWatch,
      migrationsDir: migrationsDir,
      embedded: embedded,
    ),
  );

  // migrate command (with js templates)
  registerMigrateCmd(
    app,
    app is PocketBase ? app.rootCmd : null,
    MigrateCmdConfig(automigrate: automigrate, dir: migrationsDir),
  );

  // static route to serves files from the provided public dir
  // (if publicDir exists and the route path is not already defined)
  if (publicDir != '') {
    app.onServe().bind(
      Handler<ServeEvent>(
        priority: 999, // execute as latest as possible to allow users to provide their own route
        func: (ServeEvent e) {
          if (!e.router.hasRoute('GET', '/{path...}')) {
            e.router.get('/{path...}', static(publicDir, indexFallback: indexFallback));
          }
          return e.next();
        },
      ),
    );
  }

  await setup?.call(app);
};
