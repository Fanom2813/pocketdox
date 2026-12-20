// Dart only: the zip format of Go's archive/zip, for files on disk.
//
// Everything here blocks, so use it only in a worker isolate. The data goes through the native
// zlib in small parts. A gzip stream is the deflate data of a zip entry with 10 bytes before it
// and the CRC and size after it, so zlib calculates and checks the CRC too.
//
// package:archive is not used because its deflate and CRC code is written in Dart, which is
// much slower for a big database.
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;

import '../errors.dart';

const int _bufferSize = 256 << 10;
const int _max32 = 0xFFFFFFFF;
const int _max16 = 0xFFFF;
const List<int> _gzipHeader = <int>[0x1F, 0x8B, 8, 0, 0, 0, 0, 0, 0, 0xFF];

const MessageException errFormat = MessageException('zip: not a valid zip file');
const MessageException errAlgorithm = MessageException('zip: unsupported compression algorithm');
const MessageException errChecksum = MessageException('zip: checksum error');

/// Writes a zip file with the fastest compression (like PocketBase).
class ZipWriter {
  ZipWriter(String path) : _f = File(path).openSync(mode: FileMode.write);

  final RandomAccessFile _f;
  final BytesBuilder _central = BytesBuilder(copy: false);
  final Uint8List _buffer = Uint8List(_bufferSize);
  final Set<String> _names = <String>{};
  int _count = 0;
  int _offset = 0;

  /// Whether there is an entry with this name.
  bool has(String name) => _names.contains(name);

  /// Adds the content of the file [localPath] as [name].
  void add(String localPath, String name) {
    final RandomAccessFile src = File(localPath).openSync();
    try {
      _add(src, localPath, name);
    } finally {
      src.closeSync();
    }
    _names.add(name);
  }

  void _add(RandomAccessFile src, String localPath, String name) {
    final FileStat stat = FileStat.statSync(localPath);
    // a link is marked as one, but has the content of its target
    final bool isLink = FileSystemEntity.isLinkSync(localPath);
    final int mode = isLink ? 0xA1FF : 0x8000 | (stat.mode & 0xFFF);
    final DateTime time = stat.modified.toLocal();
    final Uint8List nameBytes = utf8.encode(name);

    final _Out extra = _Out()
      ..u16(0x5455) // extended timestamp
      ..u16(5)
      ..u8(1)
      ..u32(time.millisecondsSinceEpoch ~/ 1000);
    final Uint8List common =
        (_Out()
              ..u16(8 | (nameBytes.length == name.length ? 0 : 0x800)) // the sizes follow the data; UTF-8
              ..u16(8) // deflate
              ..u16(time.hour << 11 | time.minute << 5 | time.second ~/ 2)
              ..u16(time.year < 1980 ? 0x21 : (time.year - 1980) << 9 | time.month << 5 | time.day))
            .take();
    final Uint8List header =
        (_Out()
              ..u32(0x04034B50)
              ..u16(20)
              ..bytes(common)
              ..u32(0)
              ..u32(0)
              ..u32(0)
              ..u16(nameBytes.length)
              ..u16(9)
              ..bytes(nameBytes)
              ..bytes(extra.take(keep: true)))
            .take();

    // Write the gzip stream so that its header is where the end of the local header comes,
    // and the data descriptor over its last 8 bytes.
    final int dataStart = _offset + header.length;
    _f.setPositionSync(dataStart - _gzipHeader.length);
    final RawZLibFilter filter = RawZLibFilter.deflateFilter(gzip: true, level: 1);
    int size = 0;
    int n;
    // (an empty file too: a filter that never got data reads a random input length)
    do {
      n = src.readIntoSync(_buffer);
      size += n;
      filter.process(_buffer, 0, n);
      for (List<int>? out; (out = filter.processed(flush: false)) != null;) {
        _f.writeFromSync(out!);
      }
    } while (n > 0);
    for (List<int>? out; (out = filter.processed(end: true)) != null;) {
      _f.writeFromSync(out!);
    }
    final int dataEnd = _f.positionSync() - 8;
    final int compressed = dataEnd - dataStart;
    _f.setPositionSync(dataEnd);
    final int crc = ByteData.sublistView(_f.readSync(4)).getUint32(0, Endian.little);

    final bool is64 = compressed >= _max32 || size >= _max32;
    final _Out descriptor = _Out()
      ..u32(0x08074B50)
      ..u32(crc);
    if (is64) {
      descriptor
        ..u64(compressed)
        ..u64(size);
    } else {
      descriptor
        ..u32(compressed)
        ..u32(size);
    }
    _f
      ..setPositionSync(_offset)
      ..writeFromSync(header)
      ..setPositionSync(dataEnd)
      ..writeFromSync(descriptor.take());

    final bool big = is64 || _offset >= _max32;
    if (big) {
      extra
        ..u16(1)
        ..u16(24)
        ..u64(size)
        ..u64(compressed)
        ..u64(_offset);
    }
    final Uint8List extraBytes = extra.take();
    _central.add(
      (_Out()
            ..u32(0x02014B50)
            ..u16(3 << 8 | 20) // made by unix
            ..u16(big ? 45 : 20)
            ..bytes(common)
            ..u32(crc)
            ..u32(big ? _max32 : compressed)
            ..u32(big ? _max32 : size)
            ..u16(nameBytes.length)
            ..u16(extraBytes.length)
            ..u16(0)
            ..u32(0)
            ..u32(mode << 16)
            ..u32(big ? _max32 : _offset)
            ..bytes(nameBytes)
            ..bytes(extraBytes))
          .take(),
    );
    _offset = _f.positionSync();
    _count++;
  }

  /// Writes the list of files at the end and closes the zip.
  void close() {
    final Uint8List central = _central.takeBytes();
    final _Out end = _Out();
    final bool big = _count >= _max16 || central.length >= _max32 || _offset >= _max32;
    if (big) {
      end
        ..u32(0x06064B50)
        ..u64(44)
        ..u16(45)
        ..u16(45)
        ..u32(0)
        ..u32(0)
        ..u64(_count)
        ..u64(_count)
        ..u64(central.length)
        ..u64(_offset)
        ..u32(0x07064B50)
        ..u32(0)
        ..u64(_offset + central.length)
        ..u32(1);
    }
    end
      ..u32(0x06054B50)
      ..u32(0)
      ..u16(big ? _max16 : _count)
      ..u16(big ? _max16 : _count)
      ..u32(big ? _max32 : central.length)
      ..u32(big ? _max32 : _offset)
      ..u16(0);
    _f
      ..writeFromSync(central)
      ..writeFromSync(end.take())
      ..closeSync();
  }

  /// Closes the file without finishing the zip (after an error).
  void abort() => _f.closeSync();
}

/// One file of a zip.
class ZipEntry {
  const ZipEntry._(this.name, this._method, this._crc, this._compressed, this.size, this.mode, this._offset);

  final String name;

  /// The unix mode with the type bits; 0 when the zip was not made on unix.
  final int mode;
  final int size;
  final int _method;
  final int _crc;
  final int _compressed;
  final int _offset;

  bool get isDir => name.endsWith('/') || mode & 0xF000 == 0x4000;
  bool get isRegular => !isDir && (mode & 0xF000 == 0x8000 || mode & 0xF000 == 0);
}

/// Reads a zip file.
class ZipReader {
  ZipReader(String path) : _f = File(path).openSync() {
    try {
      entries = _readEntries();
    } on RangeError {
      _f.closeSync();
      throw errFormat;
    } on Object {
      _f.closeSync();
      rethrow;
    }
  }

  final RandomAccessFile _f;
  late final List<ZipEntry> entries;

  void close() => _f.closeSync();

  ByteData _read(int offset, int length) {
    if (offset < 0 || length < 0) throw errFormat;
    _f.setPositionSync(offset);
    final Uint8List b = _f.readSync(length);
    if (b.length != length) throw errFormat;
    return ByteData.sublistView(b);
  }

  List<ZipEntry> _readEntries() {
    const Endian le = Endian.little;
    final int length = _f.lengthSync();
    if (length < 22) throw errFormat;

    // the end record, with a comment of at most 64 KB after it
    final int tailSize = length < 22 + _max16 ? length : 22 + _max16;
    final ByteData tail = _read(length - tailSize, tailSize);
    int at = tailSize - 22;
    while (tail.getUint32(at, le) != 0x06054B50 || at + 22 + tail.getUint16(at + 20, le) > tailSize) {
      if (--at < 0) throw errFormat;
    }
    int count = tail.getUint16(at + 10, le);
    int size = tail.getUint32(at + 12, le);
    int offset = tail.getUint32(at + 16, le);
    if ((count == _max16 || size == _max32 || offset == _max32) &&
        at >= 20 &&
        tail.getUint32(at - 20, le) == 0x07064B50) {
      final ByteData end = _read(tail.getUint64(at - 12, le), 56);
      if (end.getUint32(0, le) != 0x06064B50) throw errFormat;
      count = end.getUint64(32, le);
      size = end.getUint64(40, le);
      offset = end.getUint64(48, le);
    }
    if (size > length || offset > length - size) throw errFormat;

    final ByteData d = _read(offset, size);
    final List<ZipEntry> out = <ZipEntry>[];
    for (int i = 0; out.length < count;) {
      if (d.getUint32(i, le) != 0x02014B50) throw errFormat;
      final int nameLength = d.getUint16(i + 28, le);
      final int extraEnd = i + 46 + nameLength + d.getUint16(i + 30, le);
      final int creator = d.getUint8(i + 5);
      int compressed = d.getUint32(i + 20, le);
      int uncompressed = d.getUint32(i + 24, le);
      int header = d.getUint32(i + 42, le);
      for (int x = i + 46 + nameLength; x + 4 <= extraEnd; x += 4 + d.getUint16(x + 2, le)) {
        if (d.getUint16(x, le) != 1) continue;
        int v = x + 4;
        int next() => d.getUint64((v += 8) - 8, le);
        if (uncompressed == _max32) uncompressed = next();
        if (compressed == _max32) compressed = next();
        if (header == _max32) header = next();
        break;
      }
      out.add(
        ZipEntry._(
          utf8.decode(Uint8List.sublistView(d, i + 46, i + 46 + nameLength), allowMalformed: true),
          d.getUint16(i + 10, le),
          d.getUint32(i + 16, le),
          compressed,
          uncompressed,
          creator == 3 || creator == 19 ? d.getUint32(i + 38, le) >> 16 : 0,
          header,
        ),
      );
      i = extraEnd + d.getUint16(i + 32, le);
    }
    return out;
  }

  /// Writes the content of [entry] to [out].
  void copyTo(ZipEntry entry, RandomAccessFile out) {
    if (entry._method != 8 && entry._method != 0) throw errAlgorithm;
    final ByteData local = _read(entry._offset, 30);
    if (local.getUint32(0, Endian.little) != 0x04034B50) throw errFormat;
    _f.setPositionSync(entry._offset + 30 + local.getUint16(26, Endian.little) + local.getUint16(28, Endian.little));

    final RawZLibFilter filter = RawZLibFilter.inflateFilter();
    int written = 0;
    void feed(List<int> part) {
      filter.process(part, 0, part.length);
      for (List<int>? b; (b = filter.processed()) != null;) {
        written += b!.length;
        if (written > entry.size) throw errFormat;
        out.writeFromSync(b);
      }
    }

    final Uint8List buffer = Uint8List(entry._compressed < _bufferSize ? entry._compressed : _bufferSize);
    try {
      feed(_gzipHeader);
      int left = entry._compressed;
      if (entry._method == 0 && left == 0) feed(const <int>[3, 0]);
      while (left > 0) {
        final int n = _f.readIntoSync(buffer, 0, left < buffer.length ? left : buffer.length);
        if (n <= 0) throw errFormat;
        left -= n;
        if (entry._method == 8) {
          feed(Uint8List.sublistView(buffer, 0, n));
          continue;
        }
        // stored data as blocks without compression, so that zlib checks the CRC here too
        for (int i = 0; i < n; i += _max16) {
          final int size = n - i < _max16 ? n - i : _max16;
          final bool last = left == 0 && i + size == n;
          feed(
            (_Out()
                  ..u8(last ? 1 : 0)
                  ..u16(size)
                  ..u16(size ^ _max16))
                .take(),
          );
          feed(Uint8List.sublistView(buffer, i, i + size));
        }
      }
      feed(
        (_Out()
              ..u32(entry._crc)
              ..u32(entry.size & _max32))
            .take(),
      );
    } on FormatException {
      throw errChecksum;
    }
    if (written != entry.size) throw errFormat;
  }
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

typedef _ChmodC = Int Function(Pointer<Utf8> path, Uint32 mode);
typedef _ChmodDart = int Function(Pointer<Utf8> path, int mode);

final _ChmodDart? _chmod = Platform.isWindows
    ? null
    : DynamicLibrary.process().lookupFunction<_ChmodC, _ChmodDart>('chmod');

/// Gives a just created file the permissions [mode], limited by the umask (like Go's os.OpenFile).
void setFileMode(String path, int mode) {
  final _ChmodDart? chmod = _chmod;
  if (chmod == null) return;
  // dart:io creates with 0666 and the umask, so this tells what the umask allows
  final int created = FileStat.statSync(path).mode & 0x1B6;
  final int wanted = mode & (created | (created & 0x124) >> 2);
  if (wanted == created) return;
  using((Arena arena) => chmod(path.toNativeUtf8(allocator: arena), wanted));
}

/// Little endian numbers.
class _Out {
  final BytesBuilder _b = BytesBuilder();

  void u8(int v) => _b.addByte(v);
  void u16(int v) => _b.add(<int>[v & 0xFF, v >> 8 & 0xFF]);
  void u32(int v) => _b.add(<int>[v & 0xFF, v >> 8 & 0xFF, v >> 16 & 0xFF, v >> 24 & 0xFF]);
  void u64(int v) {
    u32(v);
    u32(v >> 32);
  }

  void bytes(List<int> v) => _b.add(v);

  Uint8List take({bool keep = false}) => keep ? _b.toBytes() : _b.takeBytes();
}
