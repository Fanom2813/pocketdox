// Ported from: apis/file.go
import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:dox_core/dox_core.dart' show Dox;
import 'package:pocketdox/app/http/middleware/rate_limit.middleware.dart';
import 'package:pocketdox/app/services/record_helpers.service.dart';
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/errors.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/core/field_file.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/core/record_model_superusers.dart';
import 'package:pocketdox/src/core/record_tokens.dart';
import 'package:pocketdox/src/native/shared.dart';
import 'package:pocketdox/src/tools/filesystem/filesystem.dart' as filesystem;

const Set<String> _imageContentTypes = <String>{'image/png', 'image/jpg', 'image/jpeg', 'image/gif', 'image/webp'};
const List<String> _defaultThumbSizes = <String>['100x100'];

int _positiveEnv(String key, int fallback) {
  final int v = int.tryParse(Platform.environment[key] ?? '') ?? 0;
  return v > 0 ? v : fallback;
}

/// Lets only so many tasks run at the same time. The others wait in line for [maxWait].
class _Semaphore {
  _Semaphore(this._free, this.maxWait);

  int _free;
  final Duration maxWait;
  final Queue<Completer<void>> _line = Queue<Completer<void>>();

  Future<T> run<T>(Future<T> Function() task) async {
    if (_free > 0) {
      _free--;
    } else {
      final Completer<void> turn = Completer<void>();
      _line.add(turn);
      await turn.future.timeout(
        maxWait,
        onTimeout: () {
          // the turn can come in the same moment
          if (_line.remove(turn)) throw const AppError('context deadline exceeded');
        },
      );
    }
    try {
      return await task();
    } finally {
      if (_line.isEmpty) {
        _free++;
      } else {
        _line.removeFirst().complete();
      }
    }
  }
}

/// /api/files
class FileController {
  /// thumbGenSem is a semaphore to prevent too much concurrent
  /// requests generating new thumbs at the same time. Each isolate has its part of the workers.
  late final _Semaphore _thumbGenSem = _Semaphore(
    // the value is arbitrary chosen and may change in the future
    (_positiveEnv('PB_THUMBS_MAX_WORKERS', Platform.numberOfProcessors + 2) / Dox().isolateCount).ceil(),
    // the maximum waiting time for starting a new thumb generation process.
    Duration(seconds: _positiveEnv('PB_THUMBS_MAX_WAIT', 60)),
  );

  /// The currently pending thumb generation processes.
  final Map<String, Future<void>> _thumbGenPending = <String, Future<void>>{};

  Future<void> token(RequestEvent e) async {
    // extra check for just in case the handler is called in a different context
    final Record? auth = e.auth;
    if (auth == null) throw e.unauthorizedError('Missing auth context.');

    final FileTokenRequestEvent event = FileTokenRequestEvent(e)
      ..token = auth.newFileToken()
      ..record = auth;
    await e.app
        .onFileTokenRequest()
        .trigger(
          event,
          (FileTokenRequestEvent e) =>
              execAfterSuccessTx(e.app, () => e.json(200, <String, String>{'token': e.token})),
        );
  }

  Future<void> download(RequestEvent e) async {
    final Collection collection;
    final Record record;
    final String recordId = e.pathValue('recordId');
    if (recordId == '') throw e.notFoundError();
    try {
      collection = e.app.findCachedCollectionByNameOrId(e.pathValue('collection'));
      record = e.app.findRecordById(collection, recordId);
    } on Exception catch (err) {
      throw e.notFoundError('', err);
    }

    final String filename = e.pathValue('filename');
    final FileField? fileField = record.findFileFieldByFile(filename);
    if (fileField == null) throw e.notFoundError();

    final Map<String, String> query = e.uri.queryParameters;

    // check whether the request is authorized to view the protected file
    if (fileField.protected && !_canAccess(e, record, query['token'] ?? '')) {
      throw e.notFoundError('', const AppError('insufficient permissions to access the file resource'));
    }

    String baseFilesPath = record.baseFilesPath();

    // fetch the original view file field related record
    if (collection.isView()) {
      try {
        baseFilesPath = e.app.findRecordByViewFile(collection.id, fileField.name, filename).baseFilesPath();
      } on Exception catch (err) {
        throw e.notFoundError('', AppError('failed to fetch view file field record: $err', err));
      }
    }

    final filesystem.System fsys;
    try {
      fsys = e.app.newFilesystem();
    } on Exception catch (err) {
      throw e.internalServerError('Filesystem initialization failure.', err);
    }

    try {
      final String originalPath = '$baseFilesPath/$filename';
      final FileDownloadRequestEvent event = FileDownloadRequestEvent(e)
        ..collection = collection
        ..record = record
        ..fileField = fileField
        ..servedPath = originalPath
        ..servedName = filename;

      // check for valid thumb size param
      final String thumbSize = query['thumb'] ?? '';
      if (thumbSize != '' && (_defaultThumbSizes.contains(thumbSize) || fileField.thumbs.contains(thumbSize))) {
        // extract the original file meta attributes and check it existence
        final filesystem.Attributes attrs;
        try {
          attrs = await fsys.attributes(originalPath);
        } on Exception catch (err) {
          throw e.notFoundError('', err);
        }

        // check if it is an image
        if (_imageContentTypes.contains(attrs.contentType)) {
          // add thumb size as file suffix
          final String name = '${thumbSize}_$filename';
          final String path = '$baseFilesPath/thumbs_$filename/$name';
          try {
            // create a new thumb if it doesn't exist
            if (!await fsys.exists(path)) await _createThumb(e.app, fsys, originalPath, path, thumbSize);
            event
              ..servedName = name
              ..servedPath = path;
          } on Exception catch (err) {
            e.app.logger().warn('Fallback to original - failed to create thumb $name', <Object?>[
              'error',
              err,
              'original',
              originalPath,
              'thumb',
              path,
            ]);
            // fallback to the original
            event.thumbError = err;
          }
        }
      }

      if (thumbSize != '' && event.thumbError == null && event.servedPath == originalPath) {
        event.thumbError = AppError('the thumb size "$thumbSize" or the original file format are not supported');
      }

      // clickjacking shouldn't be a concern when serving uploaded files,
      // so it safe to unset the global X-Frame-Options to allow files embedding
      // (note: it is out of the hook to allow users to customize the behavior)
      e.response.header().del('X-Frame-Options');

      await e.app.onFileDownloadRequest().trigger(event, (FileDownloadRequestEvent e) async {
        try {
          await execAfterSuccessTx(e.app, () => fsys.serve(e.response, e.request, e.servedPath, e.servedName));
        } on Exception catch (err) {
          throw e.notFoundError('', err);
        }
      });
    } finally {
      await fsys.close();
    }
  }

  bool _canAccess(RequestEvent e, Record record, String token) {
    Record? authRecord;
    try {
      authRecord = e.app.findAuthRecordByToken(token, <String>[tokenTypeFile]);
    } on Exception {
      // a guest
    }

    // reset the auth state if it is superuser and it is not whitelisted
    // (not critical because file tokens are short-lived but checked nonetheless as an extra precaution)
    if (authRecord != null && authRecord.isSuperuser()) {
      final List<String> allowedIPs = e.app.settings().superuserIPs;
      if (allowedIPs.isNotEmpty && !isIPInList(allowedIPs, e.realIP())) authRecord = null;
    }

    // create a shallow copy of the cached request data and adjust it to the current auth record (if any)
    final RequestInfo info = e.requestInfo().withContext(
      requestInfoContextProtectedFile,
      auth: authRecord,
      changeAuth: true,
    );
    try {
      return e.app.canAccessRecord(record, info, record.collection().viewRule);
    } on Exception {
      return false;
    }
  }

  /// Requests for the same new thumb wait for one process, also the ones of other isolates.
  Future<void> _createThumb(
    App app,
    filesystem.System fsys,
    String originalPath,
    String thumbPath,
    String thumbSize,
  ) =>
      _thumbGenPending[thumbPath] ??= _createThumbOnce(app, fsys, originalPath, thumbPath, thumbSize)
          // (no arrow function: it would return the removed future, which would then wait for itself)
          .whenComplete(() {
            unawaited(_thumbGenPending.remove(thumbPath));
          });

  Future<void> _createThumbOnce(
    App app,
    filesystem.System fsys,
    String originalPath,
    String thumbPath,
    String thumbSize,
  ) async {
    final SharedStore store = app.sharedStore();
    final String key = '@thumb:$thumbPath';
    // the other isolate can wait for a worker and then make the thumb
    final Duration maxWait = _thumbGenSem.maxWait * 2;
    final Stopwatch watch = Stopwatch()..start();
    while (!store.lock(key, app.isolate)) {
      if (watch.elapsed > maxWait) throw const AppError('context deadline exceeded');
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    try {
      // it can be there now, from another isolate
      if (await fsys.exists(thumbPath)) return;
      await _thumbGenSem.run(() => fsys.createThumb(originalPath, thumbPath, thumbSize));
    } finally {
      store.unlock(key);
    }
  }
}
