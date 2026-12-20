// Ported from: core/db_retry_test.go
//
// Left out (the Go internals do not exist in Dart):
//  - TestGetDefaultRetryInterval: Dart has its own backoff table (lockRetryDelay) with different values.
//  - TestBaseLockRetry: the retry loop is private and async (DbConnection/WriteDb); only its lock-error
//    matching (isLockError) is observable and it is covered below.
//  - the context based sub-tests of TestModelQueryDefaultTimeout (cancelled/valid custom app context and a zero
//    config timeout): Dart has no context.Context, and a zero QueryTimeout falls back to the default.
import 'dart:io';

import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/db_connect.dart';
import 'package:pocketdox/src/tools/dbx/executor.dart' show DbRow;
import 'package:pocketdox/src/core/record_model_superusers.dart';
import 'package:test/test.dart';

import '../support/sprintf.dart';

typedef _LockError = ({Object err, bool expectedLock});

void main() {
  group('BaseLockRetry', () {
    final List<_LockError> scenarios = <_LockError>[
      (err: Exception('test'), expectedLock: false),
      (err: DbError.locked(), expectedLock: true),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final _LockError s = scenarios[i];
      test(sprintf_('%d_%s', i, s.err), () {
        if (isLockError(s.err) != s.expectedLock) {
          fail('Expected isLockError ${s.expectedLock} for ${s.err}');
        }
      });
    }
  });

  test('ModelQueryDefaultTimeout', () async {
    final Directory testDataDir = Directory.systemTemp.createTempSync(
      'pb_base_app_test_data_dir_',
    );
    final BaseApp app = BaseApp(BaseAppConfig(dataDir: testDataDir.path));
    addTearDown(() {
      app.clearBootstrap();
      testDataDir.deleteSync(recursive: true);
    });

    await app.bootstrap();
    await app.runAllMigrations();

    final Collection demo1 = app.findCollectionByNameOrId(
      collectionNameSuperusers,
    );

    // non-expired config timeout with default app context
    final List<DbRow> records = app.recordQuery(demo1).all();
    if (records.isNotEmpty) {
      fail('Expected no superusers in a fresh app, got ${records.length}');
    }
  });
}
