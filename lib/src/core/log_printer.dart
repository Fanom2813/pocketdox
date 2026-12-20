// Ported from: core/log_printer.go
import 'dart:io';

import '../tools/cast.dart';
import '../tools/logger/logger.dart';
import '../tools/types/types.dart';

const String _reset = '\x1b[0m';

/// printLog prints the provided log to the stdout.
///
/// (note: defined as variable to overwriting in the tests)
void Function(Log log) printLog = (Log log) => stdout.write(formatLog(log));

String formatLog(Log log) {
  final (String label, String labelColor, String color) = switch (log.level) {
    levelDebug => ('DEBUG ', '\x1b[1;90m', '\x1b[37m'),
    levelInfo => ('INFO ', '\x1b[1;37m', '\x1b[37m'),
    levelWarn => ('WARN ', '\x1b[1;33m', '\x1b[33m'),
    levelError => ('ERROR ', '\x1b[1;31m', '\x1b[31m'),
    _ => ('[${log.level}] ', '\x1b[1;36m', '\x1b[36m'),
  };
  final StringBuffer str = StringBuffer('$labelColor$label$_reset$color${log.message}$_reset\n');

  if (toStringValue(log.data['type']) == 'request') {
    int padding = 0;
    for (final String k in const <String>['error', 'details']) {
      final Object? v = log.data[k];
      if (v != null) {
        str.write('\x1b[91m${' ' * padding}└─ $v$_reset\n');
        padding += 3;
      }
    }
  } else if (log.data.isNotEmpty) {
    str.write('\x1b[90m└─ ${encodeJson(log.data)}$_reset\n');
  }
  return str.toString();
}
