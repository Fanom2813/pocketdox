// Ported from: tests/app.go
//
// Package tests provides common helpers and mocks used in PocketBase application tests.
import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/tools/hook/hook.dart';

import 'test_mailer.dart';

/// The default test data directory (a copy of upstream `tests/data`).
final String testDataDir = p.join(Directory.current.path, 'test', 'data');

/// TestApp is a wrapper app instance used for testing.
class TestApp extends BaseApp {
  TestApp._(super.config);

  /// eventCalls defines a map to inspect which app events
  /// (and how many times) were triggered.
  Map<String, int> eventCalls = <String, int>{};

  TestMailer testMailer = TestMailer();

  /// cleanup resets the test application state and removes the test
  /// app's dataDir from the filesystem.
  ///
  /// After this call, the app instance shouldn't be used anymore.
  Future<void> cleanup() async {
    final TerminateEvent event = TerminateEvent();
    event.app = this;

    await onTerminate().trigger(event, (TerminateEvent e) {
      clearBootstrap();
      testMailer.reset();
      resetEventCalls();

      return e.next();
    });

    if (dataDir() != '') {
      final Directory dir = Directory(dataDir());
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    }
  }

  /// resetEventCalls resets the eventCalls counter.
  void resetEventCalls() {
    eventCalls = <String, int>{};
  }

  void registerEventCall(String name) {
    eventCalls[name] = (eventCalls[name] ?? 0) + 1;
  }

  void _registerHooks() {
    onBootstrap().bind(Handler<BootstrapEvent>(
      func: (BootstrapEvent e) {
        registerEventCall('OnBootstrap');
        return e.next();
      },
      priority: -99999,
    ));

    onBootstrapClear().bind(Handler<BootstrapEvent>(
      func: (BootstrapEvent e) {
        registerEventCall('OnBootstrapClear');
        return e.next();
      },
      priority: -99999,
    ));

    onServe().bind(Handler<ServeEvent>(
      func: (ServeEvent e) {
        registerEventCall('OnServe');
        e.installerFunc = null; // https://github.com/pocketbase/pocketbase/discussions/7202
        return e.next();
      },
      priority: -99999,
    ));

    onTerminate().bind(Handler<TerminateEvent>(
      func: (TerminateEvent e) {
        registerEventCall('OnTerminate');
        return e.next();
      },
      priority: -99999,
    ));

    onBackupCreate().bind(Handler<BackupEvent>(
      func: (BackupEvent e) {
        registerEventCall('OnBackupCreate');
        return e.next();
      },
      priority: -99999,
    ));

    onBackupRestore().bind(Handler<BackupEvent>(
      func: (BackupEvent e) {
        registerEventCall('OnBackupRestore');
        return e.next();
      },
      priority: -99999,
    ));

    onModelCreate().bind(Handler<ModelEvent>(
      func: (ModelEvent e) {
        registerEventCall('OnModelCreate');
        return e.next();
      },
      priority: -99999,
    ));

    onModelCreateExecute().bind(Handler<ModelEvent>(
      func: (ModelEvent e) {
        registerEventCall('OnModelCreateExecute');
        return e.next();
      },
      priority: -99999,
    ));

    onModelAfterCreateSuccess().bind(Handler<ModelEvent>(
      func: (ModelEvent e) {
        registerEventCall('OnModelAfterCreateSuccess');
        return e.next();
      },
      priority: -99999,
    ));

    onModelAfterCreateError().bind(Handler<ModelErrorEvent>(
      func: (ModelErrorEvent e) {
        registerEventCall('OnModelAfterCreateError');
        return e.next();
      },
      priority: -99999,
    ));

    onModelUpdate().bind(Handler<ModelEvent>(
      func: (ModelEvent e) {
        registerEventCall('OnModelUpdate');
        return e.next();
      },
      priority: -99999,
    ));

    onModelUpdateExecute().bind(Handler<ModelEvent>(
      func: (ModelEvent e) {
        registerEventCall('OnModelUpdateExecute');
        return e.next();
      },
      priority: -99999,
    ));

    onModelAfterUpdateSuccess().bind(Handler<ModelEvent>(
      func: (ModelEvent e) {
        registerEventCall('OnModelAfterUpdateSuccess');
        return e.next();
      },
      priority: -99999,
    ));

    onModelAfterUpdateError().bind(Handler<ModelErrorEvent>(
      func: (ModelErrorEvent e) {
        registerEventCall('OnModelAfterUpdateError');
        return e.next();
      },
      priority: -99999,
    ));

    onModelValidate().bind(Handler<ModelEvent>(
      func: (ModelEvent e) {
        registerEventCall('OnModelValidate');
        return e.next();
      },
      priority: -99999,
    ));

    onModelDelete().bind(Handler<ModelEvent>(
      func: (ModelEvent e) {
        registerEventCall('OnModelDelete');
        return e.next();
      },
      priority: -99999,
    ));

    onModelDeleteExecute().bind(Handler<ModelEvent>(
      func: (ModelEvent e) {
        registerEventCall('OnModelDeleteExecute');
        return e.next();
      },
      priority: -99999,
    ));

    onModelAfterDeleteSuccess().bind(Handler<ModelEvent>(
      func: (ModelEvent e) {
        registerEventCall('OnModelAfterDeleteSuccess');
        return e.next();
      },
      priority: -99999,
    ));

    onModelAfterDeleteError().bind(Handler<ModelErrorEvent>(
      func: (ModelErrorEvent e) {
        registerEventCall('OnModelAfterDeleteError');
        return e.next();
      },
      priority: -99999,
    ));

    onRecordEnrich().bind(Handler<RecordEnrichEvent>(
      func: (RecordEnrichEvent e) {
        registerEventCall('OnRecordEnrich');
        return e.next();
      },
      priority: -99999,
    ));

    onRecordValidate().bind(Handler<RecordEvent>(
      func: (RecordEvent e) {
        registerEventCall('OnRecordValidate');
        return e.next();
      },
      priority: -99999,
    ));

    onRecordCreate().bind(Handler<RecordEvent>(
      func: (RecordEvent e) {
        registerEventCall('OnRecordCreate');
        return e.next();
      },
      priority: -99999,
    ));

    onRecordCreateExecute().bind(Handler<RecordEvent>(
      func: (RecordEvent e) {
        registerEventCall('OnRecordCreateExecute');
        return e.next();
      },
      priority: -99999,
    ));

    onRecordAfterCreateSuccess().bind(Handler<RecordEvent>(
      func: (RecordEvent e) {
        registerEventCall('OnRecordAfterCreateSuccess');
        return e.next();
      },
      priority: -99999,
    ));

    onRecordAfterCreateError().bind(Handler<RecordErrorEvent>(
      func: (RecordErrorEvent e) {
        registerEventCall('OnRecordAfterCreateError');
        return e.next();
      },
      priority: -99999,
    ));

    onRecordUpdate().bind(Handler<RecordEvent>(
      func: (RecordEvent e) {
        registerEventCall('OnRecordUpdate');
        return e.next();
      },
      priority: -99999,
    ));

    onRecordUpdateExecute().bind(Handler<RecordEvent>(
      func: (RecordEvent e) {
        registerEventCall('OnRecordUpdateExecute');
        return e.next();
      },
      priority: -99999,
    ));

    onRecordAfterUpdateSuccess().bind(Handler<RecordEvent>(
      func: (RecordEvent e) {
        registerEventCall('OnRecordAfterUpdateSuccess');
        return e.next();
      },
      priority: -99999,
    ));

    onRecordAfterUpdateError().bind(Handler<RecordErrorEvent>(
      func: (RecordErrorEvent e) {
        registerEventCall('OnRecordAfterUpdateError');
        return e.next();
      },
      priority: -99999,
    ));

    onRecordDelete().bind(Handler<RecordEvent>(
      func: (RecordEvent e) {
        registerEventCall('OnRecordDelete');
        return e.next();
      },
      priority: -99999,
    ));

    onRecordDeleteExecute().bind(Handler<RecordEvent>(
      func: (RecordEvent e) {
        registerEventCall('OnRecordDeleteExecute');
        return e.next();
      },
      priority: -99999,
    ));

    onRecordAfterDeleteSuccess().bind(Handler<RecordEvent>(
      func: (RecordEvent e) {
        registerEventCall('OnRecordAfterDeleteSuccess');
        return e.next();
      },
      priority: -99999,
    ));

    onRecordAfterDeleteError().bind(Handler<RecordErrorEvent>(
      func: (RecordErrorEvent e) {
        registerEventCall('OnRecordAfterDeleteError');
        return e.next();
      },
      priority: -99999,
    ));

    onCollectionValidate().bind(Handler<CollectionEvent>(
      func: (CollectionEvent e) {
        registerEventCall('OnCollectionValidate');
        return e.next();
      },
      priority: -99999,
    ));

    onCollectionCreate().bind(Handler<CollectionEvent>(
      func: (CollectionEvent e) {
        registerEventCall('OnCollectionCreate');
        return e.next();
      },
      priority: -99999,
    ));

    onCollectionCreateExecute().bind(Handler<CollectionEvent>(
      func: (CollectionEvent e) {
        registerEventCall('OnCollectionCreateExecute');
        return e.next();
      },
      priority: -99999,
    ));

    onCollectionAfterCreateSuccess().bind(Handler<CollectionEvent>(
      func: (CollectionEvent e) {
        registerEventCall('OnCollectionAfterCreateSuccess');
        return e.next();
      },
      priority: -99999,
    ));

    onCollectionAfterCreateError().bind(Handler<CollectionErrorEvent>(
      func: (CollectionErrorEvent e) {
        registerEventCall('OnCollectionAfterCreateError');
        return e.next();
      },
      priority: -99999,
    ));

    onCollectionUpdate().bind(Handler<CollectionEvent>(
      func: (CollectionEvent e) {
        registerEventCall('OnCollectionUpdate');
        return e.next();
      },
      priority: -99999,
    ));

    onCollectionUpdateExecute().bind(Handler<CollectionEvent>(
      func: (CollectionEvent e) {
        registerEventCall('OnCollectionUpdateExecute');
        return e.next();
      },
      priority: -99999,
    ));

    onCollectionAfterUpdateSuccess().bind(Handler<CollectionEvent>(
      func: (CollectionEvent e) {
        registerEventCall('OnCollectionAfterUpdateSuccess');
        return e.next();
      },
      priority: -99999,
    ));

    onCollectionAfterUpdateError().bind(Handler<CollectionErrorEvent>(
      func: (CollectionErrorEvent e) {
        registerEventCall('OnCollectionAfterUpdateError');
        return e.next();
      },
      priority: -99999,
    ));

    onCollectionDelete().bind(Handler<CollectionEvent>(
      func: (CollectionEvent e) {
        registerEventCall('OnCollectionDelete');
        return e.next();
      },
      priority: -99999,
    ));

    onCollectionDeleteExecute().bind(Handler<CollectionEvent>(
      func: (CollectionEvent e) {
        registerEventCall('OnCollectionDeleteExecute');
        return e.next();
      },
      priority: -99999,
    ));

    onCollectionAfterDeleteSuccess().bind(Handler<CollectionEvent>(
      func: (CollectionEvent e) {
        registerEventCall('OnCollectionAfterDeleteSuccess');
        return e.next();
      },
      priority: -99999,
    ));

    onCollectionAfterDeleteError().bind(Handler<CollectionErrorEvent>(
      func: (CollectionErrorEvent e) {
        registerEventCall('OnCollectionAfterDeleteError');
        return e.next();
      },
      priority: -99999,
    ));

    onMailerSend().bind(Handler<MailerEvent>(
      func: (MailerEvent e) {
        e.mailer_ = testMailer;
        registerEventCall('OnMailerSend');
        return e.next();
      },
      priority: -99999,
    ));

    onMailerRecordAuthAlertSend().bind(Handler<MailerRecordEvent>(
      func: (MailerRecordEvent e) {
        registerEventCall('OnMailerRecordAuthAlertSend');
        return e.next();
      },
      priority: -99999,
    ));

    onMailerRecordPasswordResetSend().bind(Handler<MailerRecordEvent>(
      func: (MailerRecordEvent e) {
        registerEventCall('OnMailerRecordPasswordResetSend');
        return e.next();
      },
      priority: -99999,
    ));

    onMailerRecordVerificationSend().bind(Handler<MailerRecordEvent>(
      func: (MailerRecordEvent e) {
        registerEventCall('OnMailerRecordVerificationSend');
        return e.next();
      },
      priority: -99999,
    ));

    onMailerRecordEmailChangeSend().bind(Handler<MailerRecordEvent>(
      func: (MailerRecordEvent e) {
        registerEventCall('OnMailerRecordEmailChangeSend');
        return e.next();
      },
      priority: -99999,
    ));

    onMailerRecordOTPSend().bind(Handler<MailerRecordEvent>(
      func: (MailerRecordEvent e) {
        registerEventCall('OnMailerRecordOTPSend');
        return e.next();
      },
      priority: -99999,
    ));

    onRealtimeConnectRequest().bind(Handler<RealtimeConnectRequestEvent>(
      func: (RealtimeConnectRequestEvent e) {
        registerEventCall('OnRealtimeConnectRequest');
        return e.next();
      },
      priority: -99999,
    ));

    onRealtimeMessageSend().bind(Handler<RealtimeMessageEvent>(
      func: (RealtimeMessageEvent e) {
        registerEventCall('OnRealtimeMessageSend');
        return e.next();
      },
      priority: -99999,
    ));

    onRealtimeSubscribeRequest().bind(Handler<RealtimeSubscribeRequestEvent>(
      func: (RealtimeSubscribeRequestEvent e) {
        registerEventCall('OnRealtimeSubscribeRequest');
        return e.next();
      },
      priority: -99999,
    ));

    onSettingsListRequest().bind(Handler<SettingsListRequestEvent>(
      func: (SettingsListRequestEvent e) {
        registerEventCall('OnSettingsListRequest');
        return e.next();
      },
      priority: -99999,
    ));

    onSettingsUpdateRequest().bind(Handler<SettingsUpdateRequestEvent>(
      func: (SettingsUpdateRequestEvent e) {
        registerEventCall('OnSettingsUpdateRequest');
        return e.next();
      },
      priority: -99999,
    ));

    onSettingsReload().bind(Handler<SettingsReloadEvent>(
      func: (SettingsReloadEvent e) {
        registerEventCall('OnSettingsReload');
        return e.next();
      },
      priority: -99999,
    ));

    onFileDownloadRequest().bind(Handler<FileDownloadRequestEvent>(
      func: (FileDownloadRequestEvent e) {
        registerEventCall('OnFileDownloadRequest');
        return e.next();
      },
      priority: -99999,
    ));

    onFileTokenRequest().bind(Handler<FileTokenRequestEvent>(
      func: (FileTokenRequestEvent e) {
        registerEventCall('OnFileTokenRequest');
        return e.next();
      },
      priority: -99999,
    ));

    onRecordAuthRequest().bind(Handler<RecordAuthRequestEvent>(
      func: (RecordAuthRequestEvent e) {
        registerEventCall('OnRecordAuthRequest');
        return e.next();
      },
      priority: -99999,
    ));

    onRecordAuthWithPasswordRequest().bind(Handler<RecordAuthWithPasswordRequestEvent>(
      func: (RecordAuthWithPasswordRequestEvent e) {
        registerEventCall('OnRecordAuthWithPasswordRequest');
        return e.next();
      },
      priority: -99999,
    ));

    onRecordAuthWithOAuth2Request().bind(Handler<RecordAuthWithOAuth2RequestEvent>(
      func: (RecordAuthWithOAuth2RequestEvent e) {
        registerEventCall('OnRecordAuthWithOAuth2Request');
        return e.next();
      },
      priority: -99999,
    ));

    onRecordAuthRefreshRequest().bind(Handler<RecordAuthRefreshRequestEvent>(
      func: (RecordAuthRefreshRequestEvent e) {
        registerEventCall('OnRecordAuthRefreshRequest');
        return e.next();
      },
      priority: -99999,
    ));

    onRecordRequestPasswordResetRequest().bind(Handler<RecordRequestPasswordResetRequestEvent>(
      func: (RecordRequestPasswordResetRequestEvent e) {
        registerEventCall('OnRecordRequestPasswordResetRequest');
        return e.next();
      },
      priority: -99999,
    ));

    onRecordConfirmPasswordResetRequest().bind(Handler<RecordConfirmPasswordResetRequestEvent>(
      func: (RecordConfirmPasswordResetRequestEvent e) {
        registerEventCall('OnRecordConfirmPasswordResetRequest');
        return e.next();
      },
      priority: -99999,
    ));

    onRecordRequestVerificationRequest().bind(Handler<RecordRequestVerificationRequestEvent>(
      func: (RecordRequestVerificationRequestEvent e) {
        registerEventCall('OnRecordRequestVerificationRequest');
        return e.next();
      },
      priority: -99999,
    ));

    onRecordConfirmVerificationRequest().bind(Handler<RecordConfirmVerificationRequestEvent>(
      func: (RecordConfirmVerificationRequestEvent e) {
        registerEventCall('OnRecordConfirmVerificationRequest');
        return e.next();
      },
      priority: -99999,
    ));

    onRecordRequestEmailChangeRequest().bind(Handler<RecordRequestEmailChangeRequestEvent>(
      func: (RecordRequestEmailChangeRequestEvent e) {
        registerEventCall('OnRecordRequestEmailChangeRequest');
        return e.next();
      },
      priority: -99999,
    ));

    onRecordConfirmEmailChangeRequest().bind(Handler<RecordConfirmEmailChangeRequestEvent>(
      func: (RecordConfirmEmailChangeRequestEvent e) {
        registerEventCall('OnRecordConfirmEmailChangeRequest');
        return e.next();
      },
      priority: -99999,
    ));

    onRecordRequestOTPRequest().bind(Handler<RecordCreateOTPRequestEvent>(
      func: (RecordCreateOTPRequestEvent e) {
        registerEventCall('OnRecordRequestOTPRequest');
        return e.next();
      },
      priority: -99999,
    ));

    onRecordAuthWithOTPRequest().bind(Handler<RecordAuthWithOTPRequestEvent>(
      func: (RecordAuthWithOTPRequestEvent e) {
        registerEventCall('OnRecordAuthWithOTPRequest');
        return e.next();
      },
      priority: -99999,
    ));

    onRecordsListRequest().bind(Handler<RecordsListRequestEvent>(
      func: (RecordsListRequestEvent e) {
        registerEventCall('OnRecordsListRequest');
        return e.next();
      },
      priority: -99999,
    ));

    onRecordViewRequest().bind(Handler<RecordRequestEvent>(
      func: (RecordRequestEvent e) {
        registerEventCall('OnRecordViewRequest');
        return e.next();
      },
      priority: -99999,
    ));

    onRecordCreateRequest().bind(Handler<RecordRequestEvent>(
      func: (RecordRequestEvent e) {
        registerEventCall('OnRecordCreateRequest');
        return e.next();
      },
      priority: -99999,
    ));

    onRecordUpdateRequest().bind(Handler<RecordRequestEvent>(
      func: (RecordRequestEvent e) {
        registerEventCall('OnRecordUpdateRequest');
        return e.next();
      },
      priority: -99999,
    ));

    onRecordDeleteRequest().bind(Handler<RecordRequestEvent>(
      func: (RecordRequestEvent e) {
        registerEventCall('OnRecordDeleteRequest');
        return e.next();
      },
      priority: -99999,
    ));

    onCollectionsListRequest().bind(Handler<CollectionsListRequestEvent>(
      func: (CollectionsListRequestEvent e) {
        registerEventCall('OnCollectionsListRequest');
        return e.next();
      },
      priority: -99999,
    ));

    onCollectionViewRequest().bind(Handler<CollectionRequestEvent>(
      func: (CollectionRequestEvent e) {
        registerEventCall('OnCollectionViewRequest');
        return e.next();
      },
      priority: -99999,
    ));

    onCollectionCreateRequest().bind(Handler<CollectionRequestEvent>(
      func: (CollectionRequestEvent e) {
        registerEventCall('OnCollectionCreateRequest');
        return e.next();
      },
      priority: -99999,
    ));

    onCollectionUpdateRequest().bind(Handler<CollectionRequestEvent>(
      func: (CollectionRequestEvent e) {
        registerEventCall('OnCollectionUpdateRequest');
        return e.next();
      },
      priority: -99999,
    ));

    onCollectionDeleteRequest().bind(Handler<CollectionRequestEvent>(
      func: (CollectionRequestEvent e) {
        registerEventCall('OnCollectionDeleteRequest');
        return e.next();
      },
      priority: -99999,
    ));

    onCollectionsImportRequest().bind(Handler<CollectionsImportRequestEvent>(
      func: (CollectionsImportRequestEvent e) {
        registerEventCall('OnCollectionsImportRequest');
        return e.next();
      },
      priority: -99999,
    ));

    onBatchRequest().bind(Handler<BatchRequestEvent>(
      func: (BatchRequestEvent e) {
        registerEventCall('OnBatchRequest');
        return e.next();
      },
      priority: -99999,
    ));
  }
}

/// newTestApp creates and initializes a test application instance.
///
/// It is the caller's responsibility to call app.cleanup() when the app is no longer needed.
Future<TestApp> newTestApp([String optTestDataDir = '']) {
  return newTestAppWithConfig(BaseAppConfig(
    dataDir: optTestDataDir,
    encryptionEnv: 'pb_test_env',
  ));
}

/// newTestAppWithConfig creates and initializes a test application instance
/// from the provided config.
///
/// If config.dataDir is not set it fallbacks to the default internal test data directory.
///
/// config.dataDir is cloned for each new test application instance.
///
/// It is the caller's responsibility to call app.cleanup() when the app is no longer needed.
Future<TestApp> newTestAppWithConfig(BaseAppConfig config) async {
  // clone the data directory (with a fallback to the default test data directory)
  final String tempDir = await tempDirClone(config.dataDir == '' ? testDataDir : config.dataDir);

  final TestApp t = TestApp._(
    BaseAppConfig(
      dataDir: tempDir,
      encryptionEnv: config.encryptionEnv,
      isDev: config.isDev,
      isolate: config.isolate,
    ),
  );

  // load data dir and db connections
  await t.bootstrap();

  // ensure that the Dao and DB configurations are properly loaded
  await t.db().newQuery('Select 1').execute();
  await t.auxDB().newQuery('Select 1').execute();

  // apply any missing migrations
  await t.runAllMigrations();

  // force disable request logs because the logs db call execute in a separate
  // isolate and it is possible to fail due to earlier api test completion.
  t.settings().logs.maxDays = 0;

  t._registerHooks();
  return t;
}

/// tempDirClone creates a new temporary directory copy from the
/// provided directory path.
///
/// It is the caller's responsibility to delete the tempDir
/// when the directory is no longer needed!
Future<String> tempDirClone(String dirToClone) async {
  final Directory tempDir = await Directory.systemTemp.createTemp('pb_test_');

  // copy everything from dirToClone to tempDir
  await _copyDir(Directory(dirToClone), tempDir);

  return tempDir.path;
}

Future<void> _copyDir(Directory src, Directory dest) async {
  await dest.create(recursive: true);

  await for (final FileSystemEntity item in src.list(followLinks: false)) {
    final String destPath = p.join(dest.path, p.basename(item.path));
    if (item is Directory) {
      await _copyDir(item, Directory(destPath));
    } else if (item is File) {
      await item.copy(destPath);
    }
  }
}
