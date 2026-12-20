// Ported from: forms/test_s3_filesystem_test.go
import 'package:pocketdox/src/forms/test_s3_filesystem.dart';
import 'package:pocketdox/src/tools/validation/validation.dart' show ValidationErrors;
import 'package:test/test.dart';

import '../support/test_app.dart';

void main() {
  group('S3FilesystemValidate', () {
    final List<({String name, String filesystem, List<String> expectedErrors})> scenarios =
        <({String name, String filesystem, List<String> expectedErrors})>[
      (name: 'empty filesystem', filesystem: '', expectedErrors: <String>['filesystem']),
      (name: 'invalid filesystem', filesystem: 'something', expectedErrors: <String>['filesystem']),
      (name: 'backups filesystem', filesystem: 'backups', expectedErrors: <String>[]),
      (name: 'storage filesystem', filesystem: 'storage', expectedErrors: <String>[]),
    ];

    for (final ({String name, String filesystem, List<String> expectedErrors}) s in scenarios) {
      test(s.name, () async {
        final TestApp app = await newTestApp();
        addTearDown(app.cleanup);

        final TestS3Filesystem form = TestS3Filesystem(app)..filesystem_ = s.filesystem;

        Object? result;
        try {
          await form.validate();
        } on Object catch (err) {
          result = err;
        }

        // parse errors
        final ValidationErrors errs;
        if (result is ValidationErrors) {
          errs = result;
        } else if (result == null) {
          errs = ValidationErrors();
        } else {
          fail('Failed to parse errors $result');
        }

        // check errors
        if (errs.length > s.expectedErrors.length) {
          fail('Expected error keys ${s.expectedErrors}, got $errs');
        }
        for (final String k in s.expectedErrors) {
          if (!errs.containsKey(k)) {
            fail('Missing expected error key "$k" in $errs');
          }
        }
      });
    }
  });

  test('S3FilesystemSubmitFailure', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    // check if validate was called
    {
      final TestS3Filesystem form = TestS3Filesystem(app)..filesystem_ = '';

      Object? result;
      try {
        await form.submit();
      } on Object catch (err) {
        result = err;
      }

      if (result == null) {
        fail('Expected error, got nil');
      }

      if (result is! ValidationErrors) {
        fail('Expected validation.Error, got $result');
      }
    }

    // check with valid storage and disabled s3
    {
      final TestS3Filesystem form = TestS3Filesystem(app)..filesystem_ = 'storage';

      Object? result;
      try {
        await form.submit();
      } on Object catch (err) {
        result = err;
      }

      if (result == null) {
        fail('Expected error, got nil');
      }

      if (result is ValidationErrors) {
        fail("Didn't expect validation.Error, got $result");
      }
    }
  });
}
