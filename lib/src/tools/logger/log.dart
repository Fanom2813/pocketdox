// Ported from: tools/logger/log.go

/// The levels of Go's `log/slog`.
const int levelDebug = -4;
const int levelInfo = 0;
const int levelWarn = 4;
const int levelError = 8;

/// One log entry, with its attributes as a JSON map.
class Log {
  Log({
    required this.time,
    required this.level,
    required this.message,
    required this.data,
  });

  DateTime time;
  int level;
  String message;
  Map<String, dynamic> data;
}

/// A named value of a log entry (Go's `slog.Attr`).
/// A `List<Attr>` value is a group.
class Attr {
  const Attr(this.key, this.value);

  final String key;
  final Object? value;

  /// Reads `key, value, key, value` pairs like slog does. A value without a key
  /// gets the key `!BADKEY`.
  static List<Attr> list(List<Object?> args) {
    if (args.isEmpty) return const <Attr>[];
    final List<Attr> out = <Attr>[];
    for (int i = 0; i < args.length; i++) {
      final Object? a = args[i];
      if (a is Attr) {
        out.add(a);
      } else if (a is String && i + 1 < args.length) {
        out.add(Attr(a, args[++i]));
      } else {
        out.add(Attr('!BADKEY', a));
      }
    }
    return out;
  }
}

/// A log entry on its way to a handler (Go's `slog.Record`).
class LogRecord {
  LogRecord(this.time, this.level, this.message, [this.attrs = const <Attr>[]]);

  final DateTime time;
  final int level;
  final String message;
  final List<Attr> attrs;
}
