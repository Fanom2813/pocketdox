// Dart only: cron jobs that are added or removed while the server runs, for all isolates.
//
// Go has one list of jobs. Here every isolate has its own: the jobs that exist from the start are the same in
// all of them and the first isolate runs them. A job that a request handler adds later only exists in the
// isolate of that request. So the others get a placeholder that asks the owner to run it.
import 'dart:async';

import 'package:dox_core/dox_core.dart' show Dox, IsolateBus;

import '../tools/cron/cron.dart';
import 'base.dart';

const String _channel = 'pb:cron';

final Expando<CronShare> _shares = Expando<CronShare>();

class CronShare {
  CronShare._(this._cron);

  /// The shared jobs of [app].
  factory CronShare.of(App app) => _shares[app.cron()] ??= CronShare._(app.cron());

  final Cron _cron;
  final int _me = Dox().isolateId;
  StreamSubscription<Object?>? _bus;

  /// The jobs that this isolate has added, with their expression.
  final Map<String, String> _own = <String, String>{};

  /// The owner of each placeholder.
  final Map<String, int> _owners = <String, int>{};

  /// Joins the other isolates of the server, if there are any.
  void start() {
    if (_bus != null || Dox().isolateCount < 2) return;
    _bus = IsolateBus.instance.on(_channel).listen((Object? m) => _onMessage(m! as List<Object?>));
    _send(<Object?>['hello', _me]);
  }

  void stop() {
    unawaited(_bus?.cancel());
    _bus = null;
  }

  void _send(List<Object?> message) {
    if (_bus != null) IsolateBus.instance.publish(_channel, message);
  }

  /// Whether a job was added while the server runs.
  bool has(String id) => _own.containsKey(id) || _owners.containsKey(id);

  /// Adds a job, also for the other isolates. The first isolate starts it and this one runs it.
  void add(String id, String expression, FutureOr<void> Function() run) {
    _cron.add(id, expression, run);
    _owners.remove(id);
    _own[id] = expression;
    _send(<Object?>['add', _me, id, expression]);
  }

  /// Removes a job in all isolates.
  void remove(String id) {
    _cron.remove(id);
    _own.remove(id);
    _owners.remove(id);
    _send(<Object?>['remove', _me, id]);
  }

  /// Removes a job if this isolate is still the one that has added it.
  void drop(String id) {
    if (_own.remove(id) == null) return;
    _cron.remove(id);
    _send(<Object?>['drop', _me, id]);
  }

  void _onMessage(List<Object?> m) {
    final int from = m[1]! as int;
    final String id = m.length > 2 ? m[2]! as String : '';
    switch (m[0]) {
      case 'add':
        _own.remove(id);
        _owners[id] = from;
        _cron.add(id, m[3]! as String, () => _send(<Object?>['run', from, id]));
      case 'remove':
        _own.remove(id);
        _owners.remove(id);
        _cron.remove(id);
      case 'drop':
        if (_owners[id] == from) {
          _owners.remove(id);
          _cron.remove(id);
        }
      case 'run':
        // (here the number is the one of the owner)
        if (from == _me && _own.containsKey(id)) {
          final Job? job = _cron.jobs().where((Job j) => j.id() == id).firstOrNull;
          if (job != null) unawaited(runJob(job));
        }
      case 'hello':
        // an isolate that comes back after a crash has lost its jobs, and does not know the ones of the others
        for (final String lost in <String>[
          for (final MapEntry<String, int> e in _owners.entries)
            if (e.value == from) e.key,
        ]) {
          _owners.remove(lost);
          _cron.remove(lost);
        }
        _own.forEach((String id, String expression) => _send(<Object?>['add', _me, id, expression]));
    }
  }
}
