// Ported from: core/field_file.go
import 'dart:async';
import 'dart:convert';

import '../tools/filesystem/filesystem.dart' as filesystem;
import '../tools/list/list.dart';
import '../tools/validation/validation.dart' as validation;
import 'base.dart';
import 'collection_model.dart';
import 'db_tx.dart';
import 'errors.dart';
import 'field.dart';
import 'field_text.dart';
import 'json_load.dart';
import 'record_model.dart';
import 'record_query.dart';
import 'validators/validators.dart' as validators;

const String fieldTypeFile = 'file';

const int defaultFileFieldMaxSize = 5 << 20;

final RegExp _looseFilenameRegex = RegExp(r'^[^\./\\][^/\\]+$');

const String _deletedFilesPrefix = '${internalCustomFieldKeyPrefix}_deletedFilesPrefix_';
const String _uploadedFilesPrefix = '${internalCustomFieldKeyPrefix}_uploadedFilesPrefix_';

/// FileField defines "file" type field for managing record file(s).
///
/// Only the file name is stored as part of the record value.
/// New files (aka. files to upload) are expected to be of [filesystem.File].
///
/// If MaxSelect is not set or <= 1, then the field value is expected to be a single record id.
///
/// If MaxSelect is > 1, then the field value is expected to be a slice of record ids.
///
/// The respective zero record field value is either empty string (single) or empty string slice (multiple).
///
/// ---
///
/// The following additional setter keys are available:
///
/// - "fieldName+" - append one or more files to the existing record one.
/// - "+fieldName" - prepend one or more files to the existing record one.
/// - "fieldName-" - delete one or more files from the existing record one.
class FileField extends Field
    implements MultiValuer, GetterFinder, SetterFinder, RecordInterceptor, MaxBodySizeCalculator {
  /// MaxSize specifies the maximum size of a single uploaded file (in bytes and up to 2^53-1).
  ///
  /// If zero, a default limit of 5MB is applied.
  int maxSize = 0;

  /// MaxSelect specifies the max allowed files.
  ///
  /// For multiple files the value must be > 1, otherwise fallbacks to single (default).
  int maxSelect = 0;

  /// MimeTypes specifies an optional list of the allowed file mime types.
  ///
  /// Leave it empty to disable the validator.
  List<String> mimeTypes = <String>[];

  /// Thumbs specifies an optional list of the supported thumbs for image based files.
  ///
  /// Each entry must be in one of the following formats:
  ///
  /// - WxH  (eg. 100x300) - crop to WxH viewbox (from center)
  /// - WxHt (eg. 100x300t) - crop to WxH viewbox (from top)
  /// - WxHb (eg. 100x300b) - crop to WxH viewbox (from bottom)
  /// - WxHf (eg. 100x300f) - fit inside a WxH viewbox (without cropping)
  /// - 0xH  (eg. 0x300)    - resize to H height preserving the aspect ratio
  /// - Wx0  (eg. 100x0)    - resize to W width preserving the aspect ratio
  List<String> thumbs = <String>[];

  /// Protected indicates whether the users must provide a special file token to access the file.
  ///
  /// Note that by default all files are publicly accessible.
  ///
  /// For the majority of the cases this is fine because by default
  /// all file names have random part appended to their name which
  /// need to be known by the user before accessing the file.
  bool protected = false;

  @override
  String type() => fieldTypeFile;

  @override
  bool isMultiple() => maxSelect > 1;

  @override
  String columnType(App app) => isMultiple() ? "JSON DEFAULT '[]' NOT NULL" : "TEXT DEFAULT '' NOT NULL";

  @override
  void loadOptions(JsonObject o) {
    super.loadOptions(o);
    maxSize = o.integer('maxSize', maxSize);
    maxSelect = o.integer('maxSelect', maxSelect);
    mimeTypes = o.strings('mimeTypes', mimeTypes);
    thumbs = o.strings('thumbs', thumbs);
    protected = o.boolean('protected', protected);
  }

  @override
  Map<String, Object?> options() => <String, Object?>{
    ...super.options(),
    'maxSize': maxSize,
    'maxSelect': maxSelect,
    'mimeTypes': mimeTypes,
    'thumbs': thumbs,
    'protected': protected,
  };

  @override
  Object? prepareValue(Record record, Object? raw) => _normalizeValue(raw);

  @override
  Object? driverValue(Record record) {
    final List<Object> files = _toSliceValue(record.getRaw(name));
    if (isMultiple()) return jsonEncode(files.map(_fileName).toList());
    return files.isEmpty ? '' : _fileName(files.last);
  }

  @override
  FutureOr<void> validateSettings(App app, Collection collection) => validation.validateAll(<validation.Field>[
    ...commonSettingsRules(),
    validation.Field('maxSelect', maxSelect, const <validation.Rule>[
      validation.Min(0),
      validation.Max(maxSafeJSONInt),
    ]),
    validation.Field('maxSize', maxSize, const <validation.Rule>[validation.Min(0), validation.Max(maxSafeJSONInt)]),
    validation.Field('thumbs', thumbs, <validation.Rule>[
      validation.Each(<validation.Rule>[
        const validation.NotIn(<String>['0x0', '0x0t', '0x0b', '0x0f']),
        validation.Match(filesystem.thumbSizeRegex),
      ]),
    ]),
  ]);

  @override
  FutureOr<void> validateValue(App app, Record record) {
    final List<Object> files = _toSliceValue(record.getRaw(name));
    if (files.isEmpty) {
      if (required) throw validation.errRequired;
      return null; // nothing to check
    }

    // validate existing and disallow new plain text filenames submission
    // (new files must be [filesystem.File])
    // ---
    final List<String> existing = files.whereType<String>().toList();
    if (existing.isNotEmpty) {
      final List<Object> added = _excludeFiles(existing, _toSliceValue(_latestOldValue(app, record)));
      if (added.isNotEmpty) {
        throw validation.ValidationError(
          'validation_invalid_file',
          'Invalid new files: {{.invalidFiles}}.',
          params: <String, Object?>{
            'invalidFiles': <String>[
              for (final Object a in added) _fileName(a).length > 250 ? _fileName(a).substring(0, 250) : _fileName(a),
            ],
          },
        );
      }
    }

    if (files.length > _maxSelect) {
      throw validation.ValidationError(
        'validation_too_many_files',
        'The maximum allowed files is {{.maxSelect}}',
        params: <String, Object?>{'maxSelect': _maxSelect},
      );
    }

    // validate uploaded
    // ---
    final List<filesystem.File> uploads = files.whereType<filesystem.File>().toList();
    return uploads.isEmpty ? null : _validateUploads(uploads);
  }

  Future<void> _validateUploads(List<filesystem.File> uploads) async {
    for (final filesystem.File upload in uploads) {
      // loosely check the filename just in case it was manually changed after the normalization
      const validation.Length(1, 150).validate(upload.name);
      validation.Match(_looseFilenameRegex).validate(upload.name);

      // check size
      await validators.uploadedFileSize(_maxSize)(upload);

      // check type
      if (mimeTypes.isNotEmpty) await validators.uploadedFileMimeType(mimeTypes)(upload);
    }
  }

  int get _maxSize => maxSize <= 0 ? defaultFileFieldMaxSize : maxSize;

  int get _maxSelect => maxSelect <= 1 ? 1 : maxSelect;

  @override
  int calculateMaxBodySize() => _maxSize * _maxSelect;

  // Interceptors
  // -------------------------------------------------------------------

  // @todo note to self: consider moving the files handling out of the interceptor
  @override
  FutureOr<void> intercept(App app, Record record, String actionName, FutureOr<void> Function() actionFunc) =>
      switch (actionName) {
        interceptorActionCreateExecute || interceptorActionUpdateExecute => _interceptExecute(app, record, actionFunc),
        interceptorActionAfterCreateError || interceptorActionAfterUpdateError => _interceptError(
          app,
          record,
          actionFunc,
        ),
        interceptorActionAfterCreate || interceptorActionAfterUpdate => _interceptSuccess(app, record, actionFunc),
        _ => actionFunc(),
      };

  Future<void> _interceptExecute(App app, Record record, FutureOr<void> Function() actionFunc) async {
    final Object? oldValue = _latestOldValue(app, record);
    await _processFilesToUpload(app, record);
    try {
      await actionFunc();
    } catch (err, st) {
      Object? cleanupErr;
      try {
        await _afterRecordExecuteFailure(app, record);
      } catch (e) {
        cleanupErr = e;
      }
      Error.throwWithStackTrace(joinErrors(<Object?>[err, cleanupErr])!, st);
    }
    _rememberFilesToDelete(record, oldValue);
    _afterRecordExecuteSuccess(record);
  }

  Future<void> _interceptError(App app, Record record, FutureOr<void> Function() actionFunc) async {
    // when in transaction we assume that the error was handled by afterRecordExecuteFailure
    if (!app.isTransactional()) {
      try {
        await _deleteNewlyUploadedFiles(app, record);
      } catch (e) {
        app.logger().warn('Failed to cleanup all new files after record commit failure', <Object?>['error', e]);
      }
      record.setRaw('$_deletedFilesPrefix$name', null);

      if (record.isNew()) {
        // try to delete the record directory if there are no other files
        //
        // note: executed only on create failure to avoid accidentally
        // deleting a concurrently updating directory due to the
        // eventual consistent nature of some storage providers
        try {
          await _deleteEmptyRecordDir(app, record);
        } catch (e) {
          app.logger().warn('Failed to delete empty dir after new record commit failure', <Object?>['error', e]);
        }
      }
    }
    await actionFunc();
  }

  FutureOr<void> _interceptSuccess(App app, Record record, FutureOr<void> Function() actionFunc) {
    record.setRaw('$_uploadedFilesPrefix$name', null);
    final Object? marked = record.getRaw('$_deletedFilesPrefix$name');
    if (marked is! List<String> || marked.isEmpty) return actionFunc();
    return _processFilesToDelete(app, record, marked).then((_) => actionFunc());
  }

  Object? _latestOldValue(App app, Record record) {
    if (!record.isNew()) {
      try {
        return app.findRecordById(record.collection(), record.lastSavedPK()! as String).getRaw(name);
      } on Exception {
        // use the original one
      }
    }
    return record.originalRaw(name);
  }

  void _afterRecordExecuteSuccess(Record record) {
    final Object? before = record.getRaw('$_uploadedFilesPrefix$name');
    final List<filesystem.File> uploaded = <filesystem.File>[if (before is List<filesystem.File>) ...before];

    // replace the uploaded file objects with their plain string names
    final List<Object> value = _toSliceValue(record.getRaw(name));
    uploaded.addAll(value.whereType<filesystem.File>());
    setValue(record, value.map(_fileName).toList());
    record.setRaw('$_uploadedFilesPrefix$name', uploaded);
  }

  Future<void> _afterRecordExecuteFailure(App app, Record record) async {
    final List<String> toDelete = <String>[
      for (final filesystem.File f in _toSliceValue(record.getRaw(name)).whereType<filesystem.File>()) f.name,
    ];
    // delete previously uploaded files
    final (List<String> failed, Object? err) = await _deleteFilesByNamesList(app, record, toDelete);
    if (failed.isNotEmpty) {
      app.logger().warn('Failed to cleanup the new uploaded file after record db write failure', <Object?>[
        'error',
        err,
        'failedToDelete',
        failed,
      ]);
    }
    if (err != null) throw err;
  }

  void _validateRecordForFilesOP(App app, Record record) {
    // ensure that the existing id/dir is not changed
    if (!record.isNew()) return;

    Never fail(Object e) => throw validation.ValidationErrors(<String, Object?>{fieldNameId: e});

    if (record.id == '') {
      fail(const validation.ValidationError('validation_missing_id', 'The record id is missing.'));
    }
    // validate the id format before to ensure that it is safe to be used as a directory name
    final Field? idField = record.collection().fields.getByName(fieldNameId);
    if (idField is! TextField) fail(const AppError('expect TextField instance for the id field'));
    try {
      idField.validatePlainValue(record.id);
      validators.uniqueId(app.db(), record.tableName())(record.id);
    } on Exception catch (e) {
      fail(e);
    }
  }

  Future<void> _deleteEmptyRecordDir(App app, Record record) => app.runInTransaction((App txApp) async {
    _validateRecordForFilesOP(txApp, record);
    final filesystem.System fsys = txApp.newFilesystem();
    try {
      final String dir = record.baseFilesPath();
      if (!await fsys.isEmptyDir(dir)) return; // no-op
      await _deleteIfExists(fsys, dir);
    } finally {
      await fsys.close();
    }
  });

  static Future<void> _deleteIfExists(filesystem.System fsys, String path) async {
    try {
      await fsys.delete(path);
    } on filesystem.NotFoundException {
      // already deleted
    }
  }

  void _rememberFilesToDelete(Record record, Object? oldValue) {
    final List<String> old = _toSliceValue(oldValue).whereType<String>().toList();
    final List<String> current = _toSliceValue(record.getRaw(name)).whereType<String>().toList();
    final Object? marked = record.getRaw('$_deletedFilesPrefix$name');
    record.setRaw('$_deletedFilesPrefix$name', <String>[
      if (marked is List<String>) ...marked,
      ..._excludeFiles(old, current).map(_fileName),
    ]);
  }

  Future<void> _processFilesToDelete(App app, Record record, List<String> marked) async {
    _validateRecordForFilesOP(app, record);
    // note: a file that is in use again must stay
    final List<String> current = _toSliceValue(record.getRaw(name)).whereType<String>().toList();
    final (List<String> failed, Object? err) = await _deleteFilesByNamesList(
      app,
      record,
      _excludeFiles(marked, current).map(_fileName).toList(),
    );
    record.setRaw('$_deletedFilesPrefix$name', failed);
    if (err != null) throw err;
  }

  Future<void> _processFilesToUpload(App app, Record record) async {
    final List<filesystem.File> uploads = _toSliceValue(record.getRaw(name)).whereType<filesystem.File>().toList();
    if (uploads.isEmpty) return;

    _validateRecordForFilesOP(app, record);

    final filesystem.System fsys = app.newFilesystem();
    final String baseFilesPath = record.baseFilesPath();
    final List<String> succeeded = <String>[]; // list of uploaded file names
    try {
      for (final filesystem.File upload in uploads) {
        try {
          await fsys.uploadFile(upload, '$baseFilesPath/${upload.name}');
          succeeded.add(upload.name);
        } on Exception catch (e) {
          // for now stop on the first error since we currently don't allow partial uploads
          // cleanup - try to delete the successfully uploaded files (if any)
          final (_, Object? cleanupErr) = await _deleteFilesByNamesList(app, record, succeeded);
          final Object all = joinErrors(<Object?>[AppError('"${upload.name}": $e', e), cleanupErr])!;
          throw AppError('failed to upload all files: $all', all);
        }
      }
    } finally {
      await fsys.close();
    }
  }

  Future<void> _deleteNewlyUploadedFiles(App app, Record record) async {
    final Object? uploaded = record.getRaw('$_uploadedFilesPrefix$name');
    if (uploaded is! List<filesystem.File> || uploaded.isEmpty) return;
    final (List<String> _, Object? err) = await _deleteFilesByNamesList(app, record, <String>[
      for (final filesystem.File f in uploaded) f.name,
    ]);
    if (err != null) throw err;
    record.setRaw('$_uploadedFilesPrefix$name', null);
  }

  /// deleteFiles deletes a list of record files by their names.
  /// Returns the failed/remaining files.
  Future<(List<String>, Object?)> _deleteFilesByNamesList(App app, Record record, List<String> filenames) async {
    if (filenames.isEmpty) return (const <String>[], null); // nothing to delete
    try {
      _validateRecordForFilesOP(app, record);
    } on Exception catch (e) {
      return (filenames, e);
    }

    final filesystem.System fsys = app.newFilesystem();
    final List<String> remaining = <String>[];
    final List<Object> failures = <Object>[];
    try {
      final String base = record.baseFilesPath();
      for (final String filename in filenames.toSet()) {
        if (filename == '' || filename.contains('/') || filename.contains(r'\')) continue; // not a plain filename
        try {
          await _deleteIfExists(fsys, '$base/$filename');
        } on Exception catch (e) {
          // store the delete error
          remaining.add(filename);
          failures.add(AppError('file "$filename": $e', e));
          continue;
        }
        // try to delete the related file thumbs (if any)
        final List<Object> thumbsErr = await fsys.deletePrefix('$base/thumbs_$filename/');
        if (thumbsErr.isNotEmpty) {
          app.logger().warn('Failed to delete file thumbs', <Object?>['error', joinErrors(thumbsErr)]);
        }
      }
    } finally {
      await fsys.close();
    }
    if (failures.isEmpty) return (const <String>[], null);
    final Object all = joinErrors(failures)!;
    return (remaining, AppError('failed to delete all files: $all', all));
  }

  // -------------------------------------------------------------------

  @override
  GetterFunc? findGetter(String key) {
    if (key == name) return (Record record) => record.getRaw(name);
    if (key == '$name:unsaved' || key == '$name:uploaded') {
      // note: ":uploaded" is the old name of ":unsaved"
      return (Record record) => _toSliceValue(record.getRaw(name)).whereType<filesystem.File>().toList();
    }
    return null;
  }

  @override
  SetterFunc? findSetter(String key) {
    if (key == name) return setValue;
    if (key == '+$name') {
      return (Record r, Object? raw) =>
          setValue(r, <Object>[..._toSliceValue(raw), ..._toSliceValue(r.getRaw(name))]);
    }
    if (key == '$name+') {
      return (Record r, Object? raw) =>
          setValue(r, <Object>[..._toSliceValue(r.getRaw(name)), ..._toSliceValue(raw)]);
    }
    if (key == '$name-') {
      return (Record r, Object? raw) =>
          setValue(r, _excludeFiles(_toSliceValue(r.getRaw(name)), _toSliceValue(raw)));
    }
    return null;
  }

  Object _normalizeValue(Object? raw) {
    if (raw == null || raw == '') return isMultiple() ? const <Object>[] : '';
    final List<Object> files = _toSliceValue(raw);
    if (isMultiple()) return files;
    return files.isEmpty ? '' : files.last; // the last selected
  }

  List<Object> _toSliceValue(Object? raw) {
    final List<Object> result = <Object>[];
    switch (raw) {
      case null || '':
        return result;
      case filesystem.File():
        return <Object>[raw];
      case List<filesystem.File>() || List<String>():
        result.addAll((raw as List<Object?>).cast<Object>());
      case List<Object?>():
        for (final Object? v in raw) {
          final List<Object> casted = _toSliceValue(v);
          if (casted.length == 1) result.add(casted[0]);
        }
      default:
        return toUniqueStringSlice(raw);
    }
    // keep only the unique ones
    final Set<String> found = <String>{};
    result.retainWhere((Object f) => f != '' && found.add(_fileName(f)));
    return result;
  }

  static List<Object> _excludeFiles(List<Object> base, List<Object> toExclude) {
    final Set<String> names = toExclude.map(_fileName).toSet();
    return <Object>[
      for (final Object f in base)
        if (!names.contains(_fileName(f))) f,
    ];
  }

  static String _fileName(Object file) => switch (file) {
    final String s => s,
    final filesystem.File f => f.name,
    _ => '',
  };
}
