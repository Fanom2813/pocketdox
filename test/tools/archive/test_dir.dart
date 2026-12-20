// Not an upstream file: the Go archive tests share createTestDir (defined in
// create_test.go and used by extract_test.go, both in the same Go package).
import 'dart:io';

import 'package:path/path.dart' as p;

/// createTestDir creates a temporary directory with a few files and a symbolic link.
///
/// Note: make sure to delete the dir after you are done working with it.
Future<Directory> createTestDir() async {
  final Directory dir = await Directory.systemTemp.createTemp('pb_zip_test');

  await Directory(p.join(dir.path, 'a/b/c')).create(recursive: true);

  for (final String name in <String>['test', 'test2', 'a/test', 'a/b/sub1', 'a/b/c/sub2', 'a/b/c/sub3']) {
    await File(p.join(dir.path, name)).create();
  }

  // symbolic link
  await Link(p.join(dir.path, 'test_symlink')).create(p.join(dir.path, 'test'));

  return dir;
}
