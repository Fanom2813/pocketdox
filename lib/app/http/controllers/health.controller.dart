// Ported from: apis/health.go
import 'package:pocketdox/src/core/backup.dart';
import 'package:pocketdox/src/core/event_request.dart';

/// GET /api/health
abstract final class HealthController {
  /// Returns a 200 OK response if the server is healthy.
  static void index(RequestEvent e) {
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
}
