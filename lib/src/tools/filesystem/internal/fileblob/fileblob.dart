// Ported from: tools/filesystem/internal/fileblob/fileblob.go
//
// Not ported: Options (PocketBase always uses the same ones: the .attrs sidecar files, and temp files next to the target).
//
// Copyright 2018 The Go Cloud Development Kit Authors. Licensed under the Apache License, Version 2.0.
//
// The LocalDriver of dox_storage can not write the .attrs files, the key escapes and
// the MD5 hashes that PocketBase expects, so this is a port. Differences from Go:
//  - the root directory is made by the first write, so that opening a filesystem does no I/O
//  - the times have microseconds, so the ETag of Attributes differs from the Go one
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../../../errors.dart';
import '../../blob/bucket.dart';
import '../../blob/driver.dart';
import '../../blob/hex.dart';
import '../../blob/writer.dart' show DigestSink;
import 'attrs.dart';

const int _defaultPageSize = 1000;

class FileBlob implements Driver {
  FileBlob(String dir) : _dir = p.normalize(p.absolute(dir));

  final String _dir;
  late final String _root = _dir.endsWith(p.separator) ? _dir : '$_dir${p.separator}';

  @override
  Future<void> close() async {}

  /// path returns the full path for a key.
  String _path(String key) {
    final String path = p.normalize(p.join(_dir, './${_escapeKey(key)}'));
    if (path == _dir || !path.startsWith(_root)) {
      throw MessageException('fileblob: key "$key" escapes bucket root');
    }
    if (path.endsWith(attrsExt)) throw errAttrsExt;
    return path;
  }

  @override
  String? localPath(String key) => _path(key);

  Future<(String, FileStat, XAttrs)> _forKey(String key) async {
    final String path = _path(key);
    final (FileStat info, XAttrs xa) = await (FileStat.stat(path), getAttrs(path)).wait.onError<ParallelWaitError<Object?, Object?>>(
      (ParallelWaitError<Object?, Object?> e, _) => throw switch (e.errors) {
        (_, final AsyncError a) => a.error,
        _ => e,
      },
    );
    if (info.type == FileSystemEntityType.notFound || info.type == FileSystemEntityType.directory) {
      throw NotFoundException('resource not found', PathNotFoundException(path, const OSError()));
    }
    return (path, info, xa);
  }

  /// Walks the tree in lexical order, like Go's filepath.WalkDir. Directories that
  /// can not be read are left out.
  @override
  Stream<ListObject> list(ListOptions opts) {
    final int slash = opts.prefix.lastIndexOf('/');
    final String root = slash < 0 ? _dir : p.normalize(p.join(_dir, './${opts.prefix.substring(0, slash)}'));
    if (!'$root${p.separator}'.startsWith(_root)) {
      throw MessageException('fileblob: "${opts.prefix}" prefix escapes bucket root');
    }
    final _Walk walk = _Walk(opts);
    return _walk(root, walk);
  }

  Stream<ListObject> _walk(String dir, _Walk w) async* {
    final List<FileSystemEntity> entries;
    try {
      entries = await Directory(dir).list(followLinks: false).toList();
    } on FileSystemException {
      return;
    }
    entries.sort((FileSystemEntity a, FileSystemEntity b) => a.path.compareTo(b.path));
    final ListOptions opts = w.opts;
    for (final FileSystemEntity e in entries) {
      if (e.path.endsWith(attrsExt)) continue;
      final String key = _unescapeKey(e.path.substring(_root.length));
      if (e is Directory) {
        final String k = '$key/';
        // Avoid recursing into subdirectories if the directory name already
        // doesn't match the prefix; any files in it are guaranteed not to match.
        if (k.length > opts.prefix.length && !k.startsWith(opts.prefix)) continue;
        // Similarly, avoid recursing into subdirectories if we're making
        // "directories" and all of the files in this subdirectory are guaranteed
        // to collapse to a "directory" that we've already added.
        if (w.lastPrefix != '' && k.startsWith(w.lastPrefix)) continue;
        yield* _walk(e.path, w);
        continue;
      }
      if (!key.startsWith(opts.prefix)) continue;
      if (opts.delimiter != '') {
        final int at = key.indexOf(opts.delimiter, opts.prefix.length);
        if (at >= 0) {
          final String prefix = key.substring(0, at + opts.delimiter.length);
          // We've already included this "directory"; don't add it again.
          if (prefix == w.lastPrefix) continue;
          w.lastPrefix = prefix;
          yield ListObject(prefix, isDir: true);
          continue;
        }
      }
      if (opts.keysOnly) {
        yield ListObject(key);
        continue;
      }
      final FileStat info = await e.stat();
      if (info.type == FileSystemEntityType.notFound) continue; // deleted in the meantime
      Uint8List? md5;
      try {
        md5 = (await getAttrs(e.path)).md5;
      } on Exception {
        // the hash is optional
      }
      yield ListObject(key, modTime: info.modified, size: info.size, md5: md5);
    }
  }

  @override
  Future<ListPage> listPaged(ListOptions opts) async {
    final int pageSize = opts.pageSize == 0 ? _defaultPageSize : opts.pageSize;
    final List<ListObject> found = <ListObject>[];
    String last = '';
    String next = '';
    await for (final ListObject obj in list(opts)) {
      if (opts.pageToken != '' && obj.key.compareTo(opts.pageToken) <= 0) continue;
      // If we've already got a full page of results, set NextPageToken and stop.
      // Unless the current object is a directory, in which case there may
      // still be objects coming that are alphabetically before it (since
      // we appended the delimiter). In that case, keep going; we'll trim the
      // extra entries (if any) before returning.
      if (found.length == pageSize && !obj.isDir) {
        next = found.last.key;
        break;
      }
      // Normally, objects are added in the correct order (by Key).
      // However, sometimes adding the file delimiter messes that up
      // (e.g., if the file delimiter is later in the alphabet than the last character of a key).
      // Detect if this happens and swap if needed.
      if (found.isNotEmpty && obj.key.compareTo(last) < 0) {
        found.insert(found.length - 1, obj);
      } else {
        found.add(obj);
        last = obj.key;
      }
    }
    if (found.length > pageSize) {
      found.length = pageSize;
      next = found.last.key;
    }
    return ListPage(found, next);
  }

  @override
  Future<Attributes> attributes(String key) async {
    final (_, FileStat info, XAttrs xa) = await _forKey(key);
    return Attributes(
      cacheControl: xa.cacheControl,
      contentDisposition: xa.contentDisposition,
      contentEncoding: xa.contentEncoding,
      contentLanguage: xa.contentLanguage,
      contentType: xa.contentType,
      metadata: xa.metadata,
      modTime: info.modified,
      size: info.size,
      md5: xa.md5,
      etag: '"${(info.modified.microsecondsSinceEpoch * 1000).toRadixString(16)}-${info.size.toRadixString(16)}"',
    );
  }

  @override
  Future<(ReaderAttributes, RangeOpener)> newReader(String key, {bool lazy = false}) async {
    final (String path, FileStat info, XAttrs xa) = await _forKey(key);
    return (
      (contentType: xa.contentType, modTime: info.modified, size: info.size),
      (int start, int? end) =>
          start == end ? const Stream<List<int>>.empty() : File(path).openRead(start, end),
    );
  }

  @override
  Future<DriverWriter> newTypedWriter(String key, String contentType, WriterOptions opts) async {
    final String path = _path(key);
    return _Writer(
      await _createTemp(path),
      path,
      XAttrs(
        cacheControl: opts.cacheControl,
        contentDisposition: opts.contentDisposition,
        contentEncoding: opts.contentEncoding,
        contentLanguage: opts.contentLanguage,
        contentType: contentType,
        metadata: opts.metadata,
      ),
    );
  }

  /// createTemp creates a new temporary file next to [path], so that the rename
  /// never goes to another disk.
  static Future<RandomAccessFile> _createTemp(String path) async {
    for (int tries = 0; ; tries++) {
      final File f = File('$path.${(DateTime.now().microsecondsSinceEpoch * 1000 + tries).toRadixString(16)}.tmp');
      try {
        await f.create(exclusive: true);
        return await f.open(mode: FileMode.write);
      } on PathNotFoundException {
        if (tries > 9999) rethrow;
        await Directory(p.dirname(path)).create(recursive: true);
      } on PathExistsException {
        if (tries > 9999) rethrow;
      }
    }
  }

  @override
  Future<void> copy(String dstKey, String srcKey) async {
    final (String srcPath, _, XAttrs xa) = await _forKey(srcKey);
    final DriverWriter w = await newTypedWriter(
      dstKey,
      xa.contentType,
      WriterOptions(
        cacheControl: xa.cacheControl,
        contentDisposition: xa.contentDisposition,
        contentEncoding: xa.contentEncoding,
        contentLanguage: xa.contentLanguage,
        metadata: xa.metadata,
      ),
    );
    try {
      await for (final List<int> chunk in File(srcPath).openRead()) {
        await w.write(chunk);
      }
    } catch (_) {
      await w.abort();
      rethrow;
    }
    await w.close();
  }

  @override
  Future<void> delete(String key) async {
    final String path = _path(key);
    try {
      await File(path).delete();
    } on PathNotFoundException catch (e) {
      throw NotFoundException('resource not found', e);
    } on FileSystemException {
      // like os.Remove, which also removes an empty directory
      if (!await FileSystemEntity.isDirectory(path)) rethrow;
      await Directory(path).delete();
    }
    try {
      await File('$path$attrsExt').delete();
    } on PathNotFoundException {
      // there are no attributes
    }
  }
}

/// What the levels of one walk share.
class _Walk {
  _Walk(this.opts);
  final ListOptions opts;

  /// If opts.delimiter != "", it contains the last "directory" key that was added.
  /// It is used to avoid adding it again; all files in this "directory" are collapsed
  /// to the single directory entry.
  String lastPrefix = '';
}

/// Writes to a temp file. The attributes are written first and the rename is last, so
/// the blob appears as a whole.
class _Writer implements DriverWriter {
  _Writer(this._f, this._path, this._attrs);

  final RandomAccessFile _f;
  final String _path;
  final XAttrs _attrs;

  // We compute the MD5 hash so that we can store it with the file attributes,
  // not for verification.
  final DigestSink _md5 = DigestSink();
  late final ByteConversionSink _hash = md5.startChunkedConversion(_md5);

  @override
  Future<void> write(List<int> data) async {
    _hash.add(data);
    await _f.writeFrom(data);
  }

  @override
  Future<void> close() async {
    try {
      await _f.close();
      _hash.close();
      _attrs.md5 = Uint8List.fromList(_md5.value!.bytes);
      await setAttrs(_path, _attrs);
      try {
        await File(_f.path).rename(_path);
      } catch (_) {
        await File('$_path$attrsExt').delete();
        rethrow;
      }
    } catch (_) {
      await _removeTemp();
      rethrow;
    }
  }

  @override
  Future<void> abort() async {
    await _f.close();
    await _removeTemp();
  }

  Future<void> _removeTemp() => File(_f.path).delete().then<void>((_) {}, onError: (_) {});
}

final bool _windows = p.separator == r'\';
final RegExp _mayEscape = RegExp(_windows ? r'[\x00-\x1f\\><:"|?*]|\.\./|//|/$' : r'[\x00-\x1f]|\.\./|//|/$');

/// escapeKey does all required escaping for UTF-8 strings to work the filesystem.
String _escapeKey(String s) {
  if (_mayEscape.hasMatch(s)) {
    s = hexEscape(s, (List<int> r, int i) {
      const int slash = 0x2F, dot = 0x2E;
      final int c = r[i];
      return c < 32 ||
          // For "../", escape the trailing slash.
          i > 1 && c == slash && r[i - 1] == dot && r[i - 2] == dot ||
          // For "//", escape the trailing slash.
          i > 0 && c == slash && r[i - 1] == slash ||
          // Escape the trailing slash in a key.
          c == slash && i == r.length - 1 ||
          // https://docs.microsoft.com/en-us/windows/desktop/fileio/naming-a-file
          _windows && r'\><:"|?*'.codeUnits.contains(c);
    });
  }
  // Replace "/" with os.PathSeparator if needed, so that the local filesystem
  // can use subdirectories.
  return _windows ? s.replaceAll('/', r'\') : s;
}

/// unescapeKey reverses escapeKey.
String _unescapeKey(String s) => hexUnescape(_windows ? s.replaceAll(r'\', '/') : s);
