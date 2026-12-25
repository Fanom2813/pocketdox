// Ported from: tools/logger/batch_handler.go
// Ported from: tools/logger/log.go
//
// Also the part of Go's log/slog that PocketBase uses. The Logger of Dox only writes text to the terminal, with the
// names of levels. lib/app/services/logger.service.dart joins the two.
import 'dart:async';

import '../../core/errors.dart' show errorAs;
import '../validation/errors.dart' show ValidationErrors;

/// The levels of Go's `log/slog`.
const int levelDebug = -4;
const int levelInfo = 0;
const int levelWarn = 4;
const int levelError = 8;

/// One log entry, with its attributes as a JSON map.
class Log {
  const Log({required this.time, required this.level, required this.message, required this.data});

  final DateTime time;
  final int level;
  final String message;
  final Map<String, Object?> data;
}

/// Options for the [BatchHandler].
class BatchOptions {
  BatchOptions({required this.writeFunc, this.beforeAddFunc, this.flushFunc, this.level = levelInfo, int batchSize = 100})
    : batchSize = batchSize == 0 ? 100 : batchSize;

  /// Processes the batched logs.
  ///
  /// `block` is true when the caller of [BatchHandler.writeAll] has to wait
  /// until the writes are completed (Go passes it as `BlockKey` in the context).
  final FutureOr<void> Function(List<Log> logs, bool block) writeFunc;

  /// Optional function that is invoked every time before a new log is added to the batch queue.
  ///
  /// Return false to skip adding the log into the batch queue.
  final bool Function(Log log)? beforeAddFunc;

  /// Dart only: writes the logs that [beforeAddFunc] took and keeps itself, for [BatchHandler.writeAll].
  final FutureOr<void> Function(bool block)? flushFunc;

  /// The minimum level to log. Logs with lower levels are discarded.
  int level;

  /// How many logs to accumulate before calling [writeFunc].
  final int batchSize;
}

/// A log handler that writes the logs in batches.
class BatchHandler {
  BatchHandler(this.options) : parent = null, group = '', attrs = const <String, Object?>{};

  BatchHandler._(BatchHandler this.parent, {this.group = '', this.attrs = const <String, Object?>{}})
    : options = parent.options;

  final BatchHandler? parent;
  final BatchOptions options;
  final String group;
  final Map<String, Object?> attrs;

  /// The queued logs (only the top level handler has some).
  List<Log> logs = <Log>[];

  bool enabled(int level) => level >= options.level;

  /// Returns a new handler that puts all attributes under the specified group name.
  BatchHandler withGroup(String name) => name == '' ? this : BatchHandler._(this, group: name);

  /// Returns a new handler loaded with the specified attributes.
  BatchHandler withAttrs(Map<String, Object?> attrs) => attrs.isEmpty ? this : BatchHandler._(this, attrs: attrs);

  /// Adds the log, with the attributes and groups of this handler, to the batch queue.
  ///
  /// If the batch queue threshold has been reached, the write function is
  /// invoked with the accumulated logs, which in turn resets the queue.
  FutureOr<void> handle(Log log) {
    Map<String, Object?> data = log.data;
    BatchHandler root = this;
    for (BatchHandler? p = parent; p != null; root = p, p = p.parent) {
      if (root.group == '') {
        data = <String, Object?>{...data, ...root.attrs};
      } else if (data.isNotEmpty) {
        data = <String, Object?>{root.group: data};
      }
    }
    log = Log(time: log.time, level: log.level, message: log.message, data: _normalizeAttrs(data));

    if (options.beforeAddFunc?.call(log) == false) return null;

    root.logs.add(log);
    if (root.logs.length >= options.batchSize) return root.writeAll();
  }

  /// Updates the minimum level of this handler and all its relatives.
  void setLevel(int level) => options.level = level;

  /// Writes all accumulated log entries and resets the batch queue.
  FutureOr<void> writeAll({bool block = false}) {
    // the most top level handler is holding the logs queue
    if (parent case final BatchHandler p) return p.writeAll(block: block);
    final FutureOr<void> flushed = options.flushFunc?.call(block);
    if (logs.isEmpty) return flushed;
    final List<Log> batch = logs;
    logs = <Log>[];
    final FutureOr<void> written = options.writeFunc(batch, block);
    return flushed is Future<void> ? flushed.then((_) => written) : written;
  }
}

/// Most logs have only plain values, so [data] is copied only when one changes.
Map<String, Object?> _normalizeAttrs(Map<String, Object?> data) {
  Map<String, Object?>? out;
  data.forEach((String key, Object? value) {
    final Object? v = _normalize(value);
    if (!identical(v, value)) (out ??= <String, Object?>{...data})[key] = v;
  });
  return out ?? data;
}

// (always a copy, because the caller can change its map before the log is written)
Map<String, Object?> _normalizeMap(Map<String, Object?> data) => <String, Object?>{
  for (final MapEntry<String, Object?> e in data.entries) e.key: _normalize(e.value),
};

Object? _normalize(Object? value) => switch (value) {
  null || String() || num() || bool() => value,
  DateTime() => value.toUtc().toIso8601String(),
  Duration() => value.inMicroseconds * 1000, // Go has nanoseconds
  Map<String, Object?>() => _normalizeMap(value),
  // prioritize a json structured format
  ValidationErrors() => <String, Object?>{
    for (final MapEntry<String, Object> e in value.entries) e.key: _normalize(e.value),
  },
  Exception() || Error() => switch (errorAs<ValidationErrors>(value)) {
    null => _errorText(value),
    final ValidationErrors wrapped => <String, Object?>{'data': _normalize(wrapped), 'raw': _errorText(value)},
  },
  _ => value,
};

/// The text of an error without the class name that Dart adds.
String _errorText(Object error) {
  if (error is FormatException) return error.message;
  final String text = '$error';
  return text.startsWith('Exception: ') ? text.substring(11) : text;
}

/// Writes log entries with a message and key-value attributes:
///
/// ```dart
/// logger.warn('Failed to delete the file', <Object?>['error', e, 'key', key]);
/// ```
///
/// The handler decides about the level first, so a call below the level costs
/// only that check. A log call never throws and never waits for the write.
class Logger {
  const Logger(this.handler);

  final BatchHandler handler;

  bool enabled(int level) => handler.enabled(level);

  void debug(String message, [List<Object?> keyValues = const <Object?>[]]) => log(levelDebug, message, keyValues);

  void info(String message, [List<Object?> keyValues = const <Object?>[]]) => log(levelInfo, message, keyValues);

  void warn(String message, [List<Object?> keyValues = const <Object?>[]]) => log(levelWarn, message, keyValues);

  void error(String message, [List<Object?> keyValues = const <Object?>[]]) => log(levelError, message, keyValues);

  void log(int level, String message, [List<Object?> keyValues = const <Object?>[]]) {
    if (!enabled(level)) return;
    try {
      final FutureOr<void> result = handler.handle(
        Log(time: DateTime.now(), level: level, message: message, data: _attrs(keyValues)),
      );
      if (result is Future<void>) result.ignore();
    } catch (_) {
      // slog ignores the errors of a handler too
    }
  }

  /// A logger that adds these attributes to each entry.
  Logger withAttrs(List<Object?> keyValues) => Logger(handler.withAttrs(_attrs(keyValues)));

  /// A logger that puts the attributes of each entry in a group.
  Logger withGroup(String name) => Logger(handler.withGroup(name));
}

/// Reads `key, value, key, value` pairs like slog does. A value without a key gets the key `!BADKEY`.
Map<String, Object?> _attrs(List<Object?> args) {
  final Map<String, Object?> out = <String, Object?>{};
  for (int i = 0; i < args.length; i++) {
    final Object? a = args[i];
    if (a is! String || i + 1 == args.length) {
      out['!BADKEY'] = a;
    } else if (args[++i] case final Object? value when a != '' || value != null) {
      out[a] = value;
    }
  }
  return out;
}
