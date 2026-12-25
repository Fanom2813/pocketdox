// Partial port of: core/base.go (missing: see base.dart)
//
// The app logger: it collects the logs and writes them in batches in the auxiliary database.
import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../tools/dbx/dbx.dart';
import '../tools/hook/hook.dart';
import '../tools/logger/logger.dart' as log;
import '../tools/types/types.dart';
import 'base.dart';
import 'db_connect.dart';
import 'events.dart';
import 'log_model.dart';
import 'log_printer.dart';
import 'log_writer.dart';

/// getLoggerMinLevel returns the logger min level based on the
/// app configurations (dev mode, settings, etc.).
///
/// If not in dev mode - returns the level from the app settings.
///
/// If the app is in dev mode it returns -9999 level allowing to print
/// practically all logs to the terminal.
/// In this case DB logs are still filtered but the checks for the min level are done
/// in the BatchOptions.beforeAddFunc instead of the Logger.enabled() method.
int _getLoggerMinLevel(App app) => app.isDev() ? -99999 : app.settings().logs.minLevel;

/// Gets every log too, when it is set (see lib/app/services/logger.service.dart).
void Function(log.Log log)? forwardLog;

/// Returns the logger of [app] and binds its flush and cleanup.
log.Logger initLogger(BaseApp app) {
  const Duration duration = Duration(seconds: 3);
  bool stopped = false;
  Timer? timer;
  late final log.BatchHandler handler;
  // the writes that nobody waits for; the flush before the stop waits for them, as the db is closed after it
  final Set<Future<void>> pending = <Future<void>>{};

  // the thread that writes the logs, unless a hook wants them as models
  final LogWriter? writer = LogWriter.open(app, p.join(app.dataDir(), auxDBFilename));

  Future<void> writeLogs(List<log.Log> logs) async {
    if (!app.isBootstrapped() || app.settings().logs.maxDays == 0) return;
    try {
      // without hooks for the logs there is no need to go through the model save
      await (app.hasModelHooks() ? _saveLogs(app, logs) : _insertLogs(app, logs));
    } catch (err) {
      stderr.writeln('Failed to write ${logs.length} log(s): $err');
    }
  }

  handler = log.BatchHandler(
    log.BatchOptions(
      level: _getLoggerMinLevel(app),
      batchSize: 200,
      beforeAddFunc: (log.Log l) {
        if (app.isDev()) {
          printLog(l);
          // manually check the log level and skip if necessary
          if (l.level < app.settings().logs.minLevel) return false;
        }
        forwardLog?.call(l);
        if (app.settings().logs.maxDays <= 0) return false;
        // Go has a ticker; a timer that only the first log of a batch starts costs nothing per log
        if (!stopped) {
          timer ??= Timer(duration, () {
            timer = null;
            handler.writeAll();
          });
        }
        // (when the thread can not follow, the isolates write the next ones and wait for their transactions)
        if (writer == null || writer.isFull || app.hasModelHooks()) return true;
        writer.add(l);
        if (writer.count >= 200) writer.send();
        return false;
      },
      flushFunc: (bool block) {
        if (writer == null) return null;
        if (app.settings().logs.maxDays == 0) writer.discard();
        if (block) return writer.flush(const Duration(seconds: 15));
        writer.send();
      },
      writeFunc: (List<log.Log> logs, bool block) {
        // don't block and wait for the write transaction to complete
        // when we can't be sure if the logs write wasn't triggered while
        // inside another AUX db transaction (ticker or batch threshold reached)
        // which can block indefinitely and cause deadlock
        // (https://github.com/pocketbase/pocketbase/discussions/7836)
        final Future<void> write = writeLogs(logs);
        if (block) return write;
        pending.add(write);
        unawaited(write.whenComplete(() => pending.remove(write)));
      },
    ),
  );

  // attempt to write all queued logs before clearing the application bootstrap state
  app.onBootstrapClear().bind(
    Handler<BootstrapEvent>(
      id: '__pbAppLoggerFlushBeforeStop__',
      func: (BootstrapEvent e) async {
        stopped = true;
        timer?.cancel();
        timer = null;
        // extra precaution in case the hook was manually triggered while inside aux db transaction
        final bool canWait = e.app.auxTx == null;
        await handler.writeAll(block: canWait);
        // (a wait for the write gate can take a while, but not forever)
        if (canWait && pending.isNotEmpty) {
          await Future.wait(pending.toList()).timeout(const Duration(seconds: 15), onTimeout: () => const <void>[]);
        }
        await writer?.close();
        await e.next();
      },
      priority: -999,
    ),
  );

  // reload log handler level (if initialized)
  app.onSettingsReload().bind(
    Handler<SettingsReloadEvent>(
      id: '__pbAppLoggerOnSettingsReload__',
      func: (SettingsReloadEvent e) async {
        await e.next();
        final App app = e.app;
        handler.setLevel(_getLoggerMinLevel(app));
        if (!app.isLeader) return; // once per process is enough

        // try to clear old logs not matching the new settings
        final int maxDays = app.settings().logs.maxDays;
        try {
          await app
              .auxNonconcurrentDB()
              .delete(
                logsTableName,
                newExp('[[created]] <= {:date} OR [[level]] < {:level}', <String, Object?>{
                  'date': DateTimeValue(_daysAgo(maxDays)).toString(),
                  'level': app.settings().logs.minLevel,
                }),
              )
              .execute();
        } catch (err) {
          app.logger().warn('Failed to cleanup old logs', <Object?>['error', err]);
        }

        // no logs are allowed -> try to free up unused disk space after the previous delete operation
        if (maxDays == 0) {
          try {
            await app.auxVacuum();
          } catch (err) {
            app.logger().warn('Failed to VACUUM aux database', <Object?>['error', err]);
          }
        }
      },
      priority: -999,
    ),
  );

  // cleanup old logs
  //
  // note: need to count before/after delete manually because drivers
  // are not required to support returning affected rows
  // ---
  int totalDeletedSinceVacuum = 0;
  app.cron().add('__pbLogsCleanup__', '0 */6 * * *', () async {
    Future<void> attempt(String message, FutureOr<void> Function() run) async {
      try {
        await run();
      } catch (err) {
        app.logger().warn(message, <Object?>['error', err]);
      }
    }

    int deleted = 0;
    await attempt('Failed to count logs before delete', () => deleted = app.countLogs());
    await attempt('Failed to delete old logs', () => app.deleteOldLogs(_daysAgo(app.settings().logs.maxDays)));
    await attempt('Failed to count logs after delete', () => deleted -= app.countLogs());

    // try to free up unused disk space if a lot of logs have been deleted
    if (deleted > 0) totalDeletedSinceVacuum += deleted;
    if (totalDeletedSinceVacuum >= 50000) {
      totalDeletedSinceVacuum = 0;
      await attempt('Failed to VACUUM aux database after cleanup', app.auxVacuum);
    }

    // force a checkpoint to minimize the risk of excessive wal file
    // growth due to slower delete or vacuum
    await attempt(
      'Failed to run PRAGMA wal_checkpoint after logs cleanup',
      () => app.auxNonconcurrentDB().newQuery('PRAGMA wal_checkpoint(TRUNCATE)').execute(),
    );
  });

  return log.Logger(handler);
}

DateTime _daysAgo(int days) {
  final DateTime now = DateTime.now().toUtc();
  return DateTime.utc(now.year, now.month, now.day - days, now.hour, now.minute, now.second, now.millisecond);
}

/// An id that grows with the time: 8 characters of it and 7 random ones. SQLite adds it at the end of its index, which
/// takes half the time of a random place.
String _logId(DateTime time) =>
    time.millisecondsSinceEpoch.toRadixString(36).padLeft(8, '0') + generateDefaultRandomId().substring(8);

Log _model(log.Log l) => Log()
  ..id = _logId(l.time)
  ..level = l.level
  ..message = l.message
  ..data = l.data
  ..created = DateTimeValue(l.time);

Future<void> _saveLogs(App app, List<log.Log> logs) => app.auxRunInTransaction((App txApp) async {
  for (final log.Log l in logs) {
    try {
      await txApp.auxSave(_model(l));
    } catch (err) {
      stderr.writeln('Failed to write log ${l.message}: $err');
    }
  }
});

Future<void> _insertLogs(App app, List<log.Log> logs) => app.writeDb(aux: true).transaction((DbExecutor tx) {
  for (final log.Log l in logs) {
    final Map<String, Object?> r = _model(l).dbExport(app);
    executeNow(
      tx,
      'INSERT INTO `$logsTableName` (`id`, `created`, `level`, `message`, `data`) VALUES (?, ?, ?, ?, ?)',
      <Object?>[r['id'], '${r['created']}', r['level'], r['message'], r['data']],
    );
  }
}, background: true);
