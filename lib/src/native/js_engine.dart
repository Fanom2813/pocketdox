/// One JavaScript engine (QuickJS-ng). See native/pd_js.c for how scripts wait without blocking.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'bindings.dart';

/// An error thrown by a script.
class JsException implements Exception {
  JsException(this.message, {this.stack = '', this.value});

  final String message;
  final String stack;

  /// The details of a host error that a script let through, like an API error.
  final Object? value;

  @override
  String toString() => message;
}

/// Throw it from a [JsHost] to give the script an error with more than a message.
class JsHostError implements Exception {
  JsHostError(this.json);

  final Map<String, Object?> json;
}

/// A host answer that is text.
class JsText {
  const JsText(this.value);

  final String value;
}

/// Answers one `__host(op, arg, bytes)` call of a script. A [Future] parks only that script.
typedef JsHost = FutureOr<Object?> Function(int op, Object? arg, Uint8List? bytes);

/// The op of a call that has to be answered at once (PD_NO_WAIT in native/pd_js.c).
const int _noWait = 1 << 17;

/// JSON text that is ready to send.
class JsJson {
  const JsJson(this.bytes);

  final List<int> bytes;
}

// The tags of the binary format of the values (see native/pd_js.c). Little endian.
const int _tNull = 0, _tFalse = 1, _tTrue = 2, _tInt = 3, _tF64 = 4, _tStr = 5, _tList = 6, _tMap = 7, _tBytes = 8;
const int _tFunc = 10, _tDate = 12, _tJsonRaw = 13, _tGeo = 14, _tTime = 15, _tError = 16, _tObject = 17;

/// What the host does with the values that are more than plain data.
abstract class JsCodec {
  /// A Dart object that a script holds, by its number.
  Object? object(int id);

  /// A function of a script.
  Object? function(int id);

  Object? date(String text);

  Object? jsonRaw(String text);

  Object? geo(double lon, double lat);

  Object? time(int milliseconds);

  Object? error(String message, String stack, Object? value);

  /// Writes [v], which is none of the plain kinds (null, bool, num, String, List, Map).
  void write(JsWriter w, Object v);
}

class _PlainCodec implements JsCodec {
  const _PlainCodec();

  @override
  Object? object(int id) => throw UnsupportedError('no objects');

  @override
  Object? function(int id) => null;

  @override
  Object? date(String text) => text;

  @override
  Object? jsonRaw(String text) => text;

  @override
  Object? geo(double lon, double lat) => <String, double>{'lon': lon, 'lat': lat};

  @override
  Object? time(int milliseconds) => milliseconds;

  @override
  Object? error(String message, String stack, Object? value) => JsException(message, stack: stack, value: value);

  @override
  void write(JsWriter w, Object v) => throw UnsupportedError('can not send a ${v.runtimeType}');
}

/// Writes values in native memory, where the engine reads them without a copy.
class JsWriter {
  JsWriter(this._codec);

  final JsCodec _codec;
  Pointer<Uint8> _p = malloc<Uint8>(4096);
  int _cap = 4096;
  late Uint8List _b = _p.asTypedList(_cap);
  late ByteData _d = ByteData.sublistView(_b);

  /// The number of bytes written.
  int len = 0;
  bool busy = false;

  Pointer<Uint8> get address => _p;

  void reset() => len = 0;

  /// Makes room for [n] more bytes, and one zero byte after them.
  void need(int n) {
    if (len + n + 1 <= _cap) return;
    int c = _cap * 2;
    while (c < len + n + 1) {
      c *= 2;
    }
    final Pointer<Uint8> q = malloc<Uint8>(c);
    q.asTypedList(len).setAll(0, _b.sublist(0, len));
    malloc.free(_p);
    _p = q;
    _cap = c;
    _b = q.asTypedList(c);
    _d = ByteData.sublistView(_b);
  }

  /// Puts the zero byte after the data.
  void end() {
    need(0);
    _b[len] = 0;
  }

  void free() => malloc.free(_p);

  void u8(int v) {
    need(1);
    _b[len++] = v;
  }

  void i64(int v) {
    need(8);
    _d.setInt64(len, v, Endian.little);
    len += 8;
  }

  void f64(double v) {
    need(8);
    _d.setFloat64(len, v, Endian.little);
    len += 8;
  }

  /// Bytes with no tag or length.
  void raw(List<int> v) {
    need(v.length);
    _b.setRange(len, len + v.length, v);
    len += v.length;
  }

  /// A text with its length, and no tag.
  void text(String s) {
    final int n = s.length;
    need(4 + n * 3);
    int at = len + 4;
    bool ascii = true;
    for (int i = 0; i < n; i++) {
      final int c = s.codeUnitAt(i);
      if (c > 0x7f) {
        ascii = false;
        break;
      }
      _b[at++] = c;
    }
    if (ascii) {
      _d.setUint32(len, n, Endian.little);
      len = at;
      return;
    }
    final List<int> e = utf8.encode(s);
    need(4 + e.length);
    _d.setUint32(len, e.length, Endian.little);
    len += 4;
    raw(e);
  }

  void str(String s) {
    u8(_tStr);
    text(s);
  }

  void bytes(Uint8List v) {
    need(5 + v.length);
    _b[len++] = _tBytes;
    _d.setUint32(len, v.length, Endian.little);
    len += 4;
    raw(v);
  }

  /// The tag of a special kind with its text.
  void special(int tag, String s) {
    u8(tag);
    text(s);
  }

  void geo(double lon, double lat) {
    u8(_tGeo);
    f64(lon);
    f64(lat);
  }

  void time(int milliseconds) {
    u8(_tTime);
    i64(milliseconds);
  }

  void function(int id) {
    u8(_tFunc);
    i64(id);
  }

  /// The start of a reference: [flags] 1 means that a snapshot follows, 2 properties (values).
  void reference(int id, String type, int flags) {
    u8(9);
    i64(id);
    text(type);
    u8(flags);
  }

  void count(int tag, int n) {
    need(5);
    _b[len++] = tag;
    _d.setUint32(len, n, Endian.little);
    len += 4;
  }

  /// Starts a map whose size is not known yet: [endMap] writes it.
  int startMap() {
    need(5);
    _b[len++] = _tMap;
    final int at = len;
    len += 4;
    return at;
  }

  void endMap(int at, int n) => _d.setUint32(at, n, Endian.little);

  /// Starts bytes with a length in front of them: [endBlob] writes the length.
  int startBlob() {
    need(4);
    final int at = len;
    len += 4;
    return at;
  }

  void endBlob(int at) => _d.setUint32(at, len - at - 4, Endian.little);

  void value(Object? v) {
    switch (v) {
      case null:
        u8(_tNull);
      case bool():
        u8(v ? _tTrue : _tFalse);
      case int():
        u8(_tInt);
        i64(v);
      case double():
        u8(_tF64);
        f64(v);
      case String():
        str(v);
      case List<Object?>():
        count(_tList, v.length);
        for (int i = 0; i < v.length; i++) {
          value(v[i]);
        }
      case Map<Object?, Object?>():
        count(_tMap, v.length);
        for (final MapEntry<Object?, Object?> e in v.entries) {
          final Object? k = e.key;
          text(k is String ? k : '$k');
          value(e.value);
        }
      case Iterable<Object?>():
        value(v.toList());
      default:
        _codec.write(this, v);
    }
  }
}

final List<String?> _interned = List<String?>.filled(256, null);

/// Reads the values that the engine writes. Strings are copied, [Uint8List] too.
class _Reader {
  _Reader(this._b, this._codec) : _d = ByteData.sublistView(_b);

  final Uint8List _b;
  final ByteData _d;
  final JsCodec _codec;
  int _at = 0;

  int _u32() {
    final int v = _d.getUint32(_at, Endian.little);
    _at += 4;
    return v;
  }

  int _i64() {
    final int v = _d.getInt64(_at, Endian.little);
    _at += 8;
    return v;
  }

  double _f64() {
    final double v = _d.getFloat64(_at, Endian.little);
    _at += 8;
    return v;
  }

  String _text() {
    final int n = _u32();
    final int from = _at;
    _at += n;
    if (n > 24) return utf8.decode(Uint8List.sublistView(_b, from, _at), allowMalformed: true);
    // Method names and keys come again and again: a small table gives the same String back.
    int h = n;
    for (int i = from; i < _at; i++) {
      final int c = _b[i];
      if (c > 0x7f) return utf8.decode(Uint8List.sublistView(_b, from, _at), allowMalformed: true);
      h = (h * 31 + c) & 0x7fffffff;
    }
    final int slot = h & 255;
    final String? known = _interned[slot];
    if (known != null && known.length == n) {
      int i = 0;
      while (i < n && known.codeUnitAt(i) == _b[from + i]) {
        i++;
      }
      if (i == n) return known;
    }
    return _interned[slot] = String.fromCharCodes(_b, from, _at);
  }

  Object? value() {
    switch (_b[_at++]) {
      case _tNull:
        return null;
      case _tFalse:
        return false;
      case _tTrue:
        return true;
      case _tInt:
        return _i64();
      case _tF64:
        return _f64();
      case _tStr:
        return _text();
      case _tList:
        final int n = _u32();
        final List<Object?> l = <Object?>[];
        for (int i = 0; i < n; i++) {
          l.add(value());
        }
        return l;
      case _tMap:
        final int n = _u32();
        final Map<String, Object?> m = <String, Object?>{};
        for (int i = 0; i < n; i++) {
          final String k = _text();
          m[k] = value();
        }
        return m;
      case _tBytes:
        final int n = _u32();
        final Uint8List v = Uint8List.fromList(Uint8List.sublistView(_b, _at, _at + n));
        _at += n;
        return v;
      case _tFunc:
        return _codec.function(_i64());
      case _tDate:
        return _codec.date(_text());
      case _tJsonRaw:
        return _codec.jsonRaw(_text());
      case _tGeo:
        final double lon = _f64();
        return _codec.geo(lon, _f64());
      case _tTime:
        return _codec.time(_i64());
      case _tError:
        final String m = _text(), s = _text();
        return _codec.error(m, s, value());
      case _tObject:
        return _codec.object(_i64());
    }
    throw StateError('bad message of the engine');
  }
}

class JsEngine {
  JsEngine(
    this._host, {
    int limitMs = 10000,
    int memoryMb = 512,
    this._describe,
    this._onUnhandled,
    JsCodec? codec,
  }) : _codec = codec ?? const _PlainCodec(),
       _js = jsNew(limitMs, memoryMb);

  static const int _eval = 0, _call = 1, _script = 2, _jobs = 3;
  static const int _done = 0, _failed = 1, _waitsHost = 2;
  static const int _value = 0, _error = 1, _string = 2, _bytes = 3, _abort = 4, _jsonText = 5;

  final JsHost _host;
  final JsCodec _codec;
  final List<JsWriter> _writers = <JsWriter>[];
  final Object Function(Object error)? _describe;
  final void Function()? _onUnhandled;
  Timer? _unhandledTimer;
  final Pointer<Void> _js;
  final Pointer<Int64> _count = malloc<Int64>();
  final Map<int, (Pointer<JsTask>, Completer<Object?>?)> _waiting =
      <int, (Pointer<JsTask>, Completer<Object?>?)>{};
  bool _closing = false;

  /// Scripts that wait for a host answer or a promise.
  int get waiting => _waiting.length;

  int get memory => jsMemory(_js);

  void collect() => jsGc(_js);

  /// The numbers of the references (see `__ref` in native/pd_js.c) that no script uses any more.
  List<int> takeReleased() {
    final Pointer<Int64> p = jsReleased(_js, _count);
    return _count.value == 0 ? const <int>[] : p.asTypedList(_count.value);
  }

  FutureOr<Object?> eval(String source, String name) =>
      _start(_eval, (JsWriter w) => w.raw(utf8.encode(source)), (JsWriter w) => w.raw(utf8.encode(name)));

  /// [eval] with top level await. The source can be an ES module too.
  FutureOr<Object?> evalScript(String source, String name) =>
      _start(_script, (JsWriter w) => w.raw(utf8.encode(source)), (JsWriter w) => w.raw(utf8.encode(name)));

  /// Calls the global function [name] with one value.
  FutureOr<Object?> call(String name, [Object? arg]) {
    // (a script calls the same few functions, so their names are encoded once)
    final Uint8List n = _names[name] ??= Uint8List.fromList(utf8.encode(name));
    return _start(_call, (JsWriter w) => w.raw(n), arg == null ? null : (JsWriter w) => w.value(arg));
  }

  final Map<String, Uint8List> _names = <String, Uint8List>{};

  /// A writer that nobody else is using. The values that the host sends can ask for more values.
  JsWriter _writer() {
    final JsWriter w = _writers.isEmpty ? JsWriter(_codec) : _writers.removeLast();
    w.reset();
    return w;
  }

  void _putBack(JsWriter w) => _writers.length < 4 ? _writers.add(w) : w.free();

  FutureOr<Object?> _start(int kind, void Function(JsWriter) a, void Function(JsWriter)? b) {
    if (_closing) throw StateError('the JavaScript engine is closed');
    final JsWriter w = _writer();
    final Pointer<JsTask> t;
    try {
      a(w);
      final int alen = w.len;
      b?.call(w);
      // (the memory of Dart is only borrowed: native/pd_js.c copies what it keeps)
      t = jsStart(_js, kind, w.address, alen, w.address + alen, w.len - alen);
    } finally {
      _putBack(w);
    }
    return _started(t);
  }

  FutureOr<Object?> _started(Pointer<JsTask> t) {
    final FutureOr<Object?> r = _drive(t, null);
    _resumeReady();
    return r;
  }

  /// Runs the script until it ends or really has to wait.
  FutureOr<Object?> _drive(Pointer<JsTask> t, Completer<Object?>? done) {
    while (true) {
      final JsTask s = t.ref;
      switch (s.state) {
        case _done:
          final Object? v = _read(s);
          return _finish(t, done, v, null);
        case _failed:
          final Map<String, dynamic> e = (s.dataKind == 1
              ? json.decode(utf8.decode(s.data.asTypedList(s.len)))
              : _read(s))! as Map<String, dynamic>;
          return _finish(
            t,
            done,
            null,
            JsException(
              '${e['message']}',
              stack: '${e['stack'] ?? ''}',
              value: e['value'],
            ),
          );
        case _waitsHost:
          final Object? r;
          try {
            r = _host(
              s.op & ~_noWait,
              _read(s),
              s.bytes == nullptr
                  ? null
                  : Uint8List.fromList(s.bytes.asTypedList(s.bytesLen)),
            );
          } catch (e) {
            _replyError(t, e);
            continue;
          }
          if (r is! Future<Object?>) {
            _reply(t, r);
            continue;
          }
          final Future<Object?> f = r;
          if (s.op & _noWait != 0) {
            f.ignore();
            _replyError(t, JsHostError(<String, Object?>{'message': 'a CommonJS module can not wait while it is imported'}));
            continue;
          }
          return _park(t, done, () {
            f.then<void>(
              (Object? v) => _continue(t, () => _reply(t, v)),
              onError: (Object e) => _continue(t, () => _replyError(t, e)),
            );
          });
        default:
          return _park(t, done, () {});
      }
    }
  }

  Object? _read(JsTask s) => s.len == 0 ? null : _Reader(s.data.asTypedList(s.len), _codec).value();

  FutureOr<Object?> _park(
    Pointer<JsTask> t,
    Completer<Object?>? done,
    void Function() listen,
  ) {
    final Completer<Object?> c = done ?? Completer<Object?>();
    _waiting[t.address] = (t, c);
    listen();
    return c.future;
  }

  FutureOr<Object?> _finish(
    Pointer<JsTask> t,
    Completer<Object?>? done,
    Object? value,
    JsException? error,
  ) {
    jsTaskFree(t);
    if (done == null) {
      if (error != null) throw error;
      return value;
    }
    error == null ? done.complete(value) : done.completeError(error);
    return null;
  }

  void _continue(Pointer<JsTask> t, void Function() reply) {
    final (Pointer<JsTask>, Completer<Object?>?)? w = _waiting.remove(
      t.address,
    );
    if (w == null) return; // aborted by close()
    reply();
    _drive(t, w.$2);
    _resumeReady();
  }

  /// Continues the scripts whose awaited promise settled, and runs the promise reactions, until all of them wait.
  ///
  /// The reactions run in a task of their own. On the stack of another script they could wait for something
  /// that this script has to do first.
  void _resumeReady() {
    while (!_closing) {
      final Pointer<JsTask> t = jsReady(_js);
      if (t == nullptr) {
        if (jsPending(_js) == 0) break;
        _drive(jsStart(_js, _jobs, nullptr, 0, nullptr, 0), null);
        continue;
      }
      final (Pointer<JsTask>, Completer<Object?>?)? w = _waiting.remove(t.address);
      if (w == null) continue;
      jsResume(_js, t, _value, nullptr, 0);
      _drive(t, w.$2);
    }
    // (a promise can be rejected first and get its handler a little later)
    if (!_closing && jsUnhandled(_js) > 0) {
      _unhandledTimer ??= Timer(const Duration(seconds: 1), () {
        _unhandledTimer = null;
        if (!_closing && jsUnhandled(_js) > 0) _onUnhandled?.call();
      });
    }
  }

  void _reply(Pointer<JsTask> t, Object? v) {
    if (v == null) {
      jsResume(_js, t, _value, nullptr, 0);
      return;
    }
    final JsWriter w = _writer();
    try {
      final int kind;
      switch (v) {
        case Uint8List():
          w.raw(v);
          kind = _bytes;
        case JsText():
          w.raw(utf8.encode(v.value));
          kind = _string;
        case JsJson():
          w.raw(v.bytes);
          kind = _jsonText;
        default:
          w.value(v);
          kind = _value;
      }
      // (a zero byte follows the data, for JSON text)
      w.end();
      jsResume(_js, t, kind, w.address, w.len);
    } catch (e) {
      w.reset();
      _putBack(w);
      return _replyError(t, e);
    }
    _putBack(w);
  }

  void _replyError(Pointer<JsTask> t, Object e) {
    final Object d = e is JsHostError ? e.json : _describe?.call(e) ?? <String, Object?>{'message': '$e'};
    final JsWriter w = _writer();
    try {
      w.value(d);
    } catch (e2) {
      w.reset();
      w.value(<String, Object?>{'message': '$e2'});
    }
    jsResume(_js, t, _error, w.address, w.len);
    _putBack(w);
  }

  /// Stops the waiting scripts and frees the engine.
  void close() {
    if (_closing) return;
    _closing = true;
    _unhandledTimer?.cancel();
    for (final (Pointer<JsTask> t, Completer<Object?>? c)
        in _waiting.values.toList()) {
      while (t.ref.state > _failed) {
        jsResume(_js, t, _abort, nullptr, 0);
      }
      jsTaskFree(t);
      c?.completeError(JsException('the script was stopped'));
    }
    _waiting.clear();
    while (jsReady(_js) != nullptr) {}
    jsFree(_js);
    malloc.free(_count);
    for (final JsWriter w in _writers) {
      w.free();
    }
  }
}
