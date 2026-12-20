// Ported from: tools/archive/extract.go
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:archive/archive_io.dart';
import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;

import '../errors.dart';

/// Extract extracts the zip archive at "src" to "dest".
///
/// Note that only dirs and regular files will be extracted.
/// Symbolic links, named pipes, sockets, or any other irregular files
/// are skipped because they come with too many edge cases and ambiguities.
///
/// The work is done in up to 4 other isolates, each with its share of the files.
Future<void> extract(String src, String dest) async {
  final int workers = min(4, Platform.numberOfProcessors);
  await Future.wait(<Future<void>>[for (int i = 0; i < workers; i++) _extractInWorker(src, dest, i, workers)]);
}

// a function of its own, so that the closure has nothing that can not be sent
Future<void> _extractInWorker(String src, String dest, int worker, int workers) =>
    Isolate.run(() => _extract(src, dest, worker, workers));

void _extract(String src, String dest, int worker, int workers) {
  final InputFileStream zip = InputFileStream(src);
  try {
    // normalize dest path to check later for Zip Slip
    final String root = p.normalize(p.absolute(dest));
    // (not with ZipDecoder, which reads the content of all links into the memory)
    final ZipDirectory zipDir = ZipDirectory()..read(zip, verify: true);
    if (zipDir.filePosition < 0) throw const MessageException('zip: not a valid zip file');
    // the last one of a name wins
    final List<ZipFileHeader> files = <String, ZipFileHeader>{
      for (final ZipFileHeader f in zipDir.fileHeaders) p.normalize(f.filename): f,
    }.values.toList();
    for (int i = worker; i < files.length; i += workers) {
      _extractFile(files[i], root);
    }
  } finally {
    zip.closeSync();
  }
}

/// extractFile extracts the provided entry into "root/name" path,
/// creating all the necessary path directories.
void _extractFile(ZipFileHeader entry, String root) {
  final String path = p.normalize('$root/${entry.filename}');

  // check for Zip Slip
  if (!p.isWithin(root, path)) throw MessageException('invalid file path: $path');

  // allow only dirs or regular files
  final int mode = entry.externalFileAttributes >> 16;
  final int type = mode & 0xF000;
  if (entry.filename.endsWith('/') || type == 0x4000) {
    Directory(path).createSync(recursive: true);
  } else if (type == 0x8000 || type == 0) {
    // ensure that the file path directories are created
    Directory(p.dirname(path)).createSync(recursive: true);

    // (the default buffer is 1 MB for each file, which takes longer than to write a small one)
    final OutputFileStream f = OutputFileStream(path, bufferSize: entry.uncompressedSize.clamp(1, 256 << 10));
    try {
      if (mode != 0) _setFileMode(path, mode);
      entry.file!
        ..verify = true
        ..throwOnError = true
        ..decompress(f);
    } finally {
      f.closeSync();
    }
  }
}

typedef _ChmodC = Int Function(Pointer<Utf8> path, Uint32 mode);
typedef _ChmodDart = int Function(Pointer<Utf8> path, int mode);

final _ChmodDart? _chmod = Platform.isWindows
    ? null
    : DynamicLibrary.process().lookupFunction<_ChmodC, _ChmodDart>('chmod');

/// Gives a just created file the permissions [mode], limited by the umask (like Go's os.OpenFile).
void _setFileMode(String path, int mode) {
  final _ChmodDart? chmod = _chmod;
  if (chmod == null) return;
  // dart:io creates with 0666 and the umask, so this tells what the umask allows
  final int created = FileStat.statSync(path).mode & 0x1B6;
  final int wanted = mode & (created | (created & 0x124) >> 2);
  if (wanted == created) return;
  using((Arena arena) => chmod(path.toNativeUtf8(allocator: arena), wanted));
}
