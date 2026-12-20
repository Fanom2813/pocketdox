// Ported from: plugins/jsvm/jsvm.go
// Partial port of: plugins/jsvm/pool.go (missing: the pool, one engine runs any number of scripts at once)
//
// The hooks of pb_hooks and the migrations of pb_migrations. Every isolate of the server has one engine with all
// hook files. A change of a file makes a new engine, and when all files are loaded its hooks, routes and cron jobs
// take the place of the old ones in one step. Requests that run finish with the old engine.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'package:pocketdox/src/http/dox_routes.dart';
import 'package:pocketdox/app/services/websocket.service.dart';
import '../../core/base.dart';
import 'package:dox_scheduler/dox_scheduler.dart' show ScheduledTask;

import '../../core/cron_share.dart';
import '../../core/errors.dart';
import '../../core/events.dart';
import '../../core/migrations_list.dart';
import '../../core/migrations_runner.dart';
import '../../core/shared_state.dart';
import '../../tools/color.dart';
import '../../tools/cron/cron.dart';
import '../../tools/osutils/osutils.dart';
import '../../tools/router/router.dart';
import '../../tools/template/registry.dart';
import 'binds.dart';
import 'binds_app.dart';
import 'binds_events.dart';
import 'host.dart';
import 'native.dart';
import 'script_files.dart';
import 'types.g.dart';

export 'host.dart' show ScriptHost;

const String _typesFileName = 'types.d.ts';

/// The options of [registerJsvm].
class JsvmConfig {
  const JsvmConfig({
    this.onInit,
    this.hooksWatch = false,
    this.hooksDir = '',
    this.hooksFilesPattern = '',
    this.migrationsDir = '',
    this.migrationsFilesPattern = '',
    this.typesDir = '',
    this.scriptTimeLimit = const Duration(seconds: 10),
    this.embedded = const <String, String>{},
  });

  /// OnInit is an optional function that will be called after a JS engine is initialized, allowing you to
  /// attach custom variables with [ScriptHost.set].
  final void Function(ScriptHost host)? onInit;

  /// HooksWatch loads the JS app hooks again when a file of them changes.
  final bool hooksWatch;

  /// HooksDir specifies the JS app hooks directory.
  ///
  /// If not set it fallbacks to a relative "pb_data/../pb_hooks" directory.
  final String hooksDir;

  /// HooksFilesPattern specifies a regular expression pattern that identify which files to load.
  ///
  /// If not set it fallbacks to `^.*(\.pb\.js|\.pb\.ts)$`, aka. any hooksDir file ending in ".pb.js" or ".pb.ts"
  /// (the last one is to enforce IDE linters).
  final String hooksFilesPattern;

  /// MigrationsDir specifies the JS migrations directory.
  ///
  /// If not set it fallbacks to a relative "pb_data/../pb_migrations" directory.
  final String migrationsDir;

  /// If not set it fallbacks to `^.*(\.js|\.ts)$`, aka. any migrationsDir file ending in ".js" or ".ts"
  /// (the last one is to enforce IDE linters).
  final String migrationsFilesPattern;

  /// TypesDir specifies the directory where to store the embedded TypeScript declarations file.
  ///
  /// If not set it fallbacks to "pb_data".
  final String typesDir;

  /// How long one call of a hook, route or cron job can keep the processor busy. The time that it waits (for
  /// `$http.send()`, `sleep()`...) does not count. It stops a script with an endless loop, because the other
  /// requests of the isolate have to wait for it. Zero is no limit.
  final Duration scriptTimeLimit;

  /// The scripts that are part of the program, by their path, eg. `pb_hooks/main.pb.js` and
  /// `pb_migrations/1700000000_init.js` (`dart run pocketdox:embed` makes the list). They are used when there is
  /// no such folder on the disk, so a folder replaces them without a new build.
  final Map<String, String> embedded;
}

/// Registers the jsvm plugin in the provided app instance. Every isolate of a server calls it for its own app,
/// before the bootstrap.
Future<void> registerJsvm(BaseApp app, JsvmConfig config) async {
  final _Plugin plugin = _Plugin(app, config);

  app.onBootstrap().bindFunc((BootstrapEvent e) async {
    await e.next();
    // ensure that the user has the latest types declaration
    if (!app.isLeader) return;
    try {
      await plugin._refreshTypesFile();
    } on Exception catch (err) {
      stdout.writeln(yellow('Unable to refresh app types file: ${errorMessage(err)}'));
    }
  });

  try {
    await plugin._registerMigrations();
  } on Exception catch (err) {
    throw AppError('registerMigrations: ${errorMessage(err)}', err);
  }
  try {
    await plugin._registerHooks();
  } on Exception catch (err) {
    throw AppError('registerHooks: ${errorMessage(err)}', err);
  }
}

/// The scripts of one engine with everything that they have registered.
class _Scripts {
  _Scripts(this.app);

  final BaseApp app;
  late final ScriptHost host;

  final List<ScriptHook> hooks = <ScriptHook>[];
  final List<(String, String, Handler<RequestEvent>, List<Handler<RequestEvent>>)> routes =
      <(String, String, Handler<RequestEvent>, List<Handler<RequestEvent>>)>[];
  final List<Handler<RequestEvent>> middlewares = <Handler<RequestEvent>>[];
  final List<void Function()> crons = <void Function()>[];

  /// What takes everything off again.
  final List<void Function()> _undo = <void Function()>[];
  final List<void Function()> _undoRoutes = <void Function()>[];

  /// Whether the files are loaded. From then on nothing new can be registered but cron jobs.
  bool loaded = false;

  final List<(String, SocketRoute, List<Handler<RequestEvent>>)> sockets =
      <(String, SocketRoute, List<Handler<RequestEvent>>)>[];

  bool get hasRoutes => routes.isNotEmpty || middlewares.isNotEmpty || sockets.isNotEmpty;

  void apply() {
    for (final ScriptHook h in hooks) {
      _undo.add(hookBinders[h.name]!(app, h));
    }
    for (final void Function() f in crons) {
      f();
    }
  }

  void applyRoutes(Router<RequestEvent> router) {
    for (final (String method, String path, Handler<RequestEvent> h, List<Handler<RequestEvent>> m) in routes) {
      final Route<RequestEvent> r = router.route(method, path, h.func)..bind(m);
      _undoRoutes.add(() => router.remove(r));
    }
    for (final (String path, SocketRoute s, List<Handler<RequestEvent>> m) in sockets) {
      final Route<RequestEvent> r = router.ws(path, s, m);
      _undoRoutes.add(() => router.remove(r));
    }
    for (final Handler<RequestEvent> m in middlewares) {
      router.bind(<Handler<RequestEvent>>[m]);
      _undoRoutes.add(() => router.middlewares.removeWhere((Handler<RequestEvent> o) => identical(o, m)));
    }
  }

  void undo() {
    for (final List<void Function()> list in <List<void Function()>>[_undo, _undoRoutes]) {
      for (final void Function() f in list.reversed) {
        f();
      }
      list.clear();
    }
  }

  void addHook(String name, JsFunction f, List<String> tags, String id, int priority) {
    _onlyWhileLoading(name);
    hooks.add((name: name, f: f, tags: tags, id: id, priority: priority));
  }

  void _onlyWhileLoading(String name) {
    if (loaded) throw AppError('$name can only be used at the top level of a hooks file, not inside of a handler');
  }

  List<Handler<RequestEvent>> _middlewares(String name, List<Object?> list) => <Handler<RequestEvent>>[
    for (final Object? m in list)
      () {
        if (m == null) throw AppError('[$name] failed to wrap middlewares: middleware must be non-nil');
        try {
          return requestHandler(m);
        } on AppError {
          throw AppError('[$name] failed to wrap middlewares: unsupported middleware type');
        }
      }(),
  ];

  late final Map<String, FutureOr<Object?> Function(Args a)> functions = <String, FutureOr<Object?> Function(Args a)>{
    // RouterAdd registers a new route definition.
    'routerAdd': (Args a) {
      _onlyWhileLoading('routerAdd');
      final List<Handler<RequestEvent>> m = _middlewares('routerAdd', a.items(3));
      final Handler<RequestEvent> h;
      try {
        h = requestHandler(a[2]);
      } on AppError catch (e) {
        throw AppError('[routerAdd] failed to wrap handler: $e');
      }
      routes.add((a.str(0).toUpperCase(), a.str(1), h, m));
      return null;
    },
    // RouterAddWS registers a WebSocket route (see lib/app/services/websocket.service.dart).
    'routerAddWS': (Args a) {
      _onlyWhileLoading('routerAddWS');
      final List<Handler<RequestEvent>> m = _middlewares('routerAddWS', a.items(2));
      final Map<String, Object?> f = a.map(1);
      FutureOr<void> run(String name, List<Object?> args) {
        final FutureOr<Object?> r = (f[name]! as JsFunction).callWith(app, args);
        if (r is Future<Object?>) return r.then<void>(orThrow);
        orThrow(r);
      }

      final Object? upgrade = f['upgrade'];
      sockets.add((
        a.str(0),
        SocketRoute(
          upgrade: upgrade is JsFunction
              ? (RequestEvent e) async => orThrow(await upgrade.callWith(e.app, <Object?>[e]))
              : null,
          open: (SocketClient ws) => run('open', <Object?>[ws, ws.data]),
          message: (SocketClient ws, Object frame) => run('message', <Object?>[ws, frame]),
          close: (SocketClient ws, int code, String reason) => run('close', <Object?>[ws, code, reason]),
        ),
        m,
      ));
      return null;
    },
    // RouterUse registers one or more global middlewares that are executed
    // along the handler middlewares after a matching route is found.
    'routerUse': (Args a) {
      _onlyWhileLoading('routerUse');
      middlewares.addAll(_middlewares('routerUse', a.items(0)));
      return null;
    },
    // CronAdd registers a new cron job.
    //
    // If a cron job with the specified name already exist, it will be replaced with the new one.
    'cronAdd': (Args a) {
      final String id = a.str(0), expr = a.str(1);
      final JsFunction f = a.of<JsFunction>(2);
      try {
        // (a bad expression has to fail here, with the old job still active)
        Cron().add(id, expr, () {});
      } on Exception catch (e) {
        throw AppError('[cronAdd] failed to register cron job $id: ${errorMessage(e)}');
      }
      final FutureOr<void> Function() run = cronFunc(app, id, f);
      if (loaded) {
        // (only this isolate knows about it)
        CronShare.of(app).add(id, expr, run);
        _undo.add(() => CronShare.of(app).drop(id));
      } else {
        crons.add(() {
          app.cron().add(id, expr, run);
          _undo.add(() => app.cron().remove(id));
        });
      }
      return null;
    },
    // A task with the API of Dox. Its settings come after this call, so it can not go to the other isolates later.
    'cronTask': (Args a) {
      _onlyWhileLoading(r'$app.cron().call(), exec() and command()');
      final ScheduledTask task = a.of<ScheduledTask>(0);
      crons.add(() {
        app.cron().put(task);
        _undo.add(() => app.cron().remove(task.name));
      });
      return task;
    },
    // CronRemove removes a single registered cron job by its name.
    'cronRemove': (Args a) {
      final String id = a.str(0);
      void remove() {
        final ScheduledTask? task = CronShare.of(app).has(id) ? null : app.cron().find(id);
        loaded ? CronShare.of(app).remove(id) : app.cron().remove(id);
        // (a job of the app itself comes back when the script is gone)
        if (task != null) _undo.add(() => app.cron().put(task));
      }

      loaded ? remove() : crons.add(remove);
      return null;
    },
    // Removes hooks that $app.onX() has bound.
    'unbind': (Args a) {
      _onlyWhileLoading('unbind()');
      final String name = a.str(0);
      final List<String>? ids = a[1] == null ? null : a.strings(1);
      hooks.removeWhere((ScriptHook h) => h.name == name && (ids == null || ids.contains(h.id)));
      return null;
    },
  };

  void close() => host.close();

  void retire() {
    // (the clients connect again, to the new handlers)
    if (sockets.isNotEmpty) {
      SocketHub.of(app).closeRoutes(<SocketRoute>{for (final (_, SocketRoute s, _) in sockets) s});
    }
    host.retire();
  }
}

class _Plugin {
  _Plugin(this.app, this.config);

  final BaseApp app;
  final JsvmConfig config;

  late final ScriptFiles _files = ScriptFiles(<String>[Directory.current.path, _hooksDir], <String, String>{
    ..._embeddedIn('pb_hooks', _hooksDir),
    ..._embeddedIn('pb_migrations', _migrationsDir),
  });

  /// The embedded files of a folder that is not on the disk.
  Map<String, String> _embeddedIn(String name, String dir) => <String, String>{
    if (config.embedded.isNotEmpty && !Directory(dir).existsSync())
      for (final MapEntry<String, String> e in config.embedded.entries)
        if (p.posix.split(e.key) case [final String first, ...final List<String> rest] when first == name)
          p.joinAll(<String>[dir, ...rest]): e.value,
  };

  late final String _hooksDir = _dir(config.hooksDir, 'pb_hooks');
  late final String _migrationsDir = _dir(config.migrationsDir, 'pb_migrations');
  late final String _typesPath = p.join(config.typesDir == '' ? app.dataDir() : config.typesDir, _typesFileName);

  String _dir(String own, String name) =>
      p.normalize(p.absolute(own == '' ? p.join(app.dataDir(), '..', name) : own));

  _Scripts? _scripts;
  Router<RequestEvent>? _router;

  ScriptHost _newHost({
    Map<String, FutureOr<Object?> Function(Args a)> functions = const <String, FutureOr<Object?> Function(Args a)>{},
    void Function(String name, JsFunction f, List<String> tags, String id, int priority)? onHook,
    bool migrations = false,
  }) {
    final ScriptHost host = ScriptHost(
      app,
      types: hostTypes,
      functions: <String, FutureOr<Object?> Function(Args a)>{
        ...hostFunctions,
        ...templateFunctions(Registry(embedded: _files.embedded, viewsDir: p.join(_hooksDir, 'views'))),
        if (_files.embedded.isNotEmpty)
          r'$os.readFile': (Args a) {
            final String? text = _files.embedded[p.normalize(a.str(0))];
            return text == null ? hostFunctions[r'$os.readFile']!(a) : utf8.encode(text);
          },
        'resolve': (Args a) => _files.resolve(a.str(0), a.str(1), esm: a.boolean(2)),
        'readModule': (Args a) => _files.read(a.str(0)),
        'native': (Args a) {
          final NativeFunction? f = nativeFunctions(app)[a.str(0)];
          return f == null ? throw AppError('\$native.${a.str(0)} is not defined') : f(a.items(1));
        },
        ...functions,
      },
      info: <String, Object?>{
        'hooks': migrations ? const <String>[] : hookBinders.keys.toList(),
        'args': <String>[Platform.resolvedExecutable, ...processArguments],
        'process': <String, Object?>{
          'env': environment,
          'argv': <String>[Platform.resolvedExecutable, ...processArguments],
          'platform': Platform.operatingSystem == 'macos' ? 'darwin' : Platform.operatingSystem,
          'pid': pid,
        },
        'hooksDir': _hooksDir,
        'scriptsDir': migrations ? _migrationsDir : _hooksDir,
        'migrations': migrations,
      },
      onHook: onHook,
      scriptApp: !migrations,
      // (no request waits for a migration)
      limitMs: migrations ? 0 : config.scriptTimeLimit.inMilliseconds,
    );
    config.onInit?.call(host);
    return host;
  }

  // ---- migrations

  /// Registers the JS migrations loader.
  Future<void> _registerMigrations() async {
    final Map<String, String> files = await _files.direct(
      _migrationsDir,
      config.migrationsFilesPattern == '' ? r'^.*(\.js|\.ts)$' : config.migrationsFilesPattern,
    );
    if (files.isEmpty) return;

    if (app.isLeader) {
      final Map<String, List<Migration>> all = await _loadMigrations(files);
      all.values.expand((List<Migration> l) => l).forEach(appMigrations.add);
      return;
    }
    // The first isolate applies the migrations, the others only need them when a script asks for it.
    late final Future<Map<String, List<Migration>>> all = _loadMigrations(files);
    for (final String file in files.keys) {
      appMigrations.register(
        (App txApp) async {
          for (final Migration m in (await all)[file]!) {
            await m.up!(txApp);
          }
        },
        (App txApp) async {
          for (final Migration m in (await all)[file]!) {
            await m.down!(txApp);
          }
        },
        file,
      );
    }
  }

  Future<Map<String, List<Migration>>> _loadMigrations(Map<String, String> files) async {
    final Map<String, List<Migration>> all = <String, List<Migration>>{};
    String current = '';
    Future<void> run(App txApp, JsFunction? f) async {
      if (f != null) orThrow(await f.callWith(txApp, <Object?>[txApp]));
    }

    final ScriptHost host = _newHost(
      migrations: true,
      functions: <String, FutureOr<Object?> Function(Args a)>{
        'migrate': (Args a) {
          final JsFunction? up = a.opt<JsFunction>(0), down = a.opt<JsFunction>(1);
          all[current]!.add(
            Migration(file: current, up: (App txApp) => run(txApp, up), down: (App txApp) => run(txApp, down)),
          );
          return null;
        },
      },
    );
    for (final MapEntry<String, String> f in files.entries) {
      all[current = f.key] = <Migration>[];
      try {
        // (each file has its own variables, like with the engine per file in Go)
        final bool isModule = await host.engine.call('__isModule', f.value) == true;
        await host.run(isModule ? f.value : 'await (async () => {${f.value}\n})();', f.key);
      } on Exception catch (e) {
        host.close();
        throw AppError('failed to run migration ${f.key}: ${errorMessage(e)}', e);
      }
    }
    if (all.values.every((List<Migration> l) => l.isEmpty)) host.close();
    return all;
  }

  // ---- hooks

  Future<Map<String, String>> _hookFiles() => _files.direct(
    _hooksDir,
    config.hooksFilesPattern == '' ? r'^.*(\.pb\.js|\.pb\.ts)$' : config.hooksFilesPattern,
  );

  /// Registers the JS app hooks loader.
  Future<void> _registerHooks() async {
    final Map<String, String> files = await _hookFiles();
    if (app.isLeader) await _prependTypes(files);
    if (files.isEmpty && !config.hooksWatch) return;

    // The scripts can have hooks for the end too, so the engine goes after the last one of these.
    app.onTerminate().bindFunc((TerminateEvent e) {
      if (!e.isRestart) _stopWatching();
      return e.next();
    });
    app.onBootstrapClear().bindFunc((BootstrapEvent e) async {
      await e.next();
      if (_closed) _scripts?.retire();
    });

    _loaded = files;
    // Without a hook file there is no engine, only the watcher.
    if (files.isNotEmpty) {
      final _Scripts scripts = _scripts = await _load(files, (String file, Object err) {
        if (!config.hooksWatch) throw AppError(_failed(file, err), err);
        _printError(_failed(file, err));
      });
      scripts.apply();
    }

    app.onServe().bindFunc((ServeEvent e) {
      _router = e.router;
      _scripts?.applyRoutes(e.router);
      _scripts?.host.startIntervals();
      if (config.hooksWatch) {
        _watch().catchError((Object err) {
          stdout.writeln(yellow('Unable to init hooks watcher: ${errorMessage(err)}'));
        });
      }
      return e.next();
    });
  }

  static String _failed(String file, Object err) => 'failed to execute $file:\n - ${errorMessage(err)}';

  void _printError(String text) {
    // every isolate has the same files
    if (app.isLeader) stderr.writeln(red(text));
  }

  /// Loads all files in a new engine.
  Future<_Scripts> _load(Map<String, String> files, void Function(String file, Object err) onError) async {
    final _Scripts scripts = _Scripts(app);
    final ScriptHost host = scripts.host = _newHost(functions: scripts.functions, onHook: scripts.addHook);
    try {
      for (final MapEntry<String, String> f in files.entries) {
        try {
          await host.run(f.value, f.key);
        } on Exception catch (e) {
          onError(f.key, e);
        }
      }
    } catch (_) {
      host.close();
      rethrow;
    }
    scripts.loaded = true;
    return scripts;
  }

  // ---- live reload

  final List<StreamSubscription<FileSystemEvent>> _watchers = <StreamSubscription<FileSystemEvent>>[];
  final Set<String> _watched = <String>{};
  Timer? _debounce;

  /// The files of the active engine.
  Map<String, String> _loaded = const <String, String>{};
  bool _closed = false;

  /// Initializes the hooks dir watcher.
  Future<void> _watch() async {
    if (_watched.isNotEmpty || !await Directory(_hooksDir).exists()) return; // no hooks dir to watch
    // Linux has no recursive events
    Platform.isLinux ? await _watchTree(_hooksDir) : _watchDir(_hooksDir, recursive: true);
    // (the system needs a moment until it reports changes, so look once for what came before)
    _debounce = Timer(const Duration(seconds: 1), () async {
      final Map<String, String> now = await _hookFiles();
      final bool same = now.length == _loaded.length && now.keys.every((String k) => now[k] == _loaded[k]);
      if (!same) await _reload();
    });
  }

  Future<void> _watchTree(String dir) async {
    if (_closed || _skipped(dir)) return;
    _watchDir(dir);
    await for (final FileSystemEntity e in Directory(dir).list(followLinks: false)) {
      if (e is Directory) await _watchTree(e.path);
    }
  }

  // skip traversing hidden directories and node_modules
  bool _skipped(String path) =>
      path != _hooksDir &&
      p
          .split(p.relative(path, from: _hooksDir))
          .any((String s) => s.startsWith('.') && s != '.' || s == 'node_modules');

  void _watchDir(String dir, {bool recursive = false}) {
    if (!_watched.add(dir)) return;
    _watchers.add(
      Directory(dir).watch(recursive: recursive).listen(
        (FileSystemEvent e) {
          if (_skipped(e.path) || p.equals(e.path, _typesPath)) return;
          if (Platform.isLinux && e is FileSystemCreateEvent && e.isDirectory) {
            unawaited(_watchTree(e.path).catchError((Object _) => null));
          }
          if (e is FileSystemDeleteEvent) _watched.remove(e.path);
          _debounce?.cancel();
          _debounce = Timer(const Duration(milliseconds: 50), () => unawaited(_reload()));
        },
        onError: (Object err) => _printError('Watch error: $err'),
      ),
    );
  }

  bool _reloading = false, _again = false;

  Future<void> _reload() async {
    if (_closed) return;
    if (_reloading) {
      _again = true;
      return;
    }
    _reloading = true;
    try {
      do {
        _again = false;
        await _reloadOnce();
      } while (_again && !_closed);
    } finally {
      _reloading = false;
    }
  }

  /// Replaces the scripts. With an error in one of the files everything stays as it is.
  Future<void> _reloadOnce() async {
    _Scripts? next;
    try {
      final Map<String, String> files = _loaded = await _hookFiles();
      if (app.isLeader) await _prependTypes(files);
      if (files.isNotEmpty) {
        next = await _load(files, (String file, Object err) => throw AppError(_failed(file, err), err));
      }
      if (_closed) return next?.close();
      _swap(next);
      next?.host.startIntervals();
      if (app.isLeader) {
        stdout.writeln(yellow('Loaded ${files.length} changed hooks file${files.length == 1 ? '' : 's'}'));
      }
    } on Exception catch (e) {
      next?.close();
      _printError('${errorMessage(e)}\nThe previous hooks stay active.');
      if (app.isLeader && app.isBootstrapped()) {
        app.logger().error('Failed to reload the hooks', <Object?>['error', errorMessage(e)]);
      }
    }
  }

  void _swap(_Scripts? next) {
    final _Scripts? old = _scripts;
    void set(_Scripts? off, _Scripts? on) {
      off?.undo();
      on?.apply();
      final Router<RequestEvent>? router = _router;
      if (router == null || !((off?.hasRoutes ?? false) || (on?.hasRoutes ?? false))) return;
      on?.applyRoutes(router);
      _mount(router);
    }

    try {
      set(old, next);
    } catch (_) {
      // eg. a route that exists already
      set(next, old);
      rethrow;
    }
    _scripts = next;
    old?.retire();
  }

  /// Gives the routes to Dox again. Requests that run have the old ones.
  void _mount(Router<RequestEvent> router) => DoxRoutes(app, router).register();

  void _stopWatching() {
    _closed = true;
    _debounce?.cancel();
    for (final StreamSubscription<FileSystemEvent> s in _watchers) {
      unawaited(s.cancel());
    }
  }

  // ---- files

  /// Prepends the types reference directive to the empty files.
  Future<void> _prependTypes(Map<String, String> files) async {
    for (final String name in files.keys) {
      // skip non-empty files for now to prevent accidental overwrite
      if (files[name] != '') continue;
      final String types = p.relative(p.absolute(_typesPath), from: _hooksDir);
      try {
        await File(p.join(_hooksDir, name)).writeAsString('/// <reference path="$types" />\n\n');
      } on FileSystemException catch (e) {
        stdout.writeln(yellow('Unable to prepend the types reference: ${e.message}'));
      }
    }
  }

  /// Saves the embedded TS declarations as a file on the disk.
  Future<void> _refreshTypesFile() async {
    final File file = File(_typesPath);
    // ensure that the types directory exists
    await file.parent.create(recursive: true);

    // read the first timestamp line of the old file (if exists) and compare it to the embedded one
    // (note: ignore errors to allow always overwriting the file if it is invalid)
    try {
      final List<int> old = <int>[await for (final List<int> b in file.openRead(0, typesStamp.length)) ...b];
      if (latin1.decode(old) == typesStamp) return; // nothing new to save
    } on FileSystemException {
      // there is none
    }
    await file.openWrite().addStream(Stream<List<int>>.value(base64Decode(typesGzip)).transform(gzip.decoder));
  }
}
