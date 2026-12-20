// Partial port of: core/base.go (missing: see base.dart)
//
// The hooks and cron jobs that every app has.
import 'dart:async';
import 'dart:collection';

import '../tools/cast.dart';
import '../tools/hook/hook.dart';
import '../tools/osutils/env.dart';
import 'auth_origin_model.dart';
import 'backup.dart';
import 'base.dart';
import 'collection_model.dart';
import 'db_model.dart';
import 'errors.dart';
import 'events.dart';
import 'external_auth_model.dart';
import 'field_file.dart';
import 'mfa_model.dart';
import 'notify_watcher.dart';
import 'otp_model.dart';
import 'record_model.dart';
import 'record_model_superusers.dart';
import 'record_proxy.dart';
import 'settings_model.dart';

/// Registers the default base hooks, aka. the ones that are not specific to a model.
void registerBaseHooks(BaseApp app) {
  final _StorageCleaner cleaner = _StorageCleaner(app);

  // try to delete the storage files from deleted Collection, Records, etc. model
  app.onModelAfterDeleteSuccess().bind(
    Handler<ModelEvent>(
      id: '__pbFilesManagerDelete__',
      func: (ModelEvent e) {
        final Model m = e.model!;
        if (m is FilesManager) {
          final String path = (m as FilesManager).baseFilesPath();
          if (path != '' && _supportFiles(m)) {
            // ensure that there is a trailing slash so that the list iterator could start walking from the prefix dir
            // (https://github.com/pocketbase/pocketbase/discussions/5246#discussioncomment-10128955)
            //
            // run in the background for "optimistic" delete to avoid blocking the delete transaction
            cleaner.add('${path.replaceFirst(RegExp(r'/+$'), '')}/');
          }
        }
        return e.next();
      },
      priority: -99,
    ),
  );

  // The cron runs in one isolate only. It also looks for the changes of the other ones, because it may have
  // no requests that do it.
  Timer? sync;

  app.onServe().bind(
    Handler<ServeEvent>(
      id: '__pbCronStart__',
      func: (ServeEvent e) {
        if (app.isLeader) {
          app.cron().start();
          sync ??= Timer.periodic(const Duration(seconds: 1), (_) => app.syncShared());
        }
        return e.next();
      },
      priority: 999,
    ),
  );

  app.onBootstrapClear().bind(
    Handler<BootstrapEvent>(
      id: '__pbCronStop__',
      func: (BootstrapEvent e) {
        app.cron().stop();
        sync?.cancel();
        sync = null;
        return e.next();
      },
      priority: 999,
    ),
  );

  app.cron().add('__pbDBOptimize__', '0 */12 * * *', () async {
    Future<void> run(bool aux, String sql, String what) async {
      try {
        await (aux ? app.auxNonconcurrentDB() : app.nonconcurrentDB()).newQuery(sql).execute();
      } catch (err) {
        app.logger().warn('Failed to run periodic PRAGMA $what for the ${aux ? 'auxiliary' : 'main'} DB', <Object?>[
          'error',
          err,
        ]);
      }
    }

    await run(false, 'PRAGMA wal_checkpoint(TRUNCATE)', 'wal_checkpoint');
    await run(true, 'PRAGMA wal_checkpoint(TRUNCATE)', 'wal_checkpoint');
    // the default mask 0xfffe + 0x10000 to check all tables, not just recently queried ones
    await run(false, 'PRAGMA optimize=0x1fffe', 'optimize');
    await run(true, 'PRAGMA optimize=0x1fffe', 'optimize');
  });

  registerSettingsHooks(app);
  registerAutobackupHooks(app);
  registerBackupDeleteHook(app);
  registerCollectionHooks(app);
  registerRecordHooks(app);
  registerSuperuserHooks(app);
  registerExternalAuthHooks(app);
  registerMFAHooks(app);
  registerOTPHooks(app);
  registerAuthOriginHooks(app);
  registerNotifyWatcherHooks(app);
}

/// Deletes storage directories in the background, some at a time.
class _StorageCleaner {
  _StorageCleaner(this.app);

  final BaseApp app;
  final Queue<String> _waiting = Queue<String>();
  int _running = 0;

  late final int _maxWorkers = () {
    final int v = toInt(getenv('PB_FILES_DELETE_MAX_WORKERS'));
    return v > 0 ? v : 2000; // the value is arbitrary chosen and may change in the future
  }();

  void add(String prefix) {
    _waiting.add(prefix);
    if (_running < _maxWorkers) unawaited(_work());
  }

  Future<void> _work() async {
    _running++;
    try {
      while (_waiting.isNotEmpty) {
        final String prefix = _waiting.removeFirst();
        try {
          final fsys = app.newFilesystem();
          try {
            final List<Object> failed = await fsys.deletePrefix(prefix);
            if (failed.isNotEmpty) throw AppError('failed to delete the files at $prefix');
          } finally {
            await fsys.close();
          }
        } catch (err) {
          app.logger().error(
            'Failed to delete storage prefix (non critical error; usually could happen because of S3 api limits)',
            <Object?>['prefix', prefix, 'error', err],
          );
        }
      }
    } finally {
      _running--;
    }
  }
}

/// Reports whether the records of the model's collection could have uploaded files.
bool _supportFiles(Model m) {
  final Collection? collection = switch (m) {
    Collection() => m,
    Record() => m.collection(),
    RecordProxy() => m.proxyRecord()?.collection(),
    _ => null,
  };
  return collection == null || collection.fields.any((f) => f is FileField);
}
