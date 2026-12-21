// Ported from: core/base.go
// Ported from: core/app.go
//
// One BaseApp per isolate. Go spreads the methods of BaseApp over many files; here these are extensions,
// and this file exports them all. The connection pool options are not needed: an isolate has one read and
// one write connection.
import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../native/shared.dart';
import '../tools/cron/cron.dart';
import '../tools/dbx/dbx.dart';
import '../tools/filesystem/filesystem.dart' as filesystem;
import '../tools/logger/logger.dart' show BatchHandler, BatchOptions, Log, Logger;
import '../tools/mailer/mailer.dart' as mailer;
import '../tools/store/store.dart';
import '../tools/subscriptions/subscriptions.dart';
import 'app_hooks.dart';
import 'base_hooks.dart';
import 'base_logger.dart';
import 'base_mail.dart';
import 'collection_query.dart';
import 'db_connect.dart';
import 'db_tx.dart';
import 'errors.dart';
import 'events.dart';
import 'execve.dart';
import 'log_printer.dart';
import 'migrations_list.dart';
import 'migrations_runner.dart';
import 'settings_model.dart';
import 'settings_query.dart';
import 'shared_state.dart';

export 'app_hooks.dart' show AppHooks, HookSet;
export 'auth_origin_model.dart';
export 'backup_create.dart';
export 'backup_restore.dart';
export 'collection_model.dart';
export 'collection_query.dart';
export 'collection_record_table_sync.dart';
export 'db.dart';
export 'db_table.dart';
export 'db_tx.dart';
export 'external_auth_model.dart';
export 'log_query.dart';
export 'mfa_model.dart';
export 'otp_model.dart';
export 'record_query.dart';
export 'record_query_expand.dart';
export 'record_ref.dart' show AppRecordRefs;
export 'settings_query.dart';
export 'view.dart';

const String localStorageDirName = 'storage';
const String localBackupsDirName = 'backups';
const String localAutocertCacheDirName = '.autocert_cache';

/// optional watched directory that is used as a cross-platform workaround for synchronizing various runtime states between multiple PocketBase instances pointing to the same pb_data
const String localNotifyDirName = '.notify';

/// temp pb_data sub directory that will be deleted on each app.bootstrap()
const String localTempDirName = '.pb_temp_to_delete';
const String lostFoundDirName = 'lost+found';

const String dataDBFilename = 'data.db';
const String auxDBFilename = 'auxiliary.db';

/// The app that hooks and models receive. Go has an interface with one implementation.
typedef App = BaseApp;

/// BaseAppConfig defines a BaseApp configuration option
const Duration defaultQueryTimeout = Duration(seconds: 30);

class BaseAppConfig {
  const BaseAppConfig({
    this.dataDir = 'pb_data',
    this.encryptionEnv = '',
    this.isDev = false,
    this.queryTimeout = defaultQueryTimeout,
    this.isolate = 0,
  });

  final String dataDir;
  final String encryptionEnv;
  final bool isDev;

  /// How long a SELECT query can take.
  final Duration queryTimeout;

  /// The number of the server isolate. The first one runs the cron jobs and the cleanups.
  final int isolate;
}

/// The databases of a bootstrapped app.
class _Databases {
  _Databases(String dataDir, Duration timeout, void Function(String sql, List<Object?> params, Duration time)? onQuery)
    : read = DbConnection(p.join(dataDir, dataDBFilename), onQuery: onQuery, queryTimeout: timeout),
      auxRead = DbConnection(p.join(dataDir, auxDBFilename), onQuery: onQuery, queryTimeout: timeout) {
    // Dart: the auxiliary connections also print the dev mode queries (Go sets the log funcs only on the data DB);
    // the AuxVacuum test observes the executed statement this way
    // the write lock has its own queue, SQLite must not block the isolate
    write = WriteDb(DbConnection(p.join(dataDir, dataDBFilename), busyTimeout: 1, manualCheckpoint: true, onQuery: onQuery, queryTimeout: timeout), read);
    auxWrite = WriteDb(DbConnection(p.join(dataDir, auxDBFilename), busyTimeout: 1, manualCheckpoint: true, onQuery: onQuery, queryTimeout: timeout), auxRead);
  }

  final DbConnection read;
  final DbConnection auxRead;
  late final WriteDb write;
  late final WriteDb auxWrite;

  late final Builder concurrent = Builder(read);
  late final Builder nonconcurrent = Builder(write);
  late final Builder auxConcurrent = Builder(auxRead);
  late final Builder auxNonconcurrent = Builder(auxWrite);

  void close() {
    write.close();
    auxWrite.close();
    read.close();
    auxRead.close();
  }
}

/// What an app shares with its transaction and hook-less copies.
class _State {
  _State(this.config) {
    collectionsVersion = SharedVersion(_slots.collections);
    settingsVersion = SharedVersion(_slots.settings);
  }

  final BaseAppConfig config;
  final Store<String, Object?> store = Store<String, Object?>();
  final Settings settings = Settings.defaults();
  final Cron cron = Cron();
  final Broker subscriptionsBroker = Broker();
  late final String _dataDir = p.canonicalize(config.dataDir);
  late final SharedSlots _slots = SharedSlots(_dataDir);
  late final SharedVersion collectionsVersion;
  late final SharedVersion settingsVersion;
  late final SharedStore sharedStore = SharedStore('$_dataDir:');

  _Databases? dbs;
  Logger? logger;
  CollectionsCache? collections;
  Future<void>? settingsReload;
  bool isFollowing = false;
}

class BaseApp with AppHooks {
  /// NewBaseApp creates and returns a new BaseApp instance
  /// configured with the provided arguments.
  ///
  /// To initialize the app, you need to call `app.bootstrap()`.
  BaseApp(BaseAppConfig config)
    : _state = _State(config),
      hooks = HookSet(),
      _txInfo = null,
      mainTx = null,
      auxTx = null {
    registerBaseHooks(this);
    _systemModelHooks = _countModelHooks();
  }

  BaseApp._copy(BaseApp app, this.hooks, this._txInfo, this.mainTx, this.auxTx)
    : _state = app._state,
      _systemModelHooks = app._systemModelHooks;

  /// The copy of [parent] that works inside the transaction [tx].
  factory BaseApp.forTransaction(BaseApp parent, DbExecutor tx, TxAppInfo info) => BaseApp._copy(
    parent,
    parent.hooks,
    info,
    info.isForAuxDB ? parent.mainTx : tx,
    info.isForAuxDB ? tx : parent.auxTx,
  );

  final _State _state;

  @override
  final HookSet hooks;

  final TxAppInfo? _txInfo;

  /// The current transaction of the main database (if any).
  final DbExecutor? mainTx;

  /// The current transaction of the auxiliary database (if any).
  final DbExecutor? auxTx;

  late final Builder? _mainTxDB = mainTx == null ? null : Builder(mainTx!);
  late final Builder? _auxTxDB = auxTx == null ? null : Builder(auxTx!);

  int _systemModelHooks = 0;

  int _countModelHooks() =>
      hooks.onModelValidate.length() +
      hooks.onModelCreate.length() +
      hooks.onModelCreateExecute.length() +
      hooks.onModelAfterCreateSuccess.length() +
      hooks.onModelAfterCreateError.length();

  /// Runs [bind], which binds create hooks that belong to the app itself (not to the user), and does not count them in
  /// [hasModelHooks]. Without it the activity logs would always take the slow path through the model save.
  void bindSystemModelHooks(void Function() bind) {
    final int before = _countModelHooks();
    bind();
    _systemModelHooks += _countModelHooks() - before;
  }

  /// Reports whether there are create hooks besides the ones of the app itself.
  bool hasModelHooks() => _countModelHooks() != _systemModelHooks;

  /// UnsafeWithoutHooks returns a shallow copy of the current app WITHOUT any registered hooks.
  ///
  /// NB! Note that using the returned app instance may cause data integrity errors
  /// since the Record validations and data normalization (including files uploads)
  /// rely on the app hooks to work.
  App unsafeWithoutHooks() => BaseApp._copy(this, HookSet(), _txInfo, mainTx, auxTx);

  /// Logger returns the default app logger.
  ///
  /// If the application is not bootstrapped yet, fallbacks to the terminal.
  Logger logger() => _state.logger ?? _defaultLogger;

  /// TxInfo returns the transaction associated with the current app instance (if any).
  ///
  /// Could be used if you want to execute indirectly a function after
  /// the related app transaction completes using `app.txInfo()?.onComplete(callback)`.
  TxAppInfo? txInfo() => _txInfo;

  /// IsTransactional checks if the current app instance is part of a transaction.
  bool isTransactional() => _txInfo != null;

  /// IsBootstrapped checks if the application was initialized
  /// (aka. whether bootstrap() was called).
  bool isBootstrapped() => _state.dbs != null;

  /// Whether this is the app of the first isolate, which does the work that must not happen twice.
  bool get isLeader => _state.config.isolate == 0;

  /// Whether this isolate only starts or stops together with another one, which runs the script hooks for it
  /// (onBootstrap, onBootstrapClear and onTerminate). Go has one start and one stop for the whole process.
  bool get isFollowing => _state.isFollowing;

  /// Runs [fn], the start or the stop of this isolate, while [isFollowing] is true.
  Future<void> follow(Future<void> Function() fn) async {
    _state.isFollowing = true;
    try {
      await fn();
    } finally {
      _state.isFollowing = false;
    }
  }

  /// The number of the isolate of this app.
  int get isolate => _state.config.isolate;

  /// Bootstrap initializes the application
  /// (aka. create data dir, open db connections, load settings, etc.).
  ///
  /// It calls clearBootstrap() if the application was already bootstrapped.
  Future<void> bootstrap() async {
    await onBootstrap().trigger(BootstrapEvent()..app = this, (BootstrapEvent e) async {
      // clear resources of previous core state (if any)
      await clearBootstrap();

      // ensure that data dir exist
      await Directory(dataDir()).create(recursive: true);

      _state.dbs = _Databases(
        dataDir(),
        config.queryTimeout > Duration.zero ? config.queryTimeout : defaultQueryTimeout,
        isDev() ? _printQuery : null,
      );
      _state.logger = initLogger(this);

      await runSystemMigrations();
      loadCachedCollections();
      await loadSettings(follow: isFollowing);

      // try to cleanup the pb_data temp directory (if any)
      if (isLeader) {
        final Directory temp = Directory(p.join(dataDir(), localTempDirName));
        try {
          if (await temp.exists()) await temp.delete(recursive: true);
        } on FileSystemException {
          // it will be tried again on the next start
        }
      }
    });

    if (!isBootstrapped()) {
      logger().warn(
        "OnBootstrap hook didn't fail but the app is still not bootstrapped - maybe missing e.next()?",
      );
    }
  }

  /// @todo Deprecated alias of clearBootstrap().
  Future<void> resetBootstrapState() => clearBootstrap();

  /// ClearBootstrap releases the initialized core app resources
  /// (closing db connections, stopping cron ticker, etc.).
  ///
  /// This method is no-op if the application is not bootstrapped yet.
  Future<void> clearBootstrap() async {
    if (!isBootstrapped()) return;
    await onBootstrapClear().trigger(BootstrapEvent()..app = this, (BootstrapEvent e) {
      final _Databases? dbs = _state.dbs;
      _state.dbs = null;
      dbs?.close();
    });
  }

  _Databases get _dbs => _state.dbs ?? (throw const AppError('the app is not bootstrapped'));

  /// DB returns the default app data.db builder instance.
  ///
  /// To minimize SQLITE_BUSY errors, it automatically routes the
  /// SELECT queries to the underlying concurrent db pool and everything else
  /// to the nonconcurrent one.
  ///
  /// For more finer control over the used connections pools you can
  /// call directly concurrentDB() or nonconcurrentDB().
  Builder db() => nonconcurrentDB();

  /// ConcurrentDB returns the concurrent app data.db builder instance.
  ///
  /// This method is used mainly internally for executing db read
  /// operations in a concurrent/non-blocking manner.
  ///
  /// Most users should use simply db() as it will automatically
  /// route the query execution to concurrentDB() or nonconcurrentDB().
  ///
  /// In a transaction the concurrentDB() and nonconcurrentDB() refer to the same instance.
  Builder concurrentDB() => _mainTxDB ?? _dbs.concurrent;

  /// NonconcurrentDB returns the nonconcurrent app data.db builder instance.
  ///
  /// The returned db instance is limited only to a single open connection,
  /// meaning that it can process only 1 db operation at a time (other queries queue up).
  ///
  /// This method is used mainly internally and in the tests to execute write
  /// (save/delete) db operations as it helps with minimizing the SQLITE_BUSY errors.
  ///
  /// Most users should use simply db() as it will automatically
  /// route the query execution to concurrentDB() or nonconcurrentDB().
  ///
  /// In a transaction the concurrentDB() and nonconcurrentDB() refer to the same instance.
  Builder nonconcurrentDB() => _mainTxDB ?? _dbs.nonconcurrent;

  /// AuxDB returns the app auxiliary.db builder instance.
  ///
  /// To minimize SQLITE_BUSY errors, it automatically routes the
  /// SELECT queries to the underlying concurrent db pool and everything else
  /// to the nonconcurrent one.
  ///
  /// For more finer control over the used connections pools you can
  /// call directly auxConcurrentDB() or auxNonconcurrentDB().
  Builder auxDB() => auxNonconcurrentDB();

  /// AuxConcurrentDB returns the concurrent app auxiliary.db builder instance.
  ///
  /// In a transaction the auxConcurrentDB() and auxNonconcurrentDB() refer to the same instance.
  Builder auxConcurrentDB() => _auxTxDB ?? _dbs.auxConcurrent;

  /// AuxNonconcurrentDB returns the nonconcurrent app auxiliary.db builder instance.
  ///
  /// In a transaction the auxConcurrentDB() and auxNonconcurrentDB() refer to the same instance.
  Builder auxNonconcurrentDB() => _auxTxDB ?? _dbs.auxNonconcurrent;

  /// The write side of one of the databases, outside of any transaction.
  WriteDb writeDb({required bool aux}) => aux ? _dbs.auxWrite : _dbs.write;

  /// DataDir returns the app data directory path.
  String dataDir() => _state.config.dataDir;

  /// EncryptionEnv returns the name of the app secret env key
  /// (currently used primarily for optional settings encryption but this may change in the future).
  String encryptionEnv() => _state.config.encryptionEnv;

  /// IsDev returns whether the app is in dev mode.
  ///
  /// When enabled logs, executed sql statements, etc. are printed to the stderr.
  bool isDev() => _state.config.isDev;

  /// Settings returns the loaded app settings.
  Settings settings() => _state.settings;

  /// Store returns the app runtime store.
  ///
  /// It keeps any Dart value, for this isolate only. See [sharedStore].
  Store<String, Object?> store() => _state.store;

  /// A store of JSON values that all isolates of the process see.
  SharedStore sharedStore() => _state.sharedStore;

  /// Cron returns the app cron instance.
  Cron cron() => _state.cron;

  /// SubscriptionsBroker returns the app realtime subscriptions broker instance.
  Broker subscriptionsBroker() => _state.subscriptionsBroker;

  CollectionsCache? get cachedCollections => _state.collections;
  set cachedCollections(CollectionsCache? v) => _state.collections = v;

  SharedVersion get collectionsVersion => _state.collectionsVersion;
  SharedVersion get settingsVersion => _state.settingsVersion;

  /// The options this app was made with.
  BaseAppConfig get config => _state.config;

  /// Loads the collections and settings again when another isolate changed them.
  /// Call it before a request; without changes it only compares two numbers.
  FutureOr<void> syncShared() {
    final _State s = _state;
    if (s.dbs == null) return null;
    if (s.collectionsVersion.takeChange()) {
      try {
        loadCachedCollections();
      } catch (err) {
        s.collectionsVersion.failed();
        logger().warn('Failed to reload cached collections after notify', <Object?>['error', err]);
      }
    }
    if (s.settingsVersion.takeChange()) {
      s.settingsReload = loadSettings(follow: true)
          .catchError((Object err) {
            s.settingsVersion.failed();
            logger().warn('Failed to reload app settings after notify', <Object?>['error', err]);
          })
          .whenComplete(() => s.settingsReload = null);
    }
    return s.settingsReload;
  }

  /// Tells the other isolates to reload what this one has just reloaded. They can not see the changes of a
  /// transaction before its end, and after a rollback this isolate has to reload again too.
  void announceReload(SharedVersion version) {
    final TxAppInfo? tx = _txInfo;
    tx == null ? version.bump() : tx.onComplete((_) => version.bumpAll());
  }

  /// NewMailClient creates and returns a new SMTP or Sendmail client
  /// based on the current app settings.
  mailer.Mailer newMailClient() => createMailClient(this);

  /// NewFilesystem creates a new local or S3 filesystem instance
  /// for managing regular app files (ex. record uploads)
  /// based on the current app settings.
  ///
  /// NB! Make sure to call close() on the returned result
  /// after you are done working with it.
  filesystem.System newFilesystem() {
    final filesystem.System fsys = _openFilesystem(settings().s3, localStorageDirName);

    if (hooks.onFilesystemDelete.length() > 0) {
      fsys.onDelete().bindFunc(
        (filesystem.DeleteEvent e) => hooks.onFilesystemDelete.trigger(
          FilesystemDeleteEvent(e)..app = this,
          (FilesystemDeleteEvent _) => e.next(),
        ),
      );
    }
    if (hooks.onFilesystemNewWriter.length() > 0) {
      fsys.onNewWriter().bindFunc(
        (filesystem.NewWriterEvent e) => hooks.onFilesystemNewWriter.trigger(
          FilesystemNewWriterEvent(e)..app = this,
          (FilesystemNewWriterEvent _) => e.next(),
        ),
      );
    }
    return fsys;
  }

  /// NewBackupsFilesystem creates a new local or S3 filesystem instance
  /// for managing app backups based on the current app settings.
  ///
  /// NB! Make sure to call close() on the returned result
  /// after you are done working with it.
  filesystem.System newBackupsFilesystem() => _openFilesystem(settings().backups.s3, localBackupsDirName);

  filesystem.System _openFilesystem(S3Config s3, String localDir) => s3.enabled
      ? filesystem.newS3(s3.bucket, s3.region, s3.endpoint, s3.accessKey, s3.secret, s3.forcePathStyle)
      : filesystem.newLocal(p.join(dataDir(), localDir));

  /// Restart restarts (aka. replaces) the current running application process.
  ///
  /// NB! It relies on execve which is supported only on UNIX based systems.
  Future<void> restart() async {
    if (Platform.isWindows) throw const AppError('restart is not supported on windows');

    final TerminateEvent event = TerminateEvent()
      ..app = this
      ..isRestart = true;
    await onTerminate().trigger(event, (TerminateEvent e) async {
      try {
        await e.app.clearBootstrap();
      } catch (_) {
        // the process goes away anyway
      }
      try {
        execve(Platform.resolvedExecutable, processArguments);
      } finally {
        // attempt to restart the bootstrap process in case execve returns an error for some reason
        try {
          await e.app.bootstrap();
        } catch (err) {
          logger().error('Failed to rebootstrap the application after failed app.restart()', <Object?>['error', err]);
        }
      }
    });
  }

  /// RunSystemMigrations applies all new migrations registered in the [systemMigrations] list.
  Future<void> runSystemMigrations() => MigrationsRunner(this, systemMigrations).up();

  /// RunAppMigrations applies all new migrations registered in the [appMigrations] list.
  Future<void> runAppMigrations() => MigrationsRunner(this, appMigrations).up();

  /// RunAllMigrations applies all system and app migrations
  /// (aka. from both [systemMigrations] and [appMigrations]).
  Future<void> runAllMigrations() => MigrationsRunner(
    this,
    MigrationsList()
      ..copy(systemMigrations)
      ..copy(appMigrations),
  ).up();
}


final Logger _defaultLogger = Logger(
  BatchHandler(
    BatchOptions(
      beforeAddFunc: (Log log) {
        stderr.write(formatLog(log));
        return false;
      },
      writeFunc: (_, _) {},
    ),
  ),
);

final RegExp _placeholder = RegExp(r"'(?:[^']|'')*'|`[^`]*`|\?");

void _printQuery(String sql, List<Object?> params, Duration time) {
  int i = 0;
  final String text = sql.replaceAllMapped(_placeholder, (Match m) {
    if (m[0] != '?' || i >= params.length) return m[0]!;
    final Object? v = params[i++];
    return v is String ? "'${v.replaceAll("'", "''")}'" : '${v ?? 'NULL'}';
  });
  stdout.writeln('\x1b[90m[${(time.inMicroseconds / 1000).toStringAsFixed(2)}ms] $text\x1b[0m');
}
