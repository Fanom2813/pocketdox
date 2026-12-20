// Dart only: joins the logger of PocketBase with the one of Dox, see docs/logging.md.
import 'package:dox_core/dox_core.dart' as dox;

import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/base_logger.dart' show forwardLog;
import 'package:pocketdox/src/tools/logger/logger.dart';

const String _tag = 'pocketbase';

dox.LogListener? _listener;

/// Whether the log that is added now is a line of Dox, which must not go back.
bool _isFromDox = false;

/// From now on the logs of PocketDox also go to the Logger of Dox (the terminal, its listeners), and the lines of Dox
/// into the logs of [app], which the Dashboard shows.
void joinLoggers(BaseApp app) {
  splitLoggers();
  forwardLog = _toDox;
  dox.Logger.listen(_listener = (dox.LogEvent e) => _fromDox(app, e));
}

void splitLoggers() {
  forwardLog = null;
  if (_listener case final dox.LogListener l) dox.Logger.removeListener(l);
  _listener = null;
}

// (the data is in one field, because Dox drops the keys that it has itself, eg. the status of a request)
void _toDox(Log l) {
  if (_isFromDox) return;
  final String level = switch (l.level) {
    < levelInfo => 'debug',
    < levelWarn => 'info',
    < levelError => 'warn',
    _ => 'error',
  };
  dox.Logger.log(level, l.message, l.data.isEmpty ? null : <String, Object?>{'data': l.data}, _tag);
}

void _fromDox(BaseApp app, dox.LogEvent e) {
  if (e.tag == _tag) return;
  final int level = switch (e.level) {
    'debug' => levelDebug,
    'info' || 'success' => levelInfo,
    'warn' || 'warning' => levelWarn,
    _ => levelError,
  };
  if (e.tag == 'server' && level <= levelInfo) return; // (the start and the stop, PocketBase does not log them)
  final Object? data = e.data;
  _isFromDox = true;
  app.logger().log(level, '${e.message}', <Object?>[
    'source', e.tag, //
    if (data is Map)
      for (final MapEntry<Object?, Object?> a in data.entries) ...<Object?>['${a.key}', a.value]
    else if (data != null) ...<Object?>['data', data],
  ]);
  _isFromDox = false; // (a log never throws)
}
