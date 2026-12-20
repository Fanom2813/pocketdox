// Ported from: forms/test_s3_filesystem.go
import 'dart:convert';

import '../core/base.dart';
import '../core/errors.dart';
import '../core/json_load.dart';
import '../core/settings_model.dart';
import '../tools/filesystem/filesystem.dart' as filesystem;
import '../tools/security/security.dart';
import '../tools/validation/validation.dart' as validation;

const String _s3FilesystemStorage = 'storage';
const String _s3FilesystemBackups = 'backups';

/// TestS3Filesystem defines a S3 filesystem connection test.
class TestS3Filesystem {
  TestS3Filesystem(this._app);

  final App _app;

  /// The name of the filesystem - storage or backups
  String filesystem_ = '';

  void load(Map<String, Object?> body) => filesystem_ = JsonObject(body).string('filesystem', filesystem_);

  /// Validate makes the form validatable by implementing [validation.Validatable] interface.
  Future<void> validate() async => validation.validateAll(<validation.Field>[
    validation.Field('filesystem', filesystem_, <validation.Rule>[
      validation.required,
      validation.In(<Object?>[_s3FilesystemStorage, _s3FilesystemBackups]),
    ]),
  ]);

  /// Submit validates and performs a S3 filesystem connection test.
  Future<void> submit() async {
    await validate();

    final S3Config s3 = filesystem_ == _s3FilesystemBackups ? _app.settings().backups.s3 : _app.settings().s3;
    if (!s3.enabled) throw const AppError('S3 storage filesystem is not enabled');

    final filesystem.System fsys = filesystem.newS3(
      s3.bucket,
      s3.region,
      s3.endpoint,
      s3.accessKey,
      s3.secret,
      s3.forcePathStyle,
    );
    try {
      final String testPrefix = 'pb_settings_test_${pseudorandomString(5)}';

      // try to upload a test file
      try {
        await fsys.upload(utf8.encode('test'), '$testPrefix/test.txt');
      } on Exception catch (err) {
        throw AppError('failed to upload a test file: $err', err);
      }

      // test prefix deletion (ensures that both bucket list and delete works)
      final List<Object> errs = await fsys.deletePrefix(testPrefix);
      if (errs.isNotEmpty) throw AppError('failed to delete a test file: ${errs.first}', errs.first);
    } finally {
      await fsys.close();
    }
  }
}
