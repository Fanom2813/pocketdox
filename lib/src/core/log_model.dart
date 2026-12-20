// Ported from: core/log_model.go
import 'dart:convert';

import '../tools/cast.dart';
import '../tools/types/types.dart';
import 'base.dart';
import 'db.dart';
import 'db_model.dart';

const String logsTableName = '_logs';

const int defaultMaxLogDataSize = 16 << 10; // ~16kb

/// for now it is not configurable as the log messages are usually short
const int defaultMaxLogMessageSize = 8000;

class Log extends BaseModel implements DBExporter {
  DateTimeValue created = DateTimeValue.zero;
  Map<String, Object?> data = <String, Object?>{};
  String message = '';
  int level = 0;

  @override
  String tableName() => logsTableName;

  static Log fromRow(Map<String, Object?> row) {
    final Object? data = jsonDecode(row['data'] as String? ?? '{}');
    return Log()
      ..id = toStringValue(row['id'])
      ..created = DateTimeValue.parse(row['created'])
      ..message = toStringValue(row['message'])
      ..level = toInt(row['level'])
      ..data = data is Map<String, Object?> ? data : <String, Object?>{}
      ..postScan();
  }

  @override
  Map<String, Object?> dbExport(App app) {
    final String text = cutBytes(message, defaultMaxLogMessageSize);
    String raw = encodeJson(data);
    final int limit = app.settings().logs.maxDataSize;
    final int max = limit == 0 ? defaultMaxLogDataSize : limit;
    if (raw.length * 3 > max && byteLength(raw) > max) {
      final Object? cut = jsonDecode(completeJson(cutBytes(raw, max)));
      raw = encodeJson(<String, Object?>{if (cut is Map<String, Object?>) ...cut, '__pb_truncated__': true});
    }
    return <String, Object?>{'id': id, 'created': created, 'level': level, 'message': text, 'data': raw};
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'created': created,
    'data': data,
    'level': level,
    'message': message,
  };
}
