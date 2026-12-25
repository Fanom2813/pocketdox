// Dart only: the Dart half of the bridge to the scripts (js/bridge.js is the other half, and has the rules).
// Go needs no such file: goja reads the methods and fields of a Go value with reflection, here they are in
// tables (HostType).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../core/base.dart';
import '../../core/errors.dart';
import '../../core/field.dart';
import '../../core/record_model.dart';
import '../../core/record_shape.dart';
import '../../core/event_request.dart';
import '../../core/events.dart' show EnrichBatchHandler, EnrichBatcher, RecordEnrichEvent;
import '../../native/js_engine.dart';
import '../../tools/cast.dart';
import '../../tools/hook/hook.dart';
import '../../tools/types/types.dart';
import 'binds.dart' show recordSnapshot;
import 'js.g.dart';

typedef Getter<T> = Object? Function(T o);
typedef Setter<T> = void Function(T o, Args a);
typedef Method<T> = FutureOr<Object?> Function(T o, Args a);

/// What scripts see of a Dart class.
class HostType<T extends Object> {
  HostType(
    this.name, {
    this.parent = '',
    this.props = const <String, Never>{},
    this.methods = const <String, Never>{},
    this.pure = const <String, Never>{},
    this.self = const <String, Never>{},
    this.keep = const <String, Never>{},
    this.make = const <String, Never>{},
    this.json,
    this.text = false,
    this.doc,
    this.load,
    this.docKeys,
  });

  final String name;
  final String parent;

  /// The properties, with a setter if scripts can set them. All are read together, but for the ones with a `~`.
  final Map<String, (Getter<T>, Setter<T>?)> props;

  /// The methods. [pure] ones change nothing, [self] ones return their object, so the script does not wait for
  /// them, and [keep] ones hold the functions that they get.
  final Map<String, Method<T>> methods, pure, self, keep;

  /// Like [methods]: they make an object of the type after the `|` of the name, and the script does not wait.
  final Map<String, Method<T>> make;

  /// What `JSON.stringify` gives, else [doc] or `toJson()`.
  final Getter<T>? json;

  /// Whether toString() gives a text that means something.
  final bool text;

  /// For a class that is like its JSON: the properties are the keys of [doc], and [load] sets some of them.
  final Map<String, Object?> Function(T o)? doc;
  final void Function(T o, Map<String, Object?> data)? load;
  final List<String> Function()? docKeys;

  late final Map<String, Method<T>> _all = <String, Method<T>>{
    for (final MapEntry<String, Method<T>> e in make.entries) e.key.split('|').first: e.value,
    ...methods,
    ...pure,
    ...self,
    ...keep,
  };

  List<(String, Getter<T>)>? _eager;

  bool matches(Object o) => o is T;

  Map<String, Object?> describe() => <String, Object?>{
    'parent': parent,
    'string': text,
    'props': <String>[...?docKeys?.call(), ...props.keys],
    'methods': <List<String>>[
      for (final String k in methods.keys) <String>[k, '', ''],
      for (final String k in pure.keys) <String>[k, 'pure', ''],
      for (final String k in self.keys) <String>[k, 'self', ''],
      for (final String k in keep.keys) <String>[k, 'keep', ''],
      for (final String k in make.keys) <String>[k.split('|').first, 'make', k.split('|').last],
    ],
  };

  /// Calls [method] of [o]. Also `.` (all properties), `.name` and `=name`.
  FutureOr<Object?> call(ScriptHost host, Object o, String method, Args a) {
    final T self = o as T;
    final Method<T>? m = _all[method];
    if (m != null) return m(self, a);
    final HostType<Object>? up = parent == '' ? null : host.typeNamed(parent);
    switch (method) {
      case '.':
        final List<(String, Getter<T>)> own = _eager ??= <(String, Getter<T>)>[
          for (final MapEntry<String, (Getter<T>, Setter<T>?)> e in props.entries)
            if (!e.key.startsWith('~')) (e.key, e.value.$1),
        ];
        final Map<String, Object?> m = <String, Object?>{};
        if (up != null) m.addAll(up.call(host, o, '.', a) as Map<String, Object?>? ?? const <String, Object?>{});
        if (doc != null) m.addAll(doc!(self));
        for (int i = 0; i < own.length; i++) {
          m[own[i].$1] = own[i].$2(self);
        }
        return m;
      case 'toJSON':
        if (json != null) return Plain(json!(self));
        if (up != null && up._hasJson) return Plain(up._json(o));
        return Plain(doc != null ? doc!(self) : _toJson(o));
      case 'toString':
        return '$o';
      case 'load' when load != null:
        load!(self, a.map(0));
        return null;
    }
    if (method.startsWith('.')) {
      final (Getter<T>, Setter<T>?)? p = props['~${method.substring(1)}'] ?? props[method.substring(1)];
      if (p != null) return p.$1(self);
    } else if (method.startsWith('=')) {
      final String name = method.substring(1);
      final (Getter<T>, Setter<T>?)? p = props[name] ?? props['~$name'];
      if (p?.$2 case final Setter<T> set) {
        set(self, a);
        return null;
      }
      if (p == null && load != null && docKeys!().contains(name)) {
        load!(self, <String, Object?>{name: a[0]});
        return null;
      }
      if (p != null) throw AppError('Cannot assign to read only property "$name" of $name');
    }
    if (up != null) return up.call(host, o, method, a);
    throw AppError('$name has no ${method.replaceAll(RegExp('^[.=]'), '')}');
  }

  bool get _hasJson => json != null;
  Object? _json(Object o) => json!(o as T);

  /// Sets the properties of [o] that are in [data].
  void assign(ScriptHost host, Object o, Map<String, Object?> data) {
    final T self = o as T;
    data.forEach((String k, Object? v) => (props[k] ?? props['~$k'])?.$2?.call(self, Args(host, <Object?>[v])));
  }

  static Object? _toJson(Object o) {
    try {
      // ignore: avoid_dynamic_calls
      return (o as dynamic).toJson();
    } on NoSuchMethodError {
      return const <String, Object?>{};
    }
  }
}

/// A value that goes as JSON, also when it has objects that are references else.
class Plain {
  const Plain(this.value);

  final Object? value;
}

/// A list or bytes that go as a reference.
class Ref {
  const Ref(this.object);

  final Object object;
}

/// A function of a script, as Dart calls it.
class JsFunction implements EnrichBatchHandler {
  JsFunction(this._host, this._id);

  /// Whether the engine can run it for a whole list.
  bool get canBatch => _isTail;

  /// Whether a function in JavaScript does nothing after `return e.next()`, see __batch in bridge.js.
  bool _isTail = false;

  @override
  EnrichBatcher get batcher => _host;

  final ScriptHost _host;
  final int _id;

  FutureOr<Object?> call([List<Object?> args = const <Object?>[]]) => _host._invoke(_id, false, null, args);

  /// Runs it as a handler: [app] is the `$app` of the script, and an error that it returns is thrown.
  FutureOr<void> handle(BaseApp app, Event e) {
    final FutureOr<Object?> r;
    try {
      r = _host._invoke(_id, true, app, <Object?>[e]);
    } catch (err) {
      throw _normalize(err);
    }
    if (r is Future<Object?>) {
      return r.then<void>((Object? v) => _end(v, e), onError: (Object err, StackTrace st) {
        Error.throwWithStackTrace(_normalize(err), st);
      });
    }
    return _end(r, e);
  }

  FutureOr<void> _end(Object? r, Event e) {
    // (a script that ended with `return e.next()` leaves the call to Dart, see __invoke in bridge.js)
    if (r != true) {
      _check(r);
      return null;
    }
    final FutureOr<void> n;
    try {
      n = e.next();
    } catch (err) {
      throw _normalize(err);
    }
    if (n is! Future<void>) return null;
    return n.then<void>((_) {}, onError: (Object err, StackTrace st) {
      Error.throwWithStackTrace(_normalize(err), st);
    });
  }

  /// Runs it with another `$app`.
  FutureOr<Object?> callWith(BaseApp app, List<Object?> args) => _host._invoke(_id, false, app, args);

  void _check(Object? r) {
    if (r is Exception) throw _normalize(r);
  }

  /// The next script gets the error as a new one (a GoError with this value), like in PocketBase.
  Object _normalize(Object err) {
    if (err is! JsException) _host._thrown[err] = null;
    return err;
  }
}

/// The arguments of a call.
class Args {
  Args(this.host, this.list);

  static Args none(ScriptHost host) => Args(host, const <Object?>[]);

  final ScriptHost host;
  final List<Object?> list;

  int get length => list.length;

  Object? operator [](int i) => i < list.length ? list[i] : null;

  Never _wrong(int i, String type) =>
      throw AppError('invalid argument ${i + 1}: expected $type, got ${host.describeValue(this[i])}');

  String str(int i, [String or = '']) => switch (this[i]) {
    null => or,
    final String s => s,
    final Object v when v is num || v is bool || v is JsonRaw || v is DateTimeValue => toStringValue(v),
    _ => _wrong(i, 'a string'),
  };

  int integer(int i, [int or = 0]) => switch (this[i]) {
    null => or,
    final num n => n.toInt(),
    final bool b => b ? 1 : 0,
    final String s => int.tryParse(s) ?? _wrong(i, 'a number'),
    _ => _wrong(i, 'a number'),
  };

  bool boolean(int i) => switch (this[i]) {
    null => false,
    final bool b => b,
    final num n => n != 0,
    final String s => s != '',
    _ => true,
  };

  Map<String, Object?> map(int i) => switch (this[i]) {
    null => <String, Object?>{},
    final Map<String, Object?> m => m,
    _ => _wrong(i, 'an object'),
  };

  List<Object?> items(int i) => switch (this[i]) {
    null => <Object?>[],
    final List<Object?> l => l,
    _ => _wrong(i, 'an array'),
  };

  List<String> strings(int i) => <String>[for (final Object? v in items(i)) toStringValue(v)];

  /// The arguments from [i] on.
  List<Object?> rest(int i) => i < list.length ? list.sublist(i) : const <Object?>[];

  /// The same for strings. (An array in place of them is fine too.)
  List<String> restStrings(int i) => <String>[
    for (final Object? v in rest(i))
      if (v is List<Object?>) ...v.map(toStringValue) else toStringValue(v),
  ];

  Uint8List bytes(int i) => switch (this[i]) {
    null => Uint8List(0),
    final Uint8List b => b,
    final String s => utf8.encode(s),
    final JsonRaw r => utf8.encode(r.raw),
    final List<Object?> l => Uint8List.fromList(<int>[for (final Object? v in l) toInt(v)]),
    _ => _wrong(i, 'bytes'),
  };

  Duration nanoseconds(int i) => Duration(microseconds: integer(i) ~/ 1000);

  T of<T extends Object>(int i) {
    final Object? v = this[i];
    return v is T ? v : _wrong(i, 'a $T');
  }

  T? opt<T extends Object>(int i) => this[i] == null ? null : of<T>(i);

  List<T> listOf<T extends Object>(int i) => _cast<T>(i, items(i));

  List<T> restOf<T extends Object>(int i) => _cast<T>(i, <Object?>[
    for (final Object? v in rest(i))
      if (v is List<Object?> && v is! T) ...v else ?v,
  ]);

  List<T> _cast<T extends Object>(int i, List<Object?> v) => <T>[
    for (final Object? x in v) x is T ? x : _wrong(i, 'a list of $T'),
  ];
}

/// One engine with the scripts of an isolate, and everything of Dart that they can reach.
class ScriptHost implements EnrichBatcher {
  ScriptHost(
    this.app, {
    required this.types,
    required this.functions,
    required this.info,
    this.onHook,
    this.scriptApp = true,
    int limitMs = 10000,
  }) {
    _named = <String, HostType<Object>>{for (final HostType<Object> t in types) t.name: t};
    engine = JsEngine(
      _answer,
      limitMs: limitMs,
      describe: _describe,
      onUnhandled: () => engine.call('__reportUnhandled'),
      codec: _Codec(this),
    );
    engine.eval(preludeJs, '<pb>');
    if (scriptApp) engine.call('__setApp', app);
  }

  final BaseApp app;

  @override
  FutureOr<void> enrich(
    App app,
    RequestInfo info,
    List<Record> records,
    List<Object> handlers,
    FutureOr<void> Function() last,
  ) {
    if (_closed) throw const AppError('the script is not loaded any more');
    return _enrichJs(app, info, records, handlers, last, 0);
  }

  /// The most records of one call, because a call has one time limit.
  static const int _jsBatch = 64;

  /// Runs the handlers for the records from [from] on.
  FutureOr<void> _enrichJs(
    App app,
    RequestInfo info,
    List<Record> records,
    List<Object> handlers,
    FutureOr<void> Function() last,
    int from,
  ) {
    final int to = from + _jsBatch < records.length ? from + _jsBatch : records.length;
    final FutureOr<Object?> r = _invokeNamed('__batch', <Object?>[
      <Object?>[for (final Object h in handlers) (h as JsFunction)._id],
      identical(app, this.app) ? null : app,
      <Object?>[
        for (int i = from; i < to; i++)
          RecordEnrichEvent()
            ..app = app
            ..requestInfo = info
            ..record = records[i],
      ],
    ]);
    FutureOr<void> then(Object? v) {
      if (v is Exception) throw v;
      if (v != true) return null;
      return to < records.length ? _enrichJs(app, info, records, handlers, last, to) : last();
    }

    return r is Future<Object?> ? r.then<void>(then) : then(r);
  }

  /// The first one that matches an object is its type.
  final List<HostType<Object>> types;
  late final Map<String, HostType<Object>> _named;

  /// The functions of the namespaces and the constructors.
  final Map<String, FutureOr<Object?> Function(Args a)> functions;

  /// What scripts ask for when they start, eg. the names of the hooks.
  final Map<String, Object?> info;

  /// `onRecordCreate(handler, ...tags)` and so on.
  final void Function(String name, JsFunction handler, List<String> tags, String id, int priority)? onHook;
  final bool scriptApp;
  late final JsEngine engine;

  final Map<int, Object> _objects = <int, Object>{};
  final Map<Object, int> _ids = Map<Object, int>.identity();
  int _lastId = 0;
  int _collectAt = 20000;

  Expando<int> _thrown = Expando<int>();

  final Map<int, Timer> _timers = <int, Timer>{};

  int get objectCount => _objects.length;

  HostType<Object> typeNamed(String name) => _named[name] ?? (throw AppError('unknown type $name'));

  static final Expando<Map<Type, HostType<Object>>> _typeCache = Expando<Map<Type, HostType<Object>>>();
  late final Map<Type, HostType<Object>> _typeOf = _typeCache[types] ??= <Type, HostType<Object>>{};

  HostType<Object> typeOf(Object o) =>
      _typeOf[o.runtimeType] ??= types.firstWhere((HostType<Object> t) => t.matches(o));

  // ---- files

  /// Runs a file. It can use `await` outside of a function.
  Future<void> run(String source, String file) async {
    try {
      await engine.evalScript(source, file);
    } on JsException catch (e) {
      throw _restore(e);
    }
  }

  /// Runs a script and gives its value, for the tests.
  Future<Object?> evaluate(String source, [String file = 'pb.js']) async {
    final int id = ++_evaluations;
    final Completer<Object?> done = Completer<Object?>();
    _results[id] = done;
    try {
      await engine.evalScript('__result($id, eval(${jsonEncode(source)}))', file);
      return await done.future;
    } on JsException catch (e) {
      throw _restore(e);
    } finally {
      _results.remove(id);
    }
  }

  int _evaluations = 0;
  final Map<int, Completer<Object?>> _results = <int, Completer<Object?>>{};

  /// Sets a global variable.
  void set(String name, Object? value) => engine.call('__set', <Object?>[name, value]);

  // ---- calls from scripts

  static const int _opCall = 1, _opType = 2, _opFlush = 3, _opLog = 4, _opInfo = 5, _opHook = 6;

  FutureOr<Object?> _answer(int op, Object? arg, Uint8List? bytes) {
    try {
      return _answerOp(op, arg);
    } finally {
      _pending = false;
    }
  }

  FutureOr<Object?> _answerOp(int op, Object? arg) {
    switch (op) {
      case _opCall:
        final List<Object?> m = arg! as List<Object?>;
        _runOps(m[3]! as List<Object?>);
        final Object? target = m[0] == 0 ? null : _object(m[0]! as int);
        final Args a = Args(this, _resolve(m[2])! as List<Object?>);
        _release();
        final FutureOr<Object?> r = _call(target, m[1]! as String, a, m[0]! as int);
        return r is Future<Object?> ? r.then(_reply) : _reply(r);
      case _opFlush:
        _runOps(arg! as List<Object?>);
        _release();
        return null;
      case _opType:
        return typeNamed(arg! as String).describe();
      case _opLog:
        final List<Object?> m = arg! as List<Object?>;
        _log('${m[0]}', '${m[1]}');
        return null;
      case _opInfo:
        return info[arg];
      case _opHook:
        final List<Object?> m = _resolve(arg)! as List<Object?>;
        final Args a = Args(this, m);
        if (a.boolean(5)) a.of<JsFunction>(1)._isTail = true;
        onHook?.call(a.str(0), a.of<JsFunction>(1), Args(this, a.items(2)).restStrings(0), a.str(3), a.integer(4));
        return null;
    }
    throw AppError('unknown operation $op');
  }

  Object _object(int id) => _objects[id] ?? (throw const AppError('the object is not available any more'));

  Object objectAt(int id) => _object(id);

  /// Runs the calls that did not wait for an answer: [target, method, args, id of the result].
  void _runOps(List<Object?> ops) {
    for (final Object? op in ops) {
      final List<Object?> m = op! as List<Object?>;
      final int target = m[0]! as int, result = m[3]! as int;
      final FutureOr<Object?> r = _call(
        target == 0 ? null : _object(target),
        m[1]! as String,
        Args(this, _resolve(m[2])! as List<Object?>),
        target,
      );
      if (r is Future<Object?>) throw AppError('${m[1]} can not wait');
      if (result != 0) _rebind(result, r! as Object);
    }
  }

  FutureOr<Object?> _call(Object? target, String method, Args a, int id) {
    if (target == null) {
      if (method == '__result') {
        _results[a.integer(0)]?.complete(a[1]);
        return null;
      }
      final FutureOr<Object?> Function(Args a)? f = functions[method];
      if (f == null) throw AppError('$method is not available here');
      return f(a);
    }
    return typeOf(target).call(this, target, method, a);
  }

  /// Makes [o] the object of a reference.
  void _rebind(int id, Object o) {
    final Object? old = _objects[id];
    if (old != null && _ids[old] == id) _ids.remove(old);
    _objects[id] = o;
    _ids[o] = id;
  }

  /// Puts [o] into the place of [old], eg. the record that a query has found.
  void replace(Object old, Object o) {
    final int? id = _ids[old];
    if (id != null) _rebind(id, o);
  }

  /// Forgets the objects that no script uses any more. It has to run before something is sent: an object that
  /// is sent again gets a new number then.
  void _release() {
    for (final int id in engine.takeReleased()) {
      final Object? o = _objects.remove(id);
      if (o != null && _ids[o] == id) _ids.remove(o);
    }
    // (objects in a circle of scripts objects are only freed by the collector, which does not know their size)
    if (_objects.length > _collectAt) {
      scheduleMicrotask(() {
        if (_closed) return;
        engine.collect();
        _release();
        _collectAt = _objects.length * 2 < 20000 ? 20000 : _objects.length * 2;
      });
      _collectAt = 1 << 62;
    }
  }

  // ---- values

  /// The objects that a script made in the calls that wait are not known when the message is read.
  bool _pending = false;

  /// Gives the objects for the numbers that were not known when the message was read.
  Object? _resolve(Object? v) {
    return _pending ? _fill(v) : v;
  }

  /// [_resolve] for a value that nothing else reads after it.
  Object? _take(Object? v) {
    final Object? r = _resolve(v);
    _pending = false;
    return r;
  }

  Object? _fill(Object? v) {
    switch (v) {
      case _Pending(:final int id):
        return _object(id);
      case List<Object?>():
        for (int i = 0; i < v.length; i++) {
          final Object? x = v[i];
          if (x is _Pending || x is List<Object?> || x is Map<String, Object?>) v[i] = _fill(x);
        }
      case Map<String, Object?>():
        for (final MapEntry<String, Object?> e in v.entries) {
          final Object? x = e.value;
          if (x is _Pending || x is List<Object?> || x is Map<String, Object?>) v[e.key] = _fill(x);
        }
    }
    return v;
  }

  void _write(JsWriter w, Object v) {
    switch (v) {
      case DateTimeValue():
        w.special(12, v.toString());
      case JsonRaw():
        w.special(13, v.raw);
      case GeoPoint():
        w.geo(toDouble(v.asMap()['lon']), toDouble(v.asMap()['lat']));
      case DateTime():
        w.time(v.millisecondsSinceEpoch);
      case Duration():
        w.value(v.inMicroseconds * 1000);
      case BigInt():
        w.str('$v');
      case Ref(:final Object object):
        if (object is Uint8List) {
          w.bytes(object);
        } else {
          _reference(w, object);
        }
      case JsFunction():
        w.value(null);
      case Object():
        _reference(w, v);
    }
  }

  void _reference(JsWriter w, Object o) {
    final int id = _ids[o] ??= () {
      _objects[++_lastId] = o;
      return _lastId;
    }();
    if (o is Function) return w.function(id);
    // a record comes with its plain values, so that reading them needs no call
    if (o is Record) {
      w.reference(id, typeOf(o).name, 1);
      final int at = w.startBlob();
      _writeSnapshot(w, o);
      return w.endBlob(at);
    }
    // an event comes with its properties: a handler reads them, mostly e.record
    if (o is Event) {
      final HostType<Object> t = typeOf(o);
      w.reference(id, t.name, 2);
      return w.value(t.call(this, o, '.', Args.none(this)));
    }
    w.reference(id, typeOf(o).name, 0);
  }

  /// [recordSnapshot] written into [w] with no map in between.
  void _writeSnapshot(JsWriter w, Record r) {
    final RecordShape s = r.currentShape;
    final int at = w.startMap();
    int n = 0;
    if (s.idIndex < 0) {
      w.text('id');
      w.str(r.id);
      n++;
    }
    final List<Field> fields = s.fields;
    for (int i = 0; i < fields.length; i++) {
      final Object? v = r.getAt(i);
      if (v == null || v is String || v is bool || v is int || v is double && v.isFinite || v is List<String>) {
        w.text(fields[i].name);
        w.value(v);
        n++;
      }
    }
    w.endMap(at, n);
  }

  Object? _reply(Object? v) {
    _release();
    return switch (v) {
      null || Uint8List() || String() => v,
      // the JSON of an object, with no references in it
      Plain(:final Object? value) => JsJson(utf8.encode(encodeJson(value))),
      FieldsList() => Ref(v),
      _ => v,
    };
  }

  String describeValue(Object? v) => switch (v) {
    null => 'null',
    String() => 'a string',
    num() => 'a number',
    bool() => 'a boolean',
    List<Object?>() => 'an array',
    Map<Object?, Object?>() => 'an object',
    JsFunction() => 'a function',
    final Object o => typeOf(o).name,
  };

  // ---- errors

  /// What a script gets for an error of Dart.
  Object _describe(Object e) {
    _release();
    final int? thrown = _thrown[e];
    final String message;
    if (e is Error) {
      // a mistake in our code or in the arguments, the details are in the logs
      app.logger().error('[jsvm] internal error', <Object?>['error', e, 'trace', '${e.stackTrace}']);
      if (app.isDev()) _log('error', 'Internal error: $e\n${e.stackTrace}');
      message = switch (e) {
        // (of a cast or a `!`)
        TypeError() => 'invalid operation: an argument is missing or has the wrong type',
        ArgumentError() || StateError() || UnsupportedError() => 'invalid operation: $e',
        _ => 'invalid operation',
      };
    } else {
      message = errorMessage(e);
    }
    final bool known = e is Exception && e is! JsException && e is! JsHostError;
    return <String, Object?>{'message': message, 't': ?thrown, if (known) 'v': e};
  }

  /// The error of Dart that a script let through, else the one of the script with its file and line.
  Object _restore(JsException e) {
    final Object? info = e.value;
    if (info is! Map<String, Object?>) return e;
    final Object? value = _take(info['v']);
    final int? id = info['t'] as int?;
    final Object result;
    if (value is Exception || value is Error) {
      result = value!;
    } else {
      final String where = e.stack.split('\n').first.trim();
      final String what = value == null ? e.message : describeValue(value);
      result = JsException(where == '' ? what : '$what $where', stack: e.stack);
    }
    _thrown[result] = id;
    return result;
  }

  // ---- calls to scripts

  int _running = 0;

  FutureOr<Object?> _invoke(int fn, bool handler, BaseApp? app, List<Object?> args) =>
      _invokeNamed('__invoke', <Object?>[fn, handler, app, ...args]);

  FutureOr<Object?> _invokeNamed(String name, List<Object?> args) {
    if (_closed) throw const AppError('the script is not loaded any more');
    _release();
    final FutureOr<Object?> r;
    try {
      r = engine.call(name, args);
    } on JsException catch (e) {
      throw _restore(e);
    }
    if (r is! Future<Object?>) return _take(r);
    _running++;
    return r
        .then(_take, onError: (Object e, StackTrace st) {
          Error.throwWithStackTrace(e is JsException ? _restore(e) : e, st);
        })
        .whenComplete(() {
          _running--;
          if (_retired) _closeIfIdle();
        });
  }

  void drop(JsFunction f) {
    if (!_closed) engine.call('__drop', f._id);
  }

  // ---- timers

  /// The intervals wait for the server, or a console command would never end.
  List<void Function()>? _intervals = <void Function()>[];

  void startIntervals() {
    final List<void Function()> all = _intervals ?? const <void Function()>[];
    _intervals = null;
    for (final void Function() f in all) {
      f();
    }
  }

  void startTimer(int id, int milliseconds, bool repeat, JsFunction f) {
    if (_retired) return;
    if (repeat && _intervals != null) {
      _intervals!.add(() => startTimer(id, milliseconds, true, f));
      return;
    }
    void run() {
      if (!repeat) _timers.remove(id);
      Future<void>(() => f()).catchError((Object e) => _log('error', errorMessage(e)))
          .whenComplete(() {
            if (!repeat) drop(f);
          });
    }

    final Duration d = Duration(milliseconds: milliseconds);
    _timers[id] = repeat ? Timer.periodic(d, (_) => run()) : Timer(d, run);
  }

  void clearTimer(int id) => _timers.remove(id)?.cancel();

  // ---- output

  void Function(String level, String message)? onLog;

  void _log(String level, String message) {
    if (onLog != null) return onLog!(level, message);
    String two(int n) => '$n'.padLeft(2, '0');
    final DateTime d = DateTime.now();
    final String line =
        '${d.year}/${two(d.month)}/${two(d.day)} ${two(d.hour)}:${two(d.minute)}:${two(d.second)} $message';
    (level == 'log' || level == 'info' || level == 'debug' ? stdout : stderr).writeln(line);
    if (level == 'unhandled' && app.isBootstrapped()) app.logger().error(message);
  }

  // ---- the end

  bool _closed = false, _retired = false;

  bool get closed => _closed;

  /// Closes the engine when its last script has ended. New scripts are in another engine.
  void retire() {
    if (_retired) return;
    _retired = true;
    _stopTimers();
    // (the timer is for scripts that nobody waits for)
    if (!_closeIfIdle()) Timer.periodic(const Duration(seconds: 1), (Timer t) => _closeIfIdle() ? t.cancel() : null);
  }

  bool _closeIfIdle() {
    if (!_closed && (_running > 0 || engine.waiting > 0)) return false;
    close();
    return true;
  }

  void _stopTimers() {
    for (final Timer t in _timers.values) {
      t.cancel();
    }
    _timers.clear();
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _stopTimers();
    engine.close();
    _objects.clear();
    _ids.clear();
    _thrown = Expando<int>();
  }
}

/// A reference to an object that a script made in a call that waits.
class _Pending {
  _Pending(this.id);

  final int id;
}

class _Codec implements JsCodec {
  _Codec(this._host);

  final ScriptHost _host;

  @override
  Object? object(int id) {
    final Object? o = _host._objects[id];
    if (o != null) return o;
    _host._pending = true;
    return _Pending(id);
  }

  @override
  Object? function(int id) => JsFunction(_host, id);

  @override
  Object? date(String text) => DateTimeValue.parse(text);

  @override
  Object? jsonRaw(String text) => JsonRaw(text);

  @override
  Object? geo(double lon, double lat) => GeoPoint(lon: lon, lat: lat);

  @override
  Object? time(int milliseconds) => DateTime.fromMillisecondsSinceEpoch(milliseconds, isUtc: true);

  @override
  Object? error(String message, String stack, Object? value) {
    return value is Exception ? value : JsException(message, stack: stack, value: value);
  }

  @override
  void write(JsWriter w, Object v) => _host._write(w, v);
}

/// The text of an error for people: no `Exception: ` before it.
String errorMessage(Object e) {
  final String s = '$e';
  return s.startsWith('Exception: ') ? s.substring(11) : s;
}
