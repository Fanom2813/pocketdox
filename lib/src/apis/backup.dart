// Ported from: apis/backup.go
// Ported from: apis/backup_create.go
// Ported from: apis/backup_upload.go
import 'dart:async';

import '../core/backup.dart';
import '../core/backup_create.dart';
import '../core/backup_restore.dart';
import '../core/base.dart';
import '../core/event_request.dart';
import '../core/json_load.dart';
import '../core/record_model.dart';
import '../core/record_model_superusers.dart';
import '../core/record_query.dart';
import '../core/record_tokens.dart';
import '../core/validators/validators.dart' as validators;
import '../tools/filesystem/filesystem.dart' as filesystem;
import '../tools/router/router.dart';
import '../tools/types/types.dart';
import '../tools/validation/validation.dart' as validation;
import 'middlewares.dart';
import 'middlewares_body_limit.dart';
import 'middlewares_rate_limit.dart' show isIPInList;

/// bindBackupApi registers the file api endpoints and the corresponding handlers.
void bindBackupApi(App app, RouterGroup<RequestEvent> rg) {
  final RouterGroup<RequestEvent> sub = rg.group('/backups');
  List<Handler<RequestEvent>> superuser() => <Handler<RequestEvent>>[requireSuperuserAuth()];

  sub.get('', backupsList).bind(superuser());
  sub.post('', backupCreate).bind(superuser());
  sub.post('/upload', backupUpload).bind(<Handler<RequestEvent>>[bodyLimit(0), requireSuperuserAuth()]);
  sub.get('/{key}', backupDownload); // relies on superuser file token
  sub.delete('/{key}', backupDelete).bind(superuser());
  sub.post('/{key}/restore', backupRestore).bind(superuser());
}

/// Runs [action] with the backups filesystem and closes it.
Future<T> _withBackups<T>(
  RequestEvent e,
  Future<T> Function(filesystem.System fsys) action, {
  Duration timeout = const Duration(seconds: 30),
  bool badRequest = false,
}) async {
  final filesystem.System fsys;
  try {
    fsys = e.app.newBackupsFilesystem();
  } on Exception catch (err) {
    const String msg = 'Failed to load backups filesystem.';
    throw badRequest ? e.badRequestError(msg, err) : e.internalServerError(msg, err);
  }
  try {
    return await action(fsys).timeout(timeout);
  } finally {
    await fsys.close();
  }
}

Future<void> backupsList(RequestEvent e) => _withBackups(e, badRequest: true, (filesystem.System fsys) async {
  final List<filesystem.ListObject> backups;
  try {
    backups = await fsys.list('');
  } on Exception catch (err) {
    throw e.badRequestError('Failed to retrieve backup items. Raw error: \n$err');
  }
  e.json(200, <Map<String, Object?>>[
    for (final filesystem.ListObject obj in backups)
      <String, Object?>{'modified': DateTimeValue(obj.modTime), 'key': obj.key, 'size': obj.size},
  ]);
});

Future<void> backupDownload(RequestEvent e) async {
  const String denied = 'Insufficient permissions to access the resource.';
  final Record auth;
  try {
    auth = e.app.findAuthRecordByToken(e.uri.queryParameters['token'] ?? '', <String>[tokenTypeFile]);
  } on Exception catch (err) {
    throw e.forbiddenError(denied, err);
  }
  if (!auth.isSuperuser()) throw e.forbiddenError(denied);

  final List<String> allowedIPs = e.app.settings().superuserIPs;
  if (allowedIPs.isNotEmpty && !isIPInList(allowedIPs, e.realIP())) throw e.forbiddenError(denied);

  final String key = e.pathValue('key');
  await _withBackups(
    e,
    timeout: const Duration(minutes: 10),
    // without the path prefix (if any)
    (filesystem.System fsys) => fsys.serve(e.response, e.request, key, key.split('/').last),
  );
}

Future<void> backupDelete(RequestEvent e) => _withBackups(e, (filesystem.System fsys) async {
  final String key = e.pathValue('key');
  if (key != '' && activeBackupName(e.app) == key) {
    throw e.badRequestError('The backup is currently being used and cannot be deleted.');
  }
  try {
    await fsys.delete(key);
  } on Exception catch (err) {
    throw e.badRequestError('Invalid or already deleted backup file. Raw error: \n$err');
  }
  e.noContent(204);
});

Future<void> backupRestore(RequestEvent e) async {
  if (hasActiveBackup(e.app)) {
    throw e.badRequestError('Try again later - another backup/restore process has already been started.');
  }

  final App app = e.app;
  final String key = e.pathValue('key');
  await _withBackups(e, (filesystem.System fsys) async {
    const String missing = 'Missing or invalid backup file.';
    final bool exists;
    try {
      exists = await fsys.exists(key);
    } on Exception catch (err) {
      throw e.badRequestError(missing, err);
    }
    if (!exists) throw e.badRequestError(missing);
  });

  // give some optimistic time to write the response before restarting the app
  Timer(const Duration(seconds: 1), () async {
    try {
      await app.restoreBackup(key);
    } catch (err) {
      app.logger().error('Failed to restore backup', <Object?>['key', key, 'error', '$err']);
    }
  });
  e.noContent(204);
}

// -------------------------------------------------------------------

final RegExp _backupNameRegex = RegExp(r'^[a-z0-9_-]+\.zip$');

const String _loadError = 'An error occurred while loading the submitted data.';
const String _validateError = 'An error occurred while validating the submitted data.';

Future<void> backupCreate(RequestEvent e) async {
  if (hasActiveBackup(e.app)) {
    throw e.badRequestError('Try again later - another backup/restore process has already been started');
  }

  final String name;
  try {
    name = JsonObject(e.bindBody()).string('name', '');
  } on Exception catch (err) {
    throw e.badRequestError(_loadError, err);
  }

  Future<void> checkUniqueName(Object? value) async {
    if (value == '') return; // nothing to check
    final filesystem.System fsys = e.app.newBackupsFilesystem();
    try {
      if (!await fsys.exists(name)) return;
    } on Exception {
      // same as an existing one
    } finally {
      await fsys.close();
    }
    throw const validation.ValidationError(
      'validation_backup_name_exists',
      'The backup file name is invalid or already exists.',
    );
  }

  try {
    await validation.validateAll(<validation.Field>[
      validation.Field('name', name, <validation.Rule>[
        const validation.Length(1, 150),
        validation.Match(_backupNameRegex),
        validation.By(checkUniqueName),
      ]),
    ]);
  } on Exception catch (err) {
    throw e.badRequestError(_validateError, err);
  }

  try {
    await e.app.createBackup(name);
  } on Exception catch (err) {
    throw e.badRequestError('Failed to create backup.', err);
  }

  // we don't retrieve the generated backup file because it may not be
  // available yet due to the eventually consistent nature of some S3 providers
  e.noContent(204);
}

Future<void> backupUpload(RequestEvent e) async {
  final filesystem.System fsys = e.app.newBackupsFilesystem();
  try {
    final filesystem.File? file = e.uploadedFiles('file').firstOrNull;

    Future<void> checkUniqueName(Object? value) async {
      if (file == null) return; // nothing to check
      try {
        // note: we use the original name because that is what we upload
        if (!await fsys.exists(file.originalName)) return;
      } on Exception {
        // same as an existing one
      }
      throw const validation.ValidationError(
        'validation_backup_name_exists',
        'Backup file with the specified name already exists.',
      );
    }

    try {
      await validation.validateAll(<validation.Field>[
        validation.Field('file', file, <validation.Rule>[
          validation.required,
          validation.By(validators.uploadedFileMimeType(const <String>['application/zip'])),
          validation.By(checkUniqueName),
        ]),
      ]);
    } on Exception catch (err) {
      throw e.badRequestError(_validateError, err);
    }

    try {
      await fsys.uploadFile(file!, file.originalName);
    } on Exception catch (err) {
      throw e.badRequestError('Failed to upload backup.', err);
    }

    // we don't retrieve the generated backup file because it may not be
    // available yet due to the eventually consistent nature of some S3 providers
    e.noContent(204);
  } finally {
    await fsys.close();
  }
}
