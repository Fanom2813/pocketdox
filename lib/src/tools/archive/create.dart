// Ported from: tools/archive/create.go
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;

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

/// Files that are compressed already. To compress them again takes most of the time of a backup and saves nothing.
const Set<String> _compressed = <String>{
  ...<String>{'.jpg', '.jpeg', '.png', '.gif', '.webp', '.avif', '.heic', '.mp4', '.m4v', '.mov', '.webm', '.mkv'},
  ...<String>{'.mp3', '.m4a', '.ogg', '.zip', '.gz', '.tgz', '.bz2', '.xz', '.zst', '.7z', '.rar', '.docx', '.xlsx', '.pptx'},
};

/// Writes a zip file with the fastest compression, for files on disk. It blocks, so use it in a worker isolate.
class ZipWriter {
  ZipWriter(String path) : _out = OutputFileStream(path) {
    _zip.startEncode(_out, level: 1);
  }

  final OutputFileStream _out;
  final ZipEncoder _zip = ZipEncoder(streamed: true);
  final Set<String> _names = <String>{};

  /// Whether there is an entry with this name.
  bool has(String name) => _names.contains(name);

  /// Adds the content of the file [localPath] as [name].
  void add(String localPath, String name) {
    final InputFileStream content = InputFileStream(localPath);
    try {
      final FileStat stat = FileStat.statSync(localPath);
      _zip.add(
        ArchiveFile.stream(name, content)
          // a link is marked as one, but has the content of its target
          ..mode = FileSystemEntity.isLinkSync(localPath) ? 0xA1FF : 0x8000 | (stat.mode & 0xFFF)
          ..compression = _compressed.contains(p.extension(name).toLowerCase()) ? CompressionType.none : null
          ..lastModTime = stat.modified.millisecondsSinceEpoch ~/ 1000,
      );
    } finally {
      content.closeSync();
    }
    _names.add(name);
  }

  /// Writes the list of files at the end and closes the zip.
  void close() {
    _zip.endEncode();
    _out.closeSync();
  }

  /// Closes the file without finishing the zip (after an error).
  void abort() => _out.closeSync();
}

/// Calls [file] for everything below [root] that is not a directory, with its path and its name relative to
/// [root] (with forward slashes), in the order of the names. [skip] leaves out a file or a whole directory.
///
/// With [ignoreMissing] it is fine when things are deleted during the walk.
void walkFiles(
  String root,
  void Function(String path, String name) file, {
  bool Function(String name)? skip,
  bool ignoreMissing = false,
}) {
  void walk(String dir, String prefix) {
    final List<FileSystemEntity> list;
    try {
      list = Directory(dir).listSync(followLinks: false);
    } on PathNotFoundException {
      if (ignoreMissing && prefix != '') return;
      rethrow;
    }
    list.sort((FileSystemEntity a, FileSystemEntity b) => a.path.compareTo(b.path));
    for (final FileSystemEntity e in list) {
      final String name = '$prefix${p.basename(e.path)}';
      if (skip != null && skip(name)) continue;
      if (e is Directory) {
        walk(e.path, '$name/');
        continue;
      }
      try {
        file(e.path, name);
      } on PathNotFoundException {
        if (!ignoreMissing) rethrow;
      }
    }
  }

  walk(root, '');
}
