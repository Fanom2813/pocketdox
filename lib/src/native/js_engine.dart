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

/// A host answer that is text, sent with no JSON step.
class JsText {
  const JsText(this.value);

  final String value;
}

/// Answers one `__host(op, arg, bytes)` call of a script. A [Future] parks only that script.
///
/// A string [arg] arrives as it is, unless [op] has the bit [jsonArg]: then it is JSON text.
typedef JsHost = FutureOr<Object?> Function(int op, Object? arg, Uint8List? bytes);

const int jsonArg = 1 << 16;

/// The op of a call that has to be answered at once (PD_NO_WAIT in native/pd_js.c).
const int _noWait = 1 << 17;

/// JSON text that is ready to send.
class JsJson {
  const JsJson(this.bytes);

  final List<int> bytes;
}

final Converter<List<int>, Object?> _decoder = utf8.decoder.fuse(json.decoder);
final Converter<Object?, List<int>> _encoder = JsonUtf8Encoder();

class JsEngine {
  JsEngine(
    this._host, {
    int limitMs = 10000,
    int memoryMb = 512,
    this._describe,
    this._onUnhandled,
  }) : _js = jsNew(limitMs, memoryMb);

  static const int _eval = 0, _call = 1, _script = 2, _jobs = 3;
  static const int _done = 0, _failed = 1, _waitsHost = 2;
  static const int _json = 0, _error = 1, _string = 2, _bytes = 3, _abort = 4;

  final JsHost _host;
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

  FutureOr<Object?> eval(String source, String name) => _start(_eval, utf8.encode(source), utf8.encode(name));

  /// [eval] with top level await. The source can be an ES module too.
  FutureOr<Object?> evalScript(String source, String name) =>
      _start(_script, utf8.encode(source), utf8.encode(name));

  /// Calls the global function [name] with one JSON value.
  FutureOr<Object?> call(String name, [Object? arg]) => _start(_call, utf8.encode(name), switch (arg) {
    null => Uint8List(0),
    JsJson(:final List<int> bytes) => bytes,
    _ => _encoder.convert(arg),
  });

  FutureOr<Object?> _start(int kind, List<int> a, List<int> b) {
    if (_closing) throw StateError('the JavaScript engine is closed');
    final Pointer<Uint8> m = malloc<Uint8>(a.length + b.length + 1);
    m.asTypedList(a.length + b.length)
      ..setAll(0, a)
      ..setAll(a.length, b);
    final Pointer<JsTask> t = jsStart(
      _js,
      kind,
      m,
      a.length,
      m + a.length,
      b.length,
    );
    malloc.free(m);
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
          final Object? v = _data(s, false);
          return _finish(t, done, v, null);
        case _failed:
          final Map<String, dynamic> e =
              _decoder.convert(s.data.asTypedList(s.len))!
                  as Map<String, dynamic>;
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
              s.op & ~(jsonArg | _noWait),
              _data(s, s.op & jsonArg != 0),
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

  static Object? _data(JsTask s, bool json) {
    if (s.dataKind == 1 && !json) return utf8.decode(s.data.asTypedList(s.len), allowMalformed: true);
    return s.len == 0 ? null : _decoder.convert(s.data.asTypedList(s.len));
  }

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
      jsResume(_js, t, _json, nullptr, 0);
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
      jsResume(_js, t, _json, nullptr, 0);
    } else if (v is Uint8List) {
      _send(t, _bytes, v);
    } else if (v is JsText) {
      _send(t, _string, utf8.encode(v.value));
    } else if (v is JsJson) {
      _send(t, _json, v.bytes);
    } else {
      final List<int> json;
      try {
        json = _encoder.convert(v);
      } catch (e) {
        return _replyError(t, e);
      }
      _send(t, _json, json);
    }
  }

  void _replyError(Pointer<JsTask> t, Object e) {
    final Object d = e is JsHostError ? e.json : _describe?.call(e) ?? <String, Object?>{'message': '$e'};
    _send(t, _error, d is JsJson ? d.bytes : _encoder.convert(d));
  }

  void _send(Pointer<JsTask> t, int kind, List<int> data) {
    // JS_ParseJSON needs a zero byte after the text.
    final Pointer<Uint8> m = malloc<Uint8>(data.length + 1);
    m.asTypedList(data.length + 1)
      ..setAll(0, data)
      ..[data.length] = 0;
    jsResume(_js, t, kind, m, data.length);
    malloc.free(m);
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
  }
}
