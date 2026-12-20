// Ported from: apis/logs.go
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/event_request.dart';
import 'package:pocketdox/src/core/log_model.dart';
import 'package:pocketdox/src/core/log_query.dart';
import 'package:pocketdox/src/tools/dbx/dbx.dart';
import 'package:pocketdox/src/tools/search/search.dart' as search;

/// /api/logs
abstract final class LogController {
  static void index(RequestEvent e) {
    final search.Result result;
    try {
      result = search.Provider(_logFields)
          .query(e.app.logQuery())
          .parseAndExec(
            e.uri.query,
            (QueryRows rows) => <Log>[for (int i = 0; i < rows.length; i++) Log.fromRow(rows[i])],
          );
    } on Exception catch (err) {
      throw e.badRequestError('', err);
    }
    e.json(200, result);
  }

  static void stats(RequestEvent e) {
    final String filter = e.uri.queryParameters[search.filterQueryParam] ?? '';
    Expression? expr;
    if (filter != '') {
      try {
        expr = search.FilterData(filter).buildExpr(_logFields);
      } on Exception catch (err) {
        throw e.badRequestError('Invalid filter format.', err);
      }
    }

    final List<LogsStatsItem> stats;
    try {
      stats = e.app.logsStats(expr);
    } on Exception catch (err) {
      throw e.badRequestError('Failed to generate logs stats.', err);
    }
    e.json(200, stats);
  }

  static void show(RequestEvent e) {
    final String id = e.pathValue('id');
    if (id == '') throw e.notFoundError();
    final Log log;
    try {
      log = e.app.findLogById(id);
    } on Exception catch (err) {
      throw e.notFoundError('', err);
    }
    e.json(200, log);
  }

  static Future<void> truncate(RequestEvent e) async {
    // delete all rows directly (aka. no model hooks will be fired)
    try {
      await e.app.auxNonconcurrentDB().delete(Log().tableName()).execute();
    } on Exception catch (err) {
      throw e.internalServerError('Failed to truncate all logs.', err);
    }

    // try to free the unused disk space
    try {
      await e.app.auxVacuum();
    } on Exception catch (err) {
      e.app.logger().warn('Failed to VACUUM aux database', <Object?>['error', err]);
    }
    e.noContent(204);
  }
}

final search.SimpleFieldResolver _logFields = search.SimpleFieldResolver(<String>[
  'id',
  'created',
  'level',
  'message',
  'data',
  r'^data\.[\w\.\:]*\w+$',
]);
