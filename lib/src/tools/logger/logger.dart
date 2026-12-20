// No upstream file: the part of Go's log/slog `Logger` that PocketBase uses.
import 'dart:async';

import 'batch_handler.dart';
import 'log.dart';

export 'batch_handler.dart';
export 'log.dart';

/// Where a [Logger] sends its records (Go's `slog.Handler`).
abstract interface class LogHandler {
  /// Whether records with this level are handled.
  bool enabled(int level);

  FutureOr<void> handle(LogRecord record);

  LogHandler withAttrs(List<Attr> attrs);

  LogHandler withGroup(String name);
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
  Logger(this.handler);

  /// See [BatchHandler].
  final LogHandler handler;

  bool enabled(int level) => handler.enabled(level);

  void debug(String message, [List<Object?> keyValues = const <Object?>[]]) =>
      log(levelDebug, message, keyValues);

  void info(String message, [List<Object?> keyValues = const <Object?>[]]) =>
      log(levelInfo, message, keyValues);

  void warn(String message, [List<Object?> keyValues = const <Object?>[]]) =>
      log(levelWarn, message, keyValues);

  void error(String message, [List<Object?> keyValues = const <Object?>[]]) =>
      log(levelError, message, keyValues);

  void log(
    int level,
    String message, [
    List<Object?> keyValues = const <Object?>[],
  ]) {
    if (!handler.enabled(level)) return;
    try {
      final FutureOr<void> result = handler.handle(
        LogRecord(DateTime.now(), level, message, Attr.list(keyValues)),
      );
      if (result is Future<void>) result.ignore();
    } catch (_) {
      // slog ignores the errors of a handler too
    }
  }

  /// A logger that adds these attributes to each entry.
  Logger withAttrs(List<Object?> keyValues) => keyValues.isEmpty
      ? this
      : Logger(handler.withAttrs(Attr.list(keyValues)));

  /// A logger that puts the attributes of each entry in a group.
  Logger withGroup(String name) =>
      name == '' ? this : Logger(handler.withGroup(name));
}
