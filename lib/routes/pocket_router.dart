// Ported from: apis/base.go
//
// The routes are in api.dart and web.dart. They go through the router of PocketBase, because hooks can add routes and
// add or remove the middlewares of each one, and from there into the route table of Dox.
//
// Static is in lib/app/services/static_files.service.dart. WrapStdHandler, WrapStdMiddleware and MustSubFS are for Go types.
import 'package:dox_core/dox_core.dart' as dox;

import 'package:pocketdox/app/http/middleware/body_limit.middleware.dart';
import 'package:pocketdox/app/http/middleware/cors.middleware.dart';
import 'package:pocketdox/app/http/middleware/auth.middleware.dart';
import 'package:pocketdox/app/http/middleware/default.middleware.dart';
import 'package:pocketdox/app/http/middleware/rate_limit.middleware.dart';
import 'package:pocketdox/app/services/realtime_events.service.dart';
import 'package:pocketdox/app/services/ui_extensions.service.dart';
import 'package:pocketdox/config/serve.dart';
import 'package:pocketdox/routes/api.dart';
import 'package:pocketdox/routes/web.dart';
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/event_request.dart';
import 'package:pocketdox/src/http/dox_routes.dart';
import 'package:pocketdox/src/tools/router/router.dart';

/// The router of a Dox app for everything of PocketDox. It needs the PocketProvider.
class PocketRouter extends dox.Router {
  /// The routes of this isolate, from the provider.
  static DoxRoutes? routes;

  @override
  void register() => routes?.register();
}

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

  apiRoutes(pbRouter.group('/api'));

  app.bindSystemModelHooks(() => bindRealtimeEvents(app));
  bindUIExtensions(app);
  bindRateLimitersCleanup(app);

  return pbRouter..markBuiltIn();
}

/// The default router with everything that only a real server has: CORS and the Dashboard.
Router<RequestEvent> newServeRouter(App app, ServeConfig config) {
  final Router<RequestEvent> pbRouter = newRouter(app)
    ..bind(<Handler<RequestEvent>>[
      cors(
        CORSConfig(
          allowOrigins: config.allowedOrigins.isEmpty ? const <String>['*'] : config.allowedOrigins,
          allowMethods: const <String>['GET', 'HEAD', 'PUT', 'PATCH', 'POST', 'DELETE'],
        ),
      ),
    ]);

  webRoutes(pbRouter);

  // implicit www->non-www redirect(s)
  final List<String> wwwRedirects = config.wwwNames;
  if (wwwRedirects.isNotEmpty) pbRouter.bind(<Handler<RequestEvent>>[wwwRedirect(wwwRedirects)]);

  return pbRouter..markBuiltIn();
}
