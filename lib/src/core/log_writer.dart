// Dart only: gives the logs of an isolate to the thread that writes them (native/pd_logs.c). Go writes them in a
// goroutine, next to the requests.
//
// A log is encoded at once into native memory. As objects of Dart, the logs of the last seconds outlived every
// request, and the garbage collector copied them again and again: with the inserts that was half the time of a server.
import 'dart:convert';
import 'dart:ffi';
import 'dart:io' show Platform, stderr;
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../native/bindings.dart';
import '../tools/logger/logger.dart' as log;
import '../tools/types/types.dart';
import 'base.dart';
import '../tools/cast.dart';
import 'db_connect.dart';
import 'log_model.dart';

class LogWriter {
  LogWriter._(this._app, this._handle);

  final App _app;
  Pointer<Void> _handle;

  /// The writer for the auxiliary database at [path], or null when the system has none.
  static LogWriter? open(App app, String path) {
    if (Platform.isWindows) return null;
    return using((Arena arena) {
      final Pointer<Pointer<Void>> sqlite = arena<Pointer<Void>>(sqliteFunctions.length);
      for (int i = 0; i < sqliteFunctions.length; i++) {
        sqlite[i] = sqliteFunctions[i];
      }
      return LogWriter._(app, logsOpen(path.toNativeUtf8(allocator: arena), WriteDb.gateOf(path), sqlite));
    });
  }

  static const int _head = 20, _firstSize = 32 << 10;

  Pointer<Uint8> _p = nullptr;
  int _size = 0, _len = 0;
  late Uint8List _bytes;
  late ByteData _data;

  /// The logs that [send] has not sent yet.
  int count = 0;
  int _sent = 0;

  void _need(int n) {
    if (_len + n <= _size) return;
    int size = _size == 0 ? _firstSize : _size * 2;
    while (size < _len + n) {
      size *= 2;
    }
    final Pointer<Uint8> p = malloc<Uint8>(size);
    final Uint8List bytes = p.asTypedList(size);
    if (_p != nullptr) {
      bytes.setRange(0, _len, _bytes);
      malloc.free(_p);
    }
    _p = p;
    _size = size;
    _bytes = bytes;
    _data = ByteData.sublistView(bytes);
  }

  void _raw(String s) {
    final int n = s.length;
    _need(n * 3);
    final Uint8List b = _bytes;
    int at = _len;
    for (int i = 0; i < n; i++) {
      final int c = s.codeUnitAt(i);
      if (c > 0x7f) {
        final Uint8List all = utf8.encode(s);
        b.setRange(_len, _len + all.length, all);
        _len += all.length;
        return;
      }
      b[at++] = c;
    }
    _len = at;
  }

  void _string(String s) {
    final int n = s.length;
    _need(n + 2);
    final Uint8List b = _bytes;
    int at = _len;
    b[at++] = 0x22;
    for (int i = 0; i < n; i++) {
      final int c = s.codeUnitAt(i);
      if (c > 0x7e || c < 0x20 || c == 0x22 || c == 0x5c) return _raw(jsonEncode(s));
      b[at++] = c;
    }
    b[at++] = 0x22;
    _len = at;
  }

  /// The same text as [encodeJson].
  void _json(Map<String, Object?> data) {
    final List<String> keys = data.keys.toList()..sort();
    String before = '{';
    for (final String k in keys) {
      _raw(before);
      before = ',';
      _string(k);
      _raw(':');
      switch (data[k]) {
        case final String s:
          _string(s);
        case final int i:
          _raw(i.toString());
        case final Object? v:
          _raw(encodeJson(v));
      }
    }
    _raw(keys.isEmpty ? '{}' : '}');
  }

  void add(log.Log l) {
    final int start = _len;
    try {
      _need(_head);
      _len += _head;
      _raw(l.message.length * 3 > defaultMaxLogMessageSize ? cutBytes(l.message, defaultMaxLogMessageSize) : l.message);
      final int data = _len;
      _json(l.data);
      final int limit = _app.settings().logs.maxDataSize;
      if (_len - data > (limit == 0 ? defaultMaxLogDataSize : limit)) {
        _len = data;
        _raw((Log()..data = l.data).dbExport(_app)['data']! as String);
      }
      _data
        ..setInt64(start, l.time.millisecondsSinceEpoch, Endian.host)
        ..setInt32(start + 8, l.level, Endian.host)
        ..setUint32(start + 12, data - start - _head, Endian.host)
        ..setUint32(start + 16, _len - data, Endian.host);
      count++;
    } catch (err) {
      _len = start; // (a value that has no JSON)
      stderr.writeln('Failed to write log ${l.message}: $err');
    }
  }

  /// Whether so much waits that no more fits.
  bool get isFull => count >= 10000 && !send();

  /// Forgets what is not sent.
  void discard() => _len = count = 0;

  /// Gives everything to the thread. False: too much waits there already, the logs stay here.
  bool send() {
    if (count == 0) return true;
    final int n = logsAdd(_handle, _p, _len, count);
    if (n < 0) return false;
    _sent = n;
    _clear();
    return true;
  }

  void _clear() {
    _p = nullptr;
    _size = _len = count = 0;
  }

  /// Waits until all sent logs are in the database.
  Future<void> flush(Duration limit) async {
    final Stopwatch w = Stopwatch()..start();
    bool sent = send();
    while ((!sent || logsDone(_handle, _sent) == 0) && w.elapsed < limit) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
      if (!sent) sent = send();
    }
  }

  /// Gives the database free. [flush] comes first.
  Future<void> close() async {
    if (_handle == nullptr) return;
    logsClose(_handle);
    _handle = nullptr;
    if (_p != nullptr) malloc.free(_p);
    _clear();
    final Stopwatch w = Stopwatch()..start();
    while (logsClosing() > 0 && w.elapsed < const Duration(seconds: 5)) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
  }
}
