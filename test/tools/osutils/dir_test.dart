// Ported from: tools/osutils/dir_test.go
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:pocketdox/src/tools/osutils/dir.dart';
import 'package:pocketdox/src/tools/security/random.dart';
import 'package:test/test.dart';

/// createTestDir creates a temporary dir with sub dirs and files.
///
/// Note: make sure to delete the dir after you are done working with it.
Future<Directory> createTestDir() async {
  final Directory dir = await Directory.systemTemp.createTemp('test_dir');

  // create sub directories
  await Directory(p.join(dir.path, 'a')).create(recursive: true);
  await Directory(p.join(dir.path, 'b')).create(recursive: true);

  for (final String name in <String>['test1', 'test2', 'a/a1', 'a/a2', 'b/b2']) {
    await File(p.join(dir.path, name)).create();
  }

  return dir;
}

void main() {
  test('MoveDirContent', () async {
    final Directory testDir = await createTestDir();
    addTearDown(() => testDir.delete(recursive: true));

    final List<String> exclude = <String>['missing', 'test2', 'b'];

    final String parent = testDir.parent.path;

    // missing dest path
    // ---
    final String dir1 = p.join(parent, 'a', 'b', 'c', 'd', '_pb_move_dir_content_test_${pseudorandomString(4)}');
    await expectLater(moveDirContent(testDir.path, dir1, exclude), throwsA(anything), reason: 'Expected path error, got nil');

    // existing parent dir
    // ---
    final String dir2 = p.join(parent, '_pb_move_dir_content_test_${pseudorandomString(4)}');
    addTearDown(() async {
      if (await Directory(dir2).exists()) await Directory(dir2).delete(recursive: true);
    });

    await moveDirContent(testDir.path, dir2, exclude);

    // find all files
    final List<String> files = <String>[];
    await for (final FileSystemEntity e in Directory(dir2).list(recursive: true, followLinks: false)) {
      if (e is Directory) {
        continue;
      }
      files.add(e.path);
    }

    final List<String> expectedFiles = <String>[
      p.join(dir2, 'test1'),
      p.join(dir2, 'a', 'a1'),
      p.join(dir2, 'a', 'a2'),
    ];

    expect(files.length, expectedFiles.length, reason: 'Expected ${expectedFiles.length} files, got ${files.length}: \n$files');

    for (final String expected in expectedFiles) {
      expect(files.contains(expected), isTrue, reason: 'Missing expected file "$expected" in \n$files');
    }
  });
}
