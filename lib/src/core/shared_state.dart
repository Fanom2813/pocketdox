// Dart only: what the isolates of the server must know about each other. In Go everything is in one
// memory; here each isolate has its own collections cache and settings, and reloads them when another
// isolate changed them. The check is one memory load per request.
import 'dart:convert';

import '../native/shared.dart';
import '../tools/security/security.dart';

/// A number that goes up with every change of something that the isolates cache.
class SharedVersion {
  SharedVersion(int slot) : this._(SharedCounter(slot));

  // The value is read now and not with the first use: a change between the start of this isolate and its first
  // request must count as new.
  SharedVersion._(this._counter) : _seen = _counter.value;

  final SharedCounter _counter;

  /// The last change that this isolate has.
  int _seen;

  /// The last change that this isolate knows.
  int get current => _seen;

  /// Tells the other isolates about a change that this one already has.
  void bump() {
    final int now = _counter.add();
    // with a change of another isolate in between, this one must reload too
    if (_seen == now - 1) _seen = now;
  }

  /// Since the last reload that has failed.
  Stopwatch? _failed;
  Duration _retryAfter = _firstRetry;
  static const Duration _firstRetry = Duration(seconds: 1);

  /// The reload after [takeChange] has failed: it gives true again after a moment, each time a longer one.
  void failed() {
    if (_failed != null) return;
    _failed = Stopwatch()..start();
  }

  bool _takeRetry() {
    if (_failed!.elapsed < _retryAfter) return false;
    _failed = null;
    if (_retryAfter < const Duration(minutes: 1)) _retryAfter *= 2;
    return true;
  }

  /// Makes every isolate reload, this one included.
  void bumpAll() => _counter.add();

  /// True once for every change that this isolate does not have yet, and to try a [failed] one again.
  bool takeChange() {
    final int now = _counter.value;
    if (now == _seen) return _failed != null && _takeRetry();
    _seen = now;
    _failed = null;
    _retryAfter = _firstRetry;
    return true;
  }
}

/// The slots of the shared counters of the app with the data in [dataDir]. Each app has its own, so two apps
/// in one program do not reload for each other.
class SharedSlots {
  factory SharedSlots(String dataDir) {
    final SharedStore s = SharedStore('@pocketdox:');
    final String key = 'slots:$dataDir';
    if (s.getRaw(key) == null) s.addRaw(key, '${SharedCounter(0).add()}'); // (the first isolate wins)
    return SharedSlots._((int.parse(s.getRaw(key)!) - 1) % 511 * 2 + 1);
  }

  const SharedSlots._(this._first);

  final int _first;

  int get collections => _first;
  int get settings => _first + 1;
}

/// The id of this process, the same one in all its isolates.
final String processId = () {
  final SharedStore s = SharedStore('@pocketdox:')..addRaw('processId', pseudorandomString(10));
  return s.getRaw('processId')!;
}();

/// The arguments that a restarted process gets. The CLI sets it, with the script first when
/// `dart` itself runs the app. Shared, because any isolate can restart the process.
List<String> get processArguments =>
    (jsonDecode(SharedStore('@pocketdox:').getRaw('processArguments') ?? '[]') as List<Object?>).cast<String>();
set processArguments(List<String> args) => SharedStore('@pocketdox:').setRaw('processArguments', jsonEncode(args));
