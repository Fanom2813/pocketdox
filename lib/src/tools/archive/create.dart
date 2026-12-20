// Ported from: tools/archive/create.go
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

import 'zip.dart';

/// Create creates a new zip archive from src dir content and saves it in dest path.
///
/// You can specify skipPaths to skip/ignore certain directories and files (relative to src)
/// preventing adding them in the final archive.
///
/// The work is done in another isolate.
Future<void> create(String src, String dest, [List<String> skipPaths = const <String>[]]) =>
    Isolate.run(() => _create(src, dest, skipPaths));

void _create(String src, String dest, List<String> skipPaths) {
  Directory(p.dirname(dest)).createSync(recursive: true);

  final ZipWriter zw = ZipWriter(dest);
  final List<String> ignored = <String>[for (final String s in skipPaths) '${p.posix.normalize(s)}/'];
  try {
    walkFiles(src, zw.add, skip: (String name) => ignored.any('$name/'.startsWith));
    zw.close();
  } on Object {
    // try to cleanup at least the created zip file
    zw.abort();
    File(dest).deleteSync();
    rethrow;
  }
}
