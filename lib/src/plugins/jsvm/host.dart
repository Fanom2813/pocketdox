// Dart only: the Dart half of the bridge to the scripts (js/bridge.js is the other half, and has the rules).
// Go needs no such file: goja reads the methods and fields of a Go value with reflection, here they are in
// tables (HostType).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../core/base.dart';
import '../../core/errors.dart';
import '../../core/record_model.dart';
import '../../native/js_engine.dart';
import '../../tools/cast.dart';
import '../../tools/hook/hook.dart';
import '../../tools/security/security.dart';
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
        return <String, Object?>{
          if (up != null) ...?up.call(host, o, '.', a) as Map<String, Object?>?,
          ...?doc?.call(self),
          for (final MapEntry<String, (Getter<T>, Setter<T>?)> e in props.entries)
            if (!e.key.startsWith('~')) e.key: e.value.$1(self),
        };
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
class JsFunction {
  JsFunction(this._host, this._id);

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
      return r.then<void>(_check, onError: (Object err, StackTrace st) {
        Error.throwWithStackTrace(_normalize(err), st);
      });
    }
    _check(r);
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
class ScriptHost {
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
    );
    engine.eval(preludeJs, '<pb>');
    if (scriptApp) engine.call('__setApp', _json(app));
  }

  final BaseApp app;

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

  // a key that data from outside can not have (bridge.js explains it)
  final String _key = '\u0001${randomString(24)}';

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
  void set(String name, Object? value) => engine.call('__set', _json(<Object?>[name, value]));

  // ---- calls from scripts

  static const int _opKey = 0, _opCall = 1, _opType = 2, _opFlush = 3, _opLog = 4, _opInfo = 5, _opHook = 6;

  FutureOr<Object?> _answer(int op, Object? arg, Uint8List? bytes) {
    switch (op) {
      case _opCall:
        final List<Object?> m = arg! as List<Object?>;
        _runOps(m[3]! as List<Object?>, bytes);
        final Object? target = m[0] == 0 ? null : _object(m[0]! as int);
        final Args a = Args(this, _decode(m[2], bytes)! as List<Object?>);
        _release();
        final FutureOr<Object?> r = _call(target, m[1]! as String, a, m[0]! as int);
        return r is Future<Object?> ? r.then(_reply) : _reply(r);
      case _opFlush:
        _runOps(arg! as List<Object?>, bytes);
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
        final List<Object?> m = _decode(arg, bytes)! as List<Object?>;
        final Args a = Args(this, m);
        onHook?.call(a.str(0), a.of<JsFunction>(1), Args(this, a.items(2)).restStrings(0), a.str(3), a.integer(4));
        return null;
      case _opKey:
        return JsText(_key);
    }
    throw AppError('unknown operation $op');
  }

  Object _object(int id) => _objects[id] ?? (throw const AppError('the object is not available any more'));

  Object objectAt(int id) => _object(id);

  /// Runs the calls that did not wait for an answer: [target, method, args, id of the result].
  void _runOps(List<Object?> ops, Uint8List? bytes) {
    for (final Object? op in ops) {
      final List<Object?> m = op! as List<Object?>;
      final int target = m[0]! as int, result = m[3]! as int;
      final FutureOr<Object?> r = _call(
        target == 0 ? null : _object(target),
        m[1]! as String,
        Args(this, _decode(m[2], bytes)! as List<Object?>),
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

  Object? _decode(Object? v, Uint8List? bytes) {
    if (v is List<Object?>) {
      for (int i = 0; i < v.length; i++) {
        final Object? x = v[i];
        if (x is List<Object?> || x is Map<String, Object?>) v[i] = _decode(x, bytes);
      }
      return v;
    }
    if (v is! Map<String, Object?>) return v;
    switch (v[_key]) {
      case null:
        for (final MapEntry<String, Object?> e in v.entries) {
          final Object? x = e.value;
          // (an existing key can be set during the loop)
          if (x is List<Object?> || x is Map<String, Object?>) v[e.key] = _decode(x, bytes);
        }
        return v;
      case 'r':
        return _object(v['i']! as int);
      case 'f':
        return JsFunction(this, v['i']! as int);
      case 'd':
        return DateTimeValue.parse(v['v']);
      case 't':
        return DateTime.fromMillisecondsSinceEpoch((v['v']! as num).toInt(), isUtc: true);
      case 'j':
        return JsonRaw('${v['v']}');
      case 'g':
        return GeoPoint(lon: toDouble(v['lon']), lat: toDouble(v['lat']));
      case 'b':
        final int from = v['o']! as int;
        return Uint8List.sublistView(bytes ?? Uint8List(0), from, from + (v['n']! as int));
      case 'x':
        final Object? value = _decode(v['v'], bytes);
        return value is Exception ? value : JsException('${v['m']}', stack: '${v['s'] ?? ''}', value: value);
    }
    return v;
  }

  bool _special = false;
  late final Converter<Object?, List<int>> _encoder = JsonUtf8Encoder(null, _toEncodable);

  Map<String, Object?> _marker(String kind, Map<String, Object?> m) {
    _special = true;
    return <String, Object?>{_key: kind, ...m};
  }

  Object? _toEncodable(Object? v) {
    switch (v) {
      case DateTimeValue():
        return _marker('d', <String, Object?>{'v': v.toString()});
      case JsonRaw():
        return _marker('j', <String, Object?>{'v': v.raw});
      case GeoPoint():
        return _marker('g', v.asMap());
      case DateTime():
        return _marker('t', <String, Object?>{'v': v.millisecondsSinceEpoch});
      case Duration():
        return v.inMicroseconds * 1000;
      case double():
        return _marker('n', <String, Object?>{'v': '$v'});
      case BigInt():
        return '$v';
      case Map<Object?, Object?>():
        return <String, Object?>{for (final MapEntry<Object?, Object?> e in v.entries) '${e.key}': e.value};
      case Iterable<Object?>():
        return v.toList();
      case Ref(:final Object object):
        if (object is Uint8List) return _marker('b', <String, Object?>{'v': base64Encode(object)});
        return _reference(object);
      case JsFunction():
        return null;
      case Object():
        return _reference(v);
    }
    return null;
  }

  Map<String, Object?> _reference(Object o) {
    final int id = _ids[o] ??= () {
      _objects[++_lastId] = o;
      return _lastId;
    }();
    if (o is Function) return _marker('f', <String, Object?>{'i': id});
    // a record comes with its plain values, so that reading them needs no call
    if (o is Record) return _marker('r', <String, Object?>{'i': id, 't': typeOf(o).name, 's': recordSnapshot(o)});
    // an event comes with its properties: a handler reads them, mostly e.record
    if (o is Event) {
      final HostType<Object> t = typeOf(o);
      return _marker('r', <String, Object?>{'i': id, 't': t.name, 'p': t.call(this, o, '.', Args.none(this))});
    }
    return _marker('r', <String, Object?>{'i': id, 't': typeOf(o).name});
  }

  JsJson _json(Object? v) {
    _special = false;
    final List<int> b = _encoder.convert(v);
    if (!_special) return JsJson(b);
    // ["key", value]: the reader knows that it has to look for markers
    return JsJson(
      (BytesBuilder(copy: false)
            ..add(utf8.encode('[${jsonEncode(_key)},'))
            ..add(b)
            ..addByte(0x5D))
          .takeBytes(),
    );
  }

  Object? _reply(Object? v) {
    _release();
    return switch (v) {
      null || Uint8List() => v,
      String() => JsText(v),
      // the JSON of an object, with no references in it
      Plain(:final Object? value) => JsJson(utf8.encode(encodeJson(value))),
      FieldsList() => _json(Ref(v)),
      _ => _json(v),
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
    _special = false;
    return JsJson(
      _encoder.convert(<String, Object?>{
        'message': message,
        't': ?thrown,
        if (known) 'v': _reference(e),
      }),
    );
  }

  /// The error of Dart that a script let through, else the one of the script with its file and line.
  Object _restore(JsException e) {
    final Object? info = e.value;
    if (info is! Map<String, Object?>) return e;
    final Object? value = _decode(info['v'], null);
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

  FutureOr<Object?> _invoke(int fn, bool handler, BaseApp? app, List<Object?> args) {
    if (_closed) throw const AppError('the script is not loaded any more');
    _release();
    final JsJson a = _json(<Object?>[fn, handler, app, ...args]);
    final FutureOr<Object?> r;
    try {
      r = engine.call('__invoke', a);
    } on JsException catch (e) {
      throw _restore(e);
    }
    if (r is! Future<Object?>) return _result(r);
    _running++;
    return r
        .then(_result, onError: (Object e, StackTrace st) {
          Error.throwWithStackTrace(e is JsException ? _restore(e) : e, st);
        })
        .whenComplete(() {
          _running--;
          if (_retired) _closeIfIdle();
        });
  }

  Object? _result(Object? r) {
    if (r is! String) return r;
    return r.startsWith('!') ? _decode(jsonDecode(r.substring(1)), null) : jsonDecode(r);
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

/// The text of an error for people: no `Exception: ` before it.
String errorMessage(Object e) {
  final String s = '$e';
  return s.startsWith('Exception: ') ? s.substring(11) : s;
}
