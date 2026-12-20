// Ported from: tools/archive/extract.go
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

import '../errors.dart';
import 'zip.dart';

/// Extract extracts the zip archive at "src" to "dest".
///
/// Note that only dirs and regular files will be extracted.
/// Symbolic links, named pipes, sockets, or any other irregular files
/// are skipped because they come with too many edge cases and ambiguities.
///
/// The work is done in another isolate.
Future<void> extract(String src, String dest) => Isolate.run(() => _extract(src, dest));

void _extract(String src, String dest) {
  final ZipReader zr = ZipReader(src);
  try {
    // normalize dest path to check later for Zip Slip
    final String root = p.normalize(p.absolute(dest));
    for (final ZipEntry f in zr.entries) {
      _extractFile(zr, f, root);
    }
  } finally {
    zr.close();
  }
}

/// extractFile extracts the provided entry into "root/name" path,
/// creating all the necessary path directories.
void _extractFile(ZipReader zr, ZipEntry entry, String root) {
  final String path = p.normalize('$root/${entry.name}');

  // check for Zip Slip
  if (!p.isWithin(root, path)) throw MessageException('invalid file path: $path');

  // allow only dirs or regular files
  if (entry.isDir) {
    Directory(path).createSync(recursive: true);
  } else if (entry.isRegular) {
    // ensure that the file path directories are created
    Directory(p.dirname(path)).createSync(recursive: true);

    final RandomAccessFile f = File(path).openSync(mode: FileMode.write);
    try {
      if (entry.mode != 0) setFileMode(path, entry.mode);
      zr.copyTo(entry, f);
    } finally {
      f.closeSync();
    }
  }
}
