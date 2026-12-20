// Ported from: apis/extensions.go
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:pocketdox/app/http/middleware/default.middleware.dart';
import 'package:pocketdox/app/http/middleware/gzip.middleware.dart';
import 'package:pocketdox/app/services/static_files.service.dart';
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/event_request.dart';
import 'package:pocketdox/src/core/serve_event.dart';
import 'package:pocketdox/src/tools/router/response.dart';
import 'package:pocketdox/src/tools/router/router.dart';
import 'package:pocketdox/src/ui/ui.dart';

const String defaultCSP =
    "default-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' http://127.0.0.1:* https://tile.openstreetmap.org data: blob:; connect-src 'self' http://127.0.0.1:* https://nominatim.openstreetmap.org; script-src 'self' http://127.0.0.1:*; frame-ancestors 'none'";

/// Sets the caching and the CSP of the Dashboard files.
void setUIHeaders(RequestEvent e, {bool cache = true}) {
  final ResponseHeader header = e.response.header();
  if (cache && !e.app.isDev()) header.setIfEmpty('Cache-Control', 'max-age=1209600, stale-while-revalidate=86400');
  header.setIfEmpty('Content-Security-Policy', defaultCSP);
}

/// bindUIExtensions binds the superuser UI extensions routes to the ServeEvent.router.
///
/// This method does nothing if the superuser UI is not bundled.
void bindUIExtensions(App app) {
  if (dashboard == null) return;

  app.onServe().bind(
    Handler<ServeEvent>(
      id: '__pbUIExtensions__',
      priority: 9999, // execute as latest as possible
      func: (ServeEvent se) {
        final RouterGroup<RequestEvent> uiGroup = se.router.group('/_')
          ..bindFunc((RequestEvent e) {
            setUIHeaders(e);
            return e.next();
          })
          ..bind(<Handler<RequestEvent>>[gzip()]);

        // register static extension routes
        for (final UIExtension ext in se.uiExtensions) {
          if (ext.name == '' || ext.dir == '') {
            se.app.logger().debug('Invalid UI extension configuration', <Object?>['extension', ext.name]);
            continue;
          }
          uiGroup.get('/extensions/${ext.name}/{path...}', static(ext.dir, indexFallback: false));
        }

        // combine all extensions main.js in one file
        //
        // note: don't cache in memory to allow previewing changes without restart
        uiGroup
            .get('/extensions.js', (RequestEvent re) async {
              final StringBuffer buf = StringBuffer();
              for (final UIExtension ext in se.uiExtensions) {
                final File f = File(p.join(ext.dir, 'main.js'));
                try {
                  if (!await f.exists()) continue; // nothing to copy
                  // wrap in a self-executing function to avoid scope and concatenation issues
                  // (the await/async is for top-level await)
                  buf
                    ..write('await (async function(){')
                    ..write(await f.readAsString())
                    ..write('})();');
                } on IOException catch (err) {
                  throw re.internalServerError('An error occurred while generating the main.js extension file', err);
                }
              }
              re.response.header().set('Content-Type', 'text/javascript');
              re.response.send(200, buf.toString());
            })
            .bind(<Handler<RequestEvent>>[skipSuccessActivityLog()]);

        return se.next();
      },
    ),
  );
}
