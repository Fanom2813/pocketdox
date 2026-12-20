// Ported from: tools/archive/extract_test.go
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:pocketdox/src/tools/archive/create.dart';
import 'package:pocketdox/src/tools/archive/extract.dart';
import 'package:test/test.dart';

import 'test_dir.dart';

void main() {
  test('ExtractFailure', () async {
    final Directory testDir = await createTestDir();
    addTearDown(() => testDir.delete(recursive: true));

    final Directory tmp = await Directory.systemTemp.createTemp('pb_zip_extract_fail');
    addTearDown(() => tmp.delete(recursive: true));

    final String missingZipPath = p.join(tmp.path, 'pb_missing_test.zip');
    final String extractedPath = p.join(tmp.path, 'pb_zip_extract');

    await expectLater(extract(missingZipPath, extractedPath), throwsA(anything), reason: 'Expected Extract to fail due to missing zipPath');

    expect(await Directory(extractedPath).exists(), isFalse, reason: 'Expected "$extractedPath" to not be created');
  });

  test('ExtractSuccess', () async {
    final Directory testDir = await createTestDir();
    addTearDown(() => testDir.delete(recursive: true));

    final Directory tmp = await Directory.systemTemp.createTemp('pb_zip_extract_ok');
    addTearDown(() => tmp.delete(recursive: true));

    final String zipPath = p.join(tmp.path, 'pb_test.zip');
    final String extractedPath = p.join(tmp.path, 'pb_zip_extract');

    // zip testDir content (with exclude)
    await create(testDir.path, zipPath, <String>['a/b/c', 'test2', 'sub2']);

    await extract(zipPath, extractedPath);

    final List<String> availableFiles = <String>[];
    await for (final FileSystemEntity e in Directory(extractedPath).list(recursive: true, followLinks: false)) {
      if (e is Directory) {
        continue;
      }
      availableFiles.add(e.path);
    }

    // (note: symbolic links and other regular files should be missing)
    final List<String> expectedFiles = <String>[
      p.join(extractedPath, 'test'),
      p.join(extractedPath, 'a/test'),
      p.join(extractedPath, 'a/b/sub1'),
    ];

    expect(availableFiles.length, expectedFiles.length, reason: 'Expected \n$expectedFiles, \ngot \n$availableFiles');

    for (final String expected in expectedFiles) {
      expect(availableFiles.contains(expected), isTrue, reason: 'Missing file "$expected" in \n$availableFiles');
    }
  });
}
