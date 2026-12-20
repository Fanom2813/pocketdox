// Ported from: apis/serve.go (the Dashboard route)
import 'package:pocketdox/app/http/middleware/gzip.middleware.dart';
import 'package:pocketdox/app/services/static_files.dart';
import 'package:pocketdox/app/services/ui_extensions.dart';
import 'package:pocketdox/src/core/event_request.dart';
import 'package:pocketdox/src/tools/hook/hook.dart';
import 'package:pocketdox/src/tools/router/router.dart';
import 'package:pocketdox/src/ui/ui.dart';

/// The Dashboard, under /_/. (Its extensions are in lib/app/services/ui_extensions.dart.)
void webRoutes(Router<RequestEvent> router) {
  final StaticFiles? ui = dashboard;
  if (ui == null) return;
  router.get('/_/{path...}', staticFiles(ui))
    ..bindFunc((RequestEvent e) {
      // exclude root path
      setUIHeaders(e, cache: e.pathValue(staticWildcardParam) != '');
      return e.next();
    })
    ..bind(<Handler<RequestEvent>>[gzip()]);
}
