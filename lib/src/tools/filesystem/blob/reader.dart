// Ported from: tools/filesystem/blob/reader.go
//
// Not ported: Seek, WriteTo.
//
// Go's reader has a position. Here every open() call gives its own stream, which does
// the same for ranges and for reading twice.
import 'dart:async';
import 'dart:typed_data';

import 'bucket.dart';
import 'driver.dart';

/// Reader reads bytes from a blob.
///
/// It must be closed after reads are finished.
class Reader {
  Reader(this._key, this._attributes, this._open);

  final String _key;
  final ReaderAttributes _attributes;
  final RangeOpener _open;

  /// ContentType returns the MIME type of the blob.
  String contentType() => _attributes.contentType;

  /// ModTime returns the time the blob was last modified.
  DateTime modTime() => _attributes.modTime;

  /// Size returns the size of the blob content in bytes.
  int size() => _attributes.size;

  bool _closed = false;

  /// The bytes from [start] (inclusive) to [end] (exclusive).
  Stream<List<int>> open([int start = 0, int? end]) {
    if (_closed) return Stream<List<int>>.error(const ClosedException());
    if (start == 0 && end == null) _used = true;
    return _open(start, end).handleError((Object e) => throw wrapError(e, _key));
  }

  /// The whole content in memory.
  Future<Uint8List> readAll() async {
    final BytesBuilder out = BytesBuilder(copy: false);
    await open().forEach(out.add);
    return out.takeBytes();
  }

  bool _used = false;

  /// Frees the connection of a remote blob that nobody read.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    if (!_used) await _open(0, 0).drain<void>();
  }
}
