// Ported from: apis/middlewares.go (the auth middlewares are in auth.middleware.dart)

import 'package:pocketdox/app/http/middleware/auth.middleware.dart';
import 'package:pocketdox/app/http/middleware/rate_limit.middleware.dart';
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/errors.dart';
import 'package:pocketdox/src/core/event_request.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/core/settings_model.dart';
import 'package:pocketdox/src/tools/router/router.dart';

// Common request event store keys used by the middlewares and api handlers.
const String requestEventKeyLogMeta = 'pbLogMeta'; // extra data to store with the request activity log

const String requestEventKeyExecStart = '__execStart'; // the value must be a running Stopwatch
const String requestEventKeySkipSuccessActivityLog = '__skipSuccessActivityLogger'; // the value must be bool

const int defaultWWWRedirectMiddlewarePriority = -99999;
const String defaultWWWRedirectMiddlewareId = 'pbWWWRedirect';

const int defaultActivityLoggerMiddlewarePriority = defaultRateLimitMiddlewarePriority - 40;
const String defaultActivityLoggerMiddlewareId = 'pbActivityLogger';
const String defaultSkipSuccessActivityLogMiddlewareId = 'pbSkipSuccessActivityLog';

const int defaultPanicRecoverMiddlewarePriority = defaultRateLimitMiddlewarePriority - 30;
const String defaultPanicRecoverMiddlewareId = 'pbPanicRecover';

const int defaultSuperuserIPsWhitelistMiddlewarePriority = defaultLoadAuthTokenMiddlewarePriority + 5;
const String defaultSuperuserIPsWhitelistMiddlewareId = 'pbSuperuserIPsWhitelist';

const int defaultSecurityHeadersMiddlewarePriority = defaultRateLimitMiddlewarePriority - 10;
const String defaultSecurityHeadersMiddlewareId = 'pbSecurityHeaders';

/// wwwRedirect performs www->non-www redirect(s) if the request host
/// matches with one of the values in redirectHosts.
///
/// This middleware is registered by default on Serve for all routes.
Handler<RequestEvent> wwwRedirect(List<String> redirectHosts) => BeforeHandler<RequestEvent>(
  id: defaultWWWRedirectMiddlewareId,
  priority: defaultWWWRedirectMiddlewarePriority,
  before: (RequestEvent e) {
    final String host = e.requestHeader('host');
    if (host.startsWith('www.') && redirectHosts.contains(host)) {
      e.redirect(307, '${e.isTLS() ? 'https://' : 'http://'}${host.substring(4)}${e.uri}');
      return false;
    }
    return true;
  },
);

/// panicRecover returns a default panic-recover handler.
///
/// The Dart counterpart of a panic is an [Error] (a bug, like a null check); failures are exceptions.
/// The handler only marks the request: when the route is done, the router makes [recoverPanic] of an [Error].
Handler<RequestEvent> panicRecover() => BeforeHandler<RequestEvent>(
  id: defaultPanicRecoverMiddlewareId,
  priority: defaultPanicRecoverMiddlewarePriority,
  before: (RequestEvent e) {
    e.state.recovers = true;
    return true;
  },
);

/// The 500 that panicRecover answers with for an [Error].
ApiError recoverPanic(Error err, StackTrace stack) {
  final String trace = '$stack';
  return newInternalServerError(
    '',
    AppError('[PANIC RECOVER] $err ${trace.length > 2048 ? trace.substring(0, 2048) : trace}'),
  );
}

/// securityHeaders middleware adds common security headers to the response.
///
/// This middleware is registered by default for all routes.
Handler<RequestEvent> securityHeaders() => BeforeHandler<RequestEvent>(
  id: defaultSecurityHeadersMiddlewareId,
  priority: defaultSecurityHeadersMiddlewarePriority,
  before: (RequestEvent e) {
    e.response.header()
      ..set('X-XSS-Protection', '1; mode=block')
      ..set('X-Content-Type-Options', 'nosniff')
      ..set('X-Frame-Options', 'SAMEORIGIN')
      ..set('Cross-Origin-Opener-Policy', 'same-origin');

    // @todo consider a default HSTS?
    // (see also https://webkit.org/blog/8146/protecting-against-hsts-abuse/)
    return true;
  },
);

/// Whether [ip] passes the SuperuserIPs whitelist setting (an empty whitelist allows every IP).
bool isSuperuserIPAllowed(App app, String ip) {
  final List<String> ips = app.settings().superuserIPs;
  return ips.isEmpty || isIPInList(ips, ip);
}

/// superuserIPsWhitelist middleware checks the current authenticated superuser IP
/// against the configured SuperuserIPs whitelist setting.
///
/// This middleware is registered by default for all routes.
Handler<RequestEvent> superuserIPsWhitelist() => BeforeHandler<RequestEvent>(
  id: defaultSuperuserIPsWhitelistMiddlewareId,
  priority: defaultSuperuserIPsWhitelistMiddlewarePriority,
  before: (RequestEvent e) {
    if (e.hasSuperuserAuth()) {
      if (!isSuperuserIPAllowed(e.app, e.realIP())) {
        throw e.forbiddenError('', const AppError('superuser IP is not whitelisted'));
      }
    }
    return true;
  },
);

/// SkipSuccessActivityLog is a helper middleware that instructs the global
/// activity logger to log only requests that have failed/returned an error.
Handler<RequestEvent> skipSuccessActivityLog() => BeforeHandler<RequestEvent>(
  id: defaultSkipSuccessActivityLogMiddlewareId,
  before: (RequestEvent e) {
    e.set(requestEventKeySkipSuccessActivityLog, true);
    return true;
  },
);

/// activityLogger middleware takes care to save the request information
/// into the logs database.
///
/// This middleware is registered by default for all routes.
///
/// The middleware does nothing if the app logs retention period is zero
/// (aka. app.settings().logs.maxDays = 0).
///
/// Users can attach the [skipSuccessActivityLog] middleware if
/// you want to log only the failed requests.
///
/// The handler starts the clock and marks the request. The router calls [logRequest] when the route is done
/// (before the answer is sent: Dox's terminate step would cost a Future for every request).
Handler<RequestEvent> activityLogger() => BeforeHandler<RequestEvent>(
  id: defaultActivityLoggerMiddlewareId,
  priority: defaultActivityLoggerMiddlewarePriority,
  before: (RequestEvent e) {
    e.set(requestEventKeyExecStart, Stopwatch()..start());
    e.state.logs = true;
    return true;
  },
);

void logRequest(RequestEvent event, Object? err) {
  final LogsConfig logs = event.app.settings().logs;

  // no logs retention
  if (logs.maxDays == 0) return;

  int status = event.status();

  // check if it is "benign" to decide whether to log it as error or just info
  final bool isOKState = status < 400 && status > 199 && canBeIgnored(err);

  // the OK route has explicitly disabled the activity logger
  if (isOKState && event.get(requestEventKeySkipSuccessActivityLog) != null) return;

  final String method = _cutStr(event.request.method.toUpperCase(), 50);
  final String requestUri = _cutStr('${event.uri}', 3000);

  final List<Object?> attrs = <Object?>[
    'type', 'request', //
    'url', requestUri,
    'method', method,
    'referer', _cutStr(event.requestHeader('referer'), 2000),
    'userAgent', _cutStr(event.requestHeader('user-agent'), 2000),
  ];

  // parse the request error state no matter of the log type
  if (err != null) {
    final String errMsgSuffix = isOKState ? ' (often benign, see #8361)' : '';
    final ApiError? apiErr = errorAs<ApiError>(err);
    if (apiErr != null) {
      // in case the status header wasn't written yet
      if (status == 0) status = apiErr.status;
      // for a wrapped ApiError it is the text of the original error since it could contain more information
      attrs.addAll(<Object?>['error', '$err$errMsgSuffix', 'details', apiErr.rawData]);
    } else {
      attrs.addAll(<Object?>['error', '$err$errMsgSuffix']);
    }
  }

  attrs.addAll(<Object?>['status', status]);

  if (event.get(requestEventKeyExecStart) case final Stopwatch started) {
    attrs.addAll(<Object?>['execTime', started.elapsedMicroseconds / 1000]);
  }
  if (event.get(requestEventKeyLogMeta) case final Object meta) {
    attrs.addAll(<Object?>['meta', meta]);
  }

  final Record? auth = event.auth;
  attrs.addAll(<Object?>['auth', auth?.collection().name ?? '']);
  if (auth != null && logs.logAuthId) attrs.addAll(<Object?>['authId', auth.id]);

  if (logs.logIP) attrs.addAll(<Object?>['userIP', event.realIP(), 'remoteIP', event.remoteIP()]);

  // the logger collects the entries and writes them later in one go
  String url = requestUri;
  if (url.contains('%')) {
    try {
      url = Uri.decodeComponent(url);
    } on ArgumentError {
      // keep the escaped one
    } on FormatException {
      // keep the escaped one
    }
  }
  if (isOKState) {
    event.app.logger().info('$method $url', attrs);
  } else {
    event.app.logger().error('$method $url', attrs);
  }
}

String _cutStr(String str, int max) => str.length > max ? '${str.substring(0, max)}...' : str;

/// benignErrors are usually returned after OK status has been already
/// written and are mostly informative (aka. can be safely ignored).
///
/// See https://github.com/pocketbase/pocketbase/discussions/8361.
const List<String> _benignErrors = <String>[
  'http2: request body closed due to handler exiting',
  'http2: stream closed',
  'write: broken pipe',
  'write error: client disconnected',
];

bool canBeIgnored(Object? err) => err == null || _benignErrors.any('$err'.contains);
