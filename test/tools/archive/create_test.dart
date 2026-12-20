// Ported from: tools/archive/create_test.go
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:pocketdox/src/tools/archive/create.dart';
import 'package:test/test.dart';

import 'test_dir.dart';

void main() {
  test('CreateFailure', () async {
    final Directory testDir = await createTestDir();
    addTearDown(() => testDir.delete(recursive: true));

    final String zipPath = p.join(Directory.systemTemp.path, 'pb_test_failure_${DateTime.now().microsecondsSinceEpoch}.zip');
    addTearDown(() async {
      if (await File(zipPath).exists()) await File(zipPath).delete();
    });

    final String missingDir = p.join(Directory.systemTemp.path, 'missing');

    await expectLater(create(missingDir, zipPath), throwsA(anything), reason: 'Expected to fail due to missing directory or file');

    expect(await File(zipPath).exists(), isFalse, reason: 'Expected the zip file not to be created');
  });

  test('CreateSuccess', () async {
    final Directory testDir = await createTestDir();
    addTearDown(() => testDir.delete(recursive: true));

    const String zipName = 'pb_test.zip';
    final Directory tmp = await Directory.systemTemp.createTemp('pb_zip_out');
    addTearDown(() => tmp.delete(recursive: true));
    final String zipPath = p.join(tmp.path, zipName);

    // zip testDir content (excluding test and a/b/c dir)
    await create(testDir.path, zipPath, <String>['a/b/c', 'test']);

    final File info = File(zipPath);
    expect(await info.exists(), isTrue, reason: 'Failed to retrieve the generated zip file');

    expect(p.basename(info.path), zipName);

    // (532 in Go, which also writes the time of each of the 4 files in front of its content, 9 bytes)
    const int expectedSize = 496;
    expect(await info.length(), expectedSize);
  });
}
