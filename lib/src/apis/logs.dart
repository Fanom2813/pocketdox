// Ported from: apis/logs.go
import '../core/base.dart';
import '../core/event_request.dart';
import '../core/log_model.dart';
import '../core/log_query.dart';
import '../tools/dbx/dbx.dart';
import '../tools/router/router.dart';
import '../tools/search/search.dart' as search;
import 'middlewares.dart';

/// bindLogsApi registers the request logs api endpoints.
void bindLogsApi(App app, RouterGroup<RequestEvent> rg) {
  rg.group('/logs').bind(<Handler<RequestEvent>>[requireSuperuserAuth(), skipSuccessActivityLog()])
    ..get('', logsList)
    ..delete('', logsTruncate)
    ..get('/stats', logsStats)
    ..get('/{id}', logsView);
}

final search.SimpleFieldResolver _logFields = search.SimpleFieldResolver(<String>[
  'id',
  'created',
  'level',
  'message',
  'data',
  r'^data\.[\w\.\:]*\w+$',
]);

void logsList(RequestEvent e) {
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

void logsStats(RequestEvent e) {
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

void logsView(RequestEvent e) {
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

Future<void> logsTruncate(RequestEvent e) async {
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
