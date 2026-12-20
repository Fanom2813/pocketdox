// Ported from: tools/filesystem/blob/writer.go
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../../errors.dart';
import '../sniff.dart';
import 'bucket.dart';
import 'driver.dart';

/// Writer writes bytes to a blob.
///
/// Call [close] after all bytes are written: the blob exists only after that.
/// Unlike in Go, a failed [readFrom] stores nothing (Go keeps the part before the error).
class Writer {
  Writer(this._drv, this._key, this._contentType, this._opts);

  final Driver _drv;
  final String _key;

  /// Null when it is detected from the first [sniffLen] bytes.
  final String? _contentType;
  final WriterOptions _opts;

  DriverWriter? _w;
  BytesBuilder? _head;
  bool _closed = false;

  late final List<int> _wantMD5 = _opts.contentMD5 ?? const <int>[];
  final DigestSink _md5 = DigestSink();
  late final ByteConversionSink _hash = md5.startChunkedConversion(_md5);

  /// Write adds [data]. Wait for it before the next call.
  ///
  /// Writes may happen asynchronously, so the returned error can come from an earlier
  /// call. The blob is stored by a successful [close] only.
  FutureOr<void> write(List<int> data) {
    if (_closed) throw const ClosedException();
    if (_wantMD5.isNotEmpty) _hash.add(data);
    final DriverWriter? w = _w;
    if (w != null) return _guard(() => w.write(data));
    if (_contentType != null) return _open(data);
    final BytesBuilder head = _head ??= BytesBuilder();
    head.add(data);
    return head.length < sniffLen ? null : _open(head.takeBytes());
  }

  Future<void> _open(List<int> first) => _guard(() async {
    final DriverWriter w = _w = await _drv.newTypedWriter(_key, _contentType ?? detectContentType(first), _opts);
    if (first.isNotEmpty) await w.write(first);
  });

  Future<void> _guard(FutureOr<void> Function() fn) async {
    try {
      await fn();
    } catch (e) {
      throw wrapError(e, _key);
    }
  }

  /// ReadFrom adds everything from [stream], and gives the number of bytes.
  Future<int> readFrom(Stream<List<int>> stream) async {
    int n = 0;
    try {
      await for (final List<int> chunk in stream) {
        n += chunk.length;
        final FutureOr<void> done = write(chunk);
        if (done is Future<void>) await done;
      }
    } catch (_) {
      await cancel();
      rethrow;
    }
    return n;
  }

  /// Close stores the blob.
  Future<void> close() async {
    if (_closed) return;
    if (_w == null) await _open(_head?.takeBytes() ?? const <int>[]);
    _closed = true;
    if (_wantMD5.isNotEmpty) {
      _hash.close();
      final String want = _hex(_wantMD5), got = _hex(_md5.value!.bytes);
      if (want != got) {
        await _w!.abort();
        throw MessageException(
          'the WriterOptions.ContentMD5 you specified ($want) did not match what was written ($got)',
        );
      }
    }
    await _guard(_w!.close);
  }

  /// Ends the writing without storing anything.
  Future<void> cancel() async {
    if (_closed) return;
    _closed = true;
    await _w?.abort();
  }

  static String _hex(List<int> b) => b.map((int v) => v.toRadixString(16).padLeft(2, '0')).join().toUpperCase();
}

/// Keeps the digest of a chunked conversion.
class DigestSink implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}
