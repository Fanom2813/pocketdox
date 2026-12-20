// Ported from: core/validators/file_test.go
import 'dart:convert';

import 'package:pocketdox/src/core/validators/file.dart';
import 'package:pocketdox/src/tools/filesystem/file.dart';
import 'package:test/test.dart';

void main() {
  group('UploadedFileSize', () {
    final File file = newFileFromBytes(utf8.encode('test'), 'test.txt');

    final List<(int, File?, bool)> scenarios = <(int, File?, bool)>[
      (0, null, false),
      (4, null, false),
      (3, file, true), // all test files have "test" as content
      (4, file, false),
      (5, file, false),
    ];

    for (final (int maxBytes, File? f, bool expectError) in scenarios) {
      test('$maxBytes', () async {
        bool hasErr = false;
        try {
          await uploadedFileSize(maxBytes)(f);
        } on Object {
          hasErr = true;
        }

        expect(hasErr, expectError);
      });
    }
  });

  group('UploadedFileMimeType', () {
    final File file = newFileFromBytes(utf8.encode('test'), 'test.png'); // the extension shouldn't matter

    final List<(List<String>, File?, bool)> scenarios = <(List<String>, File?, bool)>[
      (<String>[], null, false),
      (<String>['image/jpeg'], null, false),
      (<String>[], file, true),
      (<String>['image/jpeg'], file, true),
      // test files are detected as "text/plain; charset=utf-8" content type
      (<String>['image/jpeg', 'text/plain; charset=utf-8'], file, false),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (List<String> types, File? f, bool expectError) = scenarios[i];
      test('${i}_${types.join(';')}', () async {
        bool hasErr = false;
        try {
          await uploadedFileMimeType(types)(f);
        } on Object {
          hasErr = true;
        }

        expect(hasErr, expectError);
      });
    }
  });
}
