// Ported from: core/log_query.go
import '../tools/cast.dart';
import '../tools/dbx/dbx.dart';
import '../tools/types/types.dart';
import 'base.dart';
import 'db.dart';
import 'log_model.dart';

/// LogsStatsItem defines the total number of logs for a specific time period.
class LogsStatsItem {
  LogsStatsItem(this.date, this.total);

  final DateTimeValue date;
  final int total;

  Map<String, Object?> toJson() => <String, Object?>{'date': date, 'total': total};
}

extension AppLogs on BaseApp {
  /// LogQuery returns a new Log select query.
  SelectQuery logQuery() => auxModelQuery(Log());

  /// FindLogById finds a single Log entry by its id.
  Log findLogById(String id) =>
      Log.fromRow(logQuery().andWhere(hashExp(<String, Object?>{'id': id})).limit(1).one());

  /// CountLogs returns the total number of logs.
  int countLogs([List<Expression?> exprs = const <Expression?>[]]) {
    final SelectQuery q = logQuery().select(<String>['count(*)']);
    for (final Expression? e in exprs) {
      if (e != null) q.andWhere(e);
    }
    return toInt(q.rows().rows.first.first);
  }

  /// LogsStats returns hourly grouped logs statistics.
  List<LogsStatsItem> logsStats([Expression? expr]) {
    final SelectQuery q = logQuery()
        .select(<String>['count(id) as total', "strftime('%Y-%m-%d %H:00:00', created) as date"])
        .groupBy(<String>['date']);
    if (expr != null) q.andWhere(expr);
    return <LogsStatsItem>[
      for (final List<Object?> r in q.rows().rows) LogsStatsItem(DateTimeValue.parse(r[1]), toInt(r[0])),
    ];
  }

  /// DeleteOldLogs delete all logs that are created before [createdBefore].
  Future<void> deleteOldLogs(DateTime createdBefore) async {
    await auxNonconcurrentDB()
        .delete(
          logsTableName,
          newExp('[[created]] <= {:date}', <String, Object?>{'date': DateTimeValue(createdBefore).toString()}),
        )
        .execute();
  }
}
