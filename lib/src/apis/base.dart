// Ported from: apis/base.go
//
// Static is in static.dart. WrapStdHandler, WrapStdMiddleware and MustSubFS are for Go types.
import '../core/base.dart';
import '../core/event_request.dart';
import '../tools/router/router.dart';
import 'backup.dart';
import 'batch.dart';
import 'collection.dart';
import 'cron.dart';
import 'extensions.dart';
import 'file.dart';
import 'health.dart';
import 'logs.dart';
import 'middlewares.dart';
import 'middlewares_body_limit.dart';
import 'middlewares_rate_limit.dart';
import 'realtime.dart';
import 'record_auth.dart';
import 'record_crud.dart';
import 'settings.dart';
import 'sql.dart';

/// NewRouter returns a new router instance loaded with the default app middlewares and routes.
Router<RequestEvent> newRouter(App app) {
  // register default middlewares
  final Router<RequestEvent> pbRouter = Router<RequestEvent>()
    ..bind(<Handler<RequestEvent>>[
      activityLogger(),
      panicRecover(),
      rateLimit(),
      loadAuthToken(),
      rejectUnknownToken(),
      superuserIPsWhitelist(),
      securityHeaders(),
      bodyLimit(defaultMaxBodySize),
    ]);

  final RouterGroup<RequestEvent> apiGroup = pbRouter.group('/api');
  bindSettingsApi(app, apiGroup);
  bindCollectionApi(app, apiGroup);
  bindRecordCrudApi(app, apiGroup);
  bindRecordAuthApi(app, apiGroup);
  bindLogsApi(app, apiGroup);
  bindBackupApi(app, apiGroup);
  bindCronApi(app, apiGroup);
  bindFileApi(app, apiGroup);
  bindBatchApi(app, apiGroup);
  bindRealtimeApi(app, apiGroup);
  bindHealthApi(app, apiGroup);
  bindSQLApi(app, apiGroup);

  bindUIExtensions(app);
  bindRateLimitersCleanup(app);

  return pbRouter;
}
