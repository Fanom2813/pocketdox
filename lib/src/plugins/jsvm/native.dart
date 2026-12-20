// Dart only: compiled Dart functions for scripts, as `$native.name(...)`.
import 'dart:async';

import '../../core/base.dart';

typedef NativeFunction = FutureOr<Object?> Function(List<Object?> args);

final Expando<Map<String, NativeFunction>> _functions = Expando<Map<String, NativeFunction>>();

Map<String, NativeFunction> nativeFunctions(BaseApp app) =>
    _functions[app.subscriptionsBroker()] ??= <String, NativeFunction>{};

extension NativeApp on BaseApp {
  /// Adds a function for the hooks, for the work that has to be fast. Scripts call it like any other function:
  ///
  /// ```dart
  /// app.native('score', (args) => score(args[0] as String));
  /// ```
  /// ```js
  /// onRecordCreate((e) => { e.record.set("score", $native.score(e.record.get("text"))); e.next() }, "posts")
  /// ```
  ///
  /// The arguments and the result are values like in JSON, bytes, or objects of the app (eg. a record). A function
  /// that gives a Future only makes its own script wait. Work that takes longer than a few milliseconds belongs
  /// into `Isolate.run()`, because the other requests of the isolate wait for it.
  void native(String name, NativeFunction function) => nativeFunctions(this)[name] = function;
}
