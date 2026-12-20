// Ported from: core/notify_watcher.go
//
// Go tells the other processes of the same pb_data about a settings or collections change with a file
// in a watched directory. Here the first isolate watches it for the whole process, and the shared
// versions tell the isolates of one process.
import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../tools/hook/hook.dart';
import 'app_hooks.dart';
import 'base.dart';
import 'errors.dart';
import 'events.dart';
import 'settings_model.dart';
import 'shared_state.dart';

const String _systemHookIdNotifyWatcher = '__pbNotifyWatcherSystemHook__';

void registerNotifyWatcherHooks(BaseApp app) {
  StreamSubscription<FileSystemEvent>? watcher;

  final String dir = p.join(app.dataDir(), localNotifyDirName);
  final File settingsFile = File(p.join(dir, 'settings@$processId'));
  final File collectionsFile = File(p.join(dir, 'collections@$processId'));

  // init
  app.onBootstrap().bind(
    Handler<BootstrapEvent>(
      id: _systemHookIdNotifyWatcher,
      func: (BootstrapEvent e) async {
        await e.next();
        if (!e.app.isLeader) return;
        await watcher?.cancel();
        try {
          watcher = _watch(e.app, dir);
        } on FileSystemException catch (err) {
          e.app.logger().warn('Notify dir watcher failure.', <Object?>['error', err]);
        }
      },
      priority: -998,
    ),
  );

  // cleanup
  app.onBootstrapClear().bind(
    Handler<BootstrapEvent>(
      id: _systemHookIdNotifyWatcher,
      func: (BootstrapEvent e) async {
        await watcher?.cancel();
        watcher = null;
        await e.next();
      },
      priority: -998,
    ),
  );

  Future<void> notify(App app, File file) async {
    // (the first start runs its migrations before there is a watcher and its directory)
    if (app.isLeader && watcher == null) return;
    try {
      await file.writeAsBytes(const <int>[]);
    } on FileSystemException catch (err) {
      app.logger().warn('Failed to write watcher file', <Object?>['error', err, 'file', file.path]);
    }
    try {
      await file.delete();
    } on FileSystemException {
      // (a change at the same time has already removed it)
    }
  }

  // ---------------------------------------------------------------

  Future<void> settingsNotify(ModelEvent e) async {
    await e.next();
    if (e.model!.pk() != paramsKeySettings) return;
    // (the hook that reloads the settings tells the other isolates)
    await notify(e.app, settingsFile);
  }

  const List<String> tags = <String>[paramsTable];
  for (final TaggedHookOf<ModelEvent> h in <TaggedHookOf<ModelEvent>>[
    app.onModelAfterCreateSuccess,
    app.onModelAfterUpdateSuccess,
  ]) {
    h(tags).bind(Handler<ModelEvent>(id: _systemHookIdNotifyWatcher, func: settingsNotify, priority: 999));
  }

  // ---------------------------------------------------------------

  Future<void> collectionsNotify(CollectionEvent e) async {
    await e.next();
    e.app.collectionsVersion.bump();
    await notify(e.app, collectionsFile);
  }

  for (final TaggedHookOf<CollectionEvent> h in <TaggedHookOf<CollectionEvent>>[
    app.onCollectionAfterCreateSuccess,
    app.onCollectionAfterUpdateSuccess,
    app.onCollectionAfterDeleteSuccess,
  ]) {
    h().bind(Handler<CollectionEvent>(id: _systemHookIdNotifyWatcher, func: collectionsNotify, priority: 999));
  }
}

StreamSubscription<FileSystemEvent> _watch(App app, String path) {
  // create the notify dir (if not already)
  final Directory dir = Directory(path)..createSync(recursive: true);

  final Map<String, Timer> debounce = <String, Timer>{};

  return dir.watch().listen(
    (FileSystemEvent event) {
      // modified from within the current process or cleanup event
      if (event.path.endsWith(processId) || event.type == FileSystemEvent.delete || !app.isBootstrapped()) return;

      final String kind = p.basename(event.path).split('@').first;
      final SharedVersion? version = switch (kind) {
        'settings' => app.settingsVersion,
        'collections' => app.collectionsVersion,
        _ => null,
      };
      if (version == null) return;
      debounce.remove(kind)?.cancel();
      debounce[kind] = Timer(const Duration(milliseconds: 50), () async {
        debounce.remove(kind);
        if (!app.isBootstrapped()) return;
        app.logger().debug('Reloading $kind after notify event');
        // (this isolate first, so that the hooks of scripts run once)
        try {
          kind == 'settings' ? await app.reloadSettings() : app.reloadCachedCollections();
        } catch (err) {
          app.logger().warn('Failed to reload $kind after notify', <Object?>['error', err]);
          version.bumpAll(); // (and each isolate tries it again)
        }
      });
    },
    onError: (Object err) {
      if (app.isDev()) stderr.writeln('Notify dir watch error: ${AppError('$err')}');
    },
  );
}
