// Ported from: apis/health.go
import '../core/backup.dart';
import '../core/base.dart';
import '../core/event_request.dart';
import '../tools/router/router.dart';

/// bindHealthApi registers the health api endpoint.
void bindHealthApi(App app, RouterGroup<RequestEvent> rg) {
  rg.group('/health').get('', healthCheck);
}

/// healthCheck returns a 200 OK response if the server is healthy.
void healthCheck(RequestEvent e) {
  final Map<String, Object?> data = <String, Object?>{};

  // @todo evaluate whether it is worth removing the extra info from the health endpoint
  if (e.hasSuperuserAuth()) {
    data['canBackup'] = !hasActiveBackup(e.app);
    data['realIP'] = e.realIP();

    // loosely check if behind a reverse proxy
    // (usually used in the dashboard to remind superusers in case deployed behind reverse-proxy)
    data['possibleProxyHeader'] = <String>[
      ...e.app.settings().trustedProxy.headers,
      // common proxy headers
      'CF-Connecting-IP', 'Fly-Client-IP', 'X-Forwarded-For',
    ].firstWhere((String h) => e.requestHeader(h) != '', orElse: () => '');
  }

  e.json(200, <String, Object?>{'message': 'API is healthy.', 'code': 200, 'data': data});
}
