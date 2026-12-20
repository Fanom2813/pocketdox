// Ported from: core/backup_restore.go
import 'dart:io';

import 'package:path/path.dart' as p;

import '../tools/archive/extract.dart';
import '../tools/cast.dart';
import '../tools/errors.dart';
import '../tools/filesystem/filesystem.dart' as filesystem;
import '../tools/osutils/dir.dart';
import '../tools/security/random.dart';
import 'backup.dart';
import 'base.dart';
import 'events.dart';

extension AppBackupRestore on BaseApp {
  /// RestoreBackup restores the backup with the specified name and restarts
  /// the current running application process.
  ///
  /// NB! This feature is experimental and currently is expected to work only on UNIX based systems.
  ///
  /// To safely perform the restore it is recommended to have free disk space
  /// for at least 2x the size of the restored pb_data backup.
  ///
  /// The performed steps are:
  ///
  ///  1. Download the backup with the specified name in a temp location
  ///     (this is in case of S3; otherwise the local zip is used directly)
  ///
  ///  2. Extract the backup in a temp directory inside the app "pb_data"
  ///     (eg. "pb_data/.pb_temp_to_delete/pb_restore").
  ///
  ///  3. Move the current app "pb_data" content (excluding the local backups and the special temp dir)
  ///     under another temp sub dir that will be deleted on the next app start up
  ///     (eg. "pb_data/.pb_temp_to_delete/old_pb_data").
  ///     This is because on some environments it may not be allowed
  ///     to delete the currently open "pb_data" files.
  ///
  ///  4. Move the extracted dir content to the app "pb_data".
  ///
  ///  5. Restart the app (on successful app bootstrap it will also remove the old pb_data).
  ///
  /// If a failure occur during the restore process the dir changes are reverted.
  ///
  /// Note that if your pb_data has custom network mounts as subdirectories, then
  /// it is possible the restore to fail during the rename operations.
  Future<void> restoreBackup(String name) async {
    // all isolates of the server see this lock
    if (!sharedStore().lock(storeKeyActiveBackup, isolate, name)) throw errActiveBackup;
    try {
      final BackupEvent event = BackupEvent()
        ..app = this
        ..name = name
        // default root dir entries to exclude from the backup restore
        ..exclude = <String>[localBackupsDirName, localTempDirName, localAutocertCacheDirName, lostFoundDirName];
      await onBackupRestore().trigger(event, (BackupEvent e) => _restore(e, name));
    } finally {
      sharedStore().unlock(storeKeyActiveBackup);
    }
  }
}

Future<void> _restore(BackupEvent e, String name) async {
  if (Platform.isWindows) throw const MessageException('restore is not supported on Windows');

  // make sure that the special temp directory exists
  // note: it needs to be inside the current pb_data to avoid "cross-device link" errors
  final String dataDir = e.app.dataDir();
  final String localTempDir = p.join(dataDir, localTempDirName);
  try {
    await Directory(localTempDir).create(recursive: true);
  } on FileSystemException catch (err) {
    throw MessageException('failed to create a temp dir: $err', err);
  }

  final Directory extractedDataDir = Directory(p.join(localTempDir, 'pb_restore_${pseudorandomString(8)}'));
  final filesystem.System fsys = e.app.newBackupsFilesystem();
  try {
    if (!await _exists(fsys, name)) {
      throw MessageException('missing or invalid backup file ${goQuote(name)} to restore');
    }

    // extract the zip
    if (e.app.settings().backups.s3.enabled) {
      await _extractRemote(e, fsys, name, localTempDir, extractedDataDir.path);
    } else {
      await extract(p.join(dataDir, localBackupsDirName, p.basename(name)), extractedDataDir.path);
    }

    // ensure that at least a database file exists
    final String extractedDB = p.join(extractedDataDir.path, dataDBFilename);
    if (await FileSystemEntity.type(extractedDB) == FileSystemEntityType.notFound) {
      throw MessageException('data.db file is missing or invalid: stat $extractedDB: no such file or directory');
    }

    final String oldTempDataDir = p.join(localTempDir, 'old_pb_data_${pseudorandomString(8)}');

    // move the current pb_data content to a special temp location
    // that will hold the old data between dirs replace
    // (the temp dir will be automatically removed on the next app start),
    // and then the extracted archive content to the app's pb_data
    await _move(e, <(String, String, String)>[
      (dataDir, oldTempDataDir, 'failed to move the current pb_data content to a temp location'),
      (extractedDataDir.path, dataDir, 'failed to move the extracted archive content to pb_data'),
    ]);

    // restart the app
    try {
      await e.app.restart();
    } catch (err) {
      await _move(e, <(String, String, String)>[
        (dataDir, extractedDataDir.path, 'failed to revert the extracted dir change'),
        (oldTempDataDir, dataDir, 'failed to revert old pb_data dir change'),
      ]);
      throw MessageException('failed to restart the app process: $err', err);
    }
  } finally {
    await fsys.close();
    if (await extractedDataDir.exists()) await extractedDataDir.delete(recursive: true);
  }
}

Future<void> _extractRemote(BackupEvent e, filesystem.System fsys, String name, String tempDir, String dest) async {
  final File tempZip = File(p.join(tempDir, 'pb_restore_zip${pseudorandomString(8)}'));
  try {
    final filesystem.Reader br = await fsys.getReader(name);
    try {
      await br.open().pipe(tempZip.openWrite());
    } finally {
      await br.close();
    }
    await extract(tempZip.path, dest);
  } finally {
    // remove the temp zip file since we no longer need it
    try {
      await tempZip.delete();
    } on FileSystemException catch (err) {
      e.app.logger().warn('[RestoreBackup] Failed to remove the temp zip backup file', <Object?>[
        'file',
        tempZip.path,
        'error',
        err,
      ]);
    }
  }
}

Future<bool> _exists(filesystem.System fsys, String name) async {
  try {
    return await fsys.exists(name);
  } on Exception {
    return false;
  }
}

/// Moves the content of dirs (from, to, error message) while nobody else can write in the databases.
Future<void> _move(BackupEvent e, List<(String, String, String)> moves) => e.app.runInTransaction(
  (App txApp) => txApp.auxRunInTransaction((App txApp) async {
    for (final (String from, String to, String message) in moves) {
      try {
        await moveDirContent(from, to, e.exclude);
      } catch (err) {
        throw MessageException('$message: $err', err);
      }
    }
  }),
);
