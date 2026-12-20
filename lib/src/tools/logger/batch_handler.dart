// Ported from: tools/logger/batch_handler.go
import 'dart:async';

import '../../core/errors.dart' show errorAs;
import '../validation/errors.dart' show ValidationErrors;
import 'logger.dart';

/// Options for the [BatchHandler].
class BatchOptions {
  BatchOptions({
    required this.writeFunc,
    this.beforeAddFunc,
    this.level = levelInfo,
    int batchSize = 100,
  }) : batchSize = batchSize == 0 ? 100 : batchSize;

  /// Processes the batched logs.
  ///
  /// `block` is true when the caller of [BatchHandler.writeAll] has to wait
  /// until the writes are completed (Go passes it as `BlockKey` in the context).
  FutureOr<void> Function(List<Log> logs, bool block) writeFunc;

  /// Optional function that is invoked every time before a new log is added to
  /// the batch queue.
  ///
  /// Return false to skip adding the log into the batch queue.
  bool Function(Log log)? beforeAddFunc;

  /// The minimum level to log. Logs with lower levels are discarded.
  int level;

  /// How many logs to accumulate before calling [writeFunc].
  int batchSize;
}

/// A log handler that writes records on batches.
///
/// The log records attributes are formatted as a JSON map.
class BatchHandler implements LogHandler {
  BatchHandler(this.options) : parent = null, group = '', attrs = const <Attr>[];

  BatchHandler._(
    BatchHandler this.parent, {
    this.group = '',
    this.attrs = const <Attr>[],
  }) : options = parent.options;

  final BatchHandler? parent;
  final BatchOptions options;
  final String group;
  final List<Attr> attrs;

  /// The queued logs (only the top level handler has some).
  List<Log> logs = <Log>[];

  @override
  bool enabled(int level) => level >= options.level;

  /// Returns a new handler that starts a group.
  ///
  /// All logger attributes will be resolved under the specified group name.
  @override
  BatchHandler withGroup(String name) =>
      name == '' ? this : BatchHandler._(this, group: name);

  /// Returns a new handler loaded with the specified attributes.
  @override
  BatchHandler withAttrs(List<Attr> attrs) =>
      attrs.isEmpty ? this : BatchHandler._(this, attrs: attrs);

  /// Formats the record as a JSON map and adds it to the batch queue.
  ///
  /// If the batch queue threshold has been reached, the write function is
  /// invoked with the accumulated logs, which in turn resets the queue.
  @override
  FutureOr<void> handle(LogRecord record) {
    List<Attr> all = record.attrs;
    BatchHandler root = this;
    while (true) {
      if (root.group != '') {
        all = <Attr>[Attr(root.group, all)];
      } else if (root.attrs.isNotEmpty) {
        all = <Attr>[...all, ...root.attrs];
      }
      final BatchHandler? p = root.parent;
      if (p == null) break;
      root = p;
    }

    final Log log = Log(
      time: record.time,
      level: record.level,
      message: record.message,
      data: _resolveAttrs(all),
    );

    final bool Function(Log log)? before = options.beforeAddFunc;
    if (before != null && !before(log)) return null;

    root.logs.add(log);
    if (root.logs.length >= options.batchSize) return root.writeAll();
  }

  /// Updates the minimum level of this handler and all its relatives.
  void setLevel(int level) => options.level = level;

  /// Writes all accumulated log entries and resets the batch queue.
  FutureOr<void> writeAll({bool block = false}) {
    final BatchHandler? p = parent;
    // the most top level handler is holding the logs queue
    if (p != null) return p.writeAll(block: block);
    if (logs.isEmpty) return null;
    final List<Log> batch = logs;
    logs = <Log>[];
    return options.writeFunc(batch, block);
  }
}

Map<String, dynamic> _resolveAttrs(List<Attr> attrs) {
  final Map<String, dynamic> data = <String, dynamic>{};
  for (final Attr a in attrs) {
    final Object? value = a.value;
    if (value is List<Attr>) {
      final Map<String, dynamic> sub = _resolveAttrs(value);
      if (sub.isNotEmpty) data[a.key] = sub; // empty groups are ignored
    } else if (a.key != '' || value != null) {
      data[a.key] = _normalizeLogAttrValue(value);
    }
  }
  return data;
}

Object? _normalizeLogAttrValue(Object? value) {
  switch (value) {
    case null || String() || num() || bool():
      return value;
    case DateTime():
      return value.toUtc().toIso8601String();
    case Duration():
      return value.inMicroseconds * 1000; // Go has nanoseconds
    case Map<String, Object?>():
      return <String, dynamic>{
        for (final MapEntry<String, Object?> e in value.entries)
          e.key: _normalizeLogAttrValue(e.value),
      };
    case Exception() || Error():
      return _serializeLogError(value);
    default:
      return value;
  }
}

Object? _serializeLogError(Object error) {
  // prioritize a json structured format
  if (error is ValidationErrors) return _validationData(error);
  // check for wrapped validation errors
  final ValidationErrors? wrapped = errorAs<ValidationErrors>(error);
  return wrapped == null
      ? errorText(error)
      : <String, dynamic>{
          'data': _validationData(wrapped),
          'raw': errorText(error),
        };
}

Map<String, dynamic> _validationData(ValidationErrors errors) =>
    <String, dynamic>{
      for (final MapEntry<String, Object> e in errors.entries)
        e.key: _serializeLogError(e.value),
    };

/// The text of an error without the class name that Dart adds.
String errorText(Object error) {
  if (error is FormatException) return error.message;
  final String text = error.toString();
  return text.startsWith('Exception: ') ? text.substring(11) : text;
}
