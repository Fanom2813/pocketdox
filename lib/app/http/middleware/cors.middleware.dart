// Ported from: apis/middlewares_cors.go
//
// -------------------------------------------------------------------
// This middleware is ported from echo/middleware to minimize the breaking
// changes and differences in the API behavior from earlier PocketBase versions
// (https://github.com/labstack/echo/blob/ec5b858dab6105ab4c3ed2627d1ebdfb6ae1ecb8/middleware/cors.go).
//
// The MIT License (MIT)
// Copyright (c) 2021 LabStack
// -------------------------------------------------------------------
import 'dart:async';

import 'package:pocketdox/app/http/middleware/default.middleware.dart';
import 'package:pocketdox/src/core/event_request.dart';
import 'package:pocketdox/src/tools/hook/hook.dart';
import 'package:pocketdox/src/tools/router/response.dart';

const String defaultCorsMiddlewareId = 'pbCors';

/// before the activity logger and rate limit so that OPTIONS preflight requests are not counted
const int defaultCorsMiddlewarePriority = defaultActivityLoggerMiddlewarePriority - 1;

/// CORSConfig defines the config for CORS middleware.
class CORSConfig {
  const CORSConfig({
    this.allowOrigins = const <String>['*'],
    this.allowOriginFunc,
    this.allowMethods = const <String>['GET', 'HEAD', 'PUT', 'PATCH', 'POST', 'DELETE'],
    this.allowHeaders = const <String>[],
    this.allowCredentials = false,
    this.unsafeWildcardOriginWithAllowCredentials = false,
    this.exposeHeaders = const <String>[],
    this.maxAge = 0,
  });

  /// AllowOrigins determines the value of the Access-Control-Allow-Origin
  /// response header. This header defines a list of origins that may access the
  /// resource.
  ///
  /// The wildcard characters '*' and '?' are supported as subdomain segments
  /// and are converted to regex fragments '.*' and '.' accordingly.
  ///
  /// Security: use extreme caution when handling the origin, and carefully
  /// validate any logic. Remember that attackers may register hostile domain names.
  /// See https://blog.portswigger.net/2016/10/exploiting-cors-misconfigurations-for.html
  final List<String> allowOrigins;

  /// AllowOriginFunc is a custom function to validate the origin. It takes the
  /// origin as an argument and returns true if allowed or false otherwise. If
  /// this option is set, allowOrigins is ignored.
  ///
  /// Security: use extreme caution when handling the origin, and carefully
  /// validate any logic. Remember that attackers may register hostile domain names.
  final FutureOr<bool> Function(String origin)? allowOriginFunc;

  /// AllowMethods determines the value of the Access-Control-Allow-Methods
  /// response header.  This header specified the list of methods allowed when
  /// accessing the resource.  This is used in response to a preflight request.
  final List<String> allowMethods;

  /// AllowHeaders determines the value of the Access-Control-Allow-Headers
  /// response header.  This header is used in response to a preflight request to
  /// indicate which HTTP headers can be used when making the actual request.
  final List<String> allowHeaders;

  /// AllowCredentials determines the value of the
  /// Access-Control-Allow-Credentials response header.  This header indicates
  /// whether or not the response to the request can be exposed when the
  /// credentials mode (Request.credentials) is true.
  ///
  /// Security: avoid using `allowCredentials = true` with `allowOrigins = *`.
  /// See "Exploiting CORS misconfigurations for Bitcoins and bounties",
  /// https://blog.portswigger.net/2016/10/exploiting-cors-misconfigurations-for.html
  final bool allowCredentials;

  /// UnsafeWildcardOriginWithAllowCredentials UNSAFE/INSECURE: allows wildcard '*' origin to be used with AllowCredentials
  /// flag. In that case we consider any origin allowed and send it back to the client with `Access-Control-Allow-Origin` header.
  ///
  /// This is INSECURE and potentially leads to [cross-origin](https://portswigger.net/research/exploiting-cors-misconfigurations-for-bitcoins-and-bounties)
  /// attacks. See: https://github.com/labstack/echo/issues/2400 for discussion on the subject.
  final bool unsafeWildcardOriginWithAllowCredentials;

  /// ExposeHeaders determines the value of Access-Control-Expose-Headers, which
  /// defines a list of headers that clients are allowed to access.
  final List<String> exposeHeaders;

  /// MaxAge determines the value of the Access-Control-Max-Age response header.
  /// This header indicates how long (in seconds) the results of a preflight
  /// request can be cached.
  /// The header is set only if maxAge != 0, negative value sends "0" which instructs browsers not to cache that response.
  final int maxAge;
}

/// DefaultCORSConfig is the default CORS middleware config.
const CORSConfig defaultCORSConfig = CORSConfig();

/// CORS returns a CORS middleware.
Handler<RequestEvent> cors(CORSConfig config) {
  final List<String> allowOrigins = config.allowOrigins.isEmpty
      ? defaultCORSConfig.allowOrigins
      : config.allowOrigins;
  final List<RegExp> allowOriginPatterns = <RegExp>[
    for (final String origin in allowOrigins)
      // "*" is handled differently and does not need regexp
      if (origin != '*')
        RegExp('^${RegExp.escape(origin).replaceAll(r'\*', '.*').replaceAll(r'\?', '.')}\$'),
  ];

  final String allowMethods = (config.allowMethods.isEmpty ? defaultCORSConfig.allowMethods : config.allowMethods)
      .join(',');
  final String allowHeaders = config.allowHeaders.join(',');
  final String exposeHeaders = config.exposeHeaders.join(',');
  final String maxAge = config.maxAge > 0 ? '${config.maxAge}' : '0';

  String allowedOrigin(String origin) {
    for (final String o in allowOrigins) {
      if (o == '*' && config.allowCredentials && config.unsafeWildcardOriginWithAllowCredentials) return origin;
      if (o == '*' || o == origin) return o;
      if (_exactWildcardMatch(origin, o)) return origin;
    }
    // to avoid regex cost by invalid (long) domains (253 is domain name max limit)
    if (origin.length <= 253 + 3 + 5 && origin.contains('://')) {
      if (allowOriginPatterns.any((RegExp re) => re.hasMatch(origin))) return origin;
    }
    return '';
  }

  FutureOr<void> handle(RequestEvent e, String allowOrigin, {required bool preflight}) {
    // Origin not allowed
    if (allowOrigin == '') {
      if (!preflight) return e.next();
      e.noContent(204);
      return null;
    }

    final ResponseHeader h = e.response.header()..set('Access-Control-Allow-Origin', allowOrigin);
    if (config.allowCredentials) h.set('Access-Control-Allow-Credentials', 'true');

    // Simple request
    if (!preflight) {
      if (exposeHeaders != '') h.set('Access-Control-Expose-Headers', exposeHeaders);
      return e.next();
    }

    // Preflight request
    h
      ..add('Vary', 'Access-Control-Request-Method')
      ..add('Vary', 'Access-Control-Request-Headers')
      ..set('Access-Control-Allow-Methods', allowMethods);
    final String headers = allowHeaders != '' ? allowHeaders : e.requestHeader('access-control-request-headers');
    if (headers != '') h.set('Access-Control-Allow-Headers', headers);
    if (config.maxAge != 0) h.set('Access-Control-Max-Age', maxAge);
    e.noContent(204);
  }

  return Handler<RequestEvent>(
    id: defaultCorsMiddlewareId,
    priority: defaultCorsMiddlewarePriority,
    func: (RequestEvent e) {
      e.response.header().add('Vary', 'Origin');

      // Preflight request is an OPTIONS request, using three HTTP request headers: Access-Control-Request-Method,
      // Access-Control-Request-Headers, and the Origin header. See: https://developer.mozilla.org/en-US/docs/Glossary/Preflight_request
      // For simplicity we just consider method type and later `Origin` header.
      final bool preflight = e.request.method == 'OPTIONS';

      // No Origin provided. This is (probably) not request from actual browser - proceed executing middleware chain
      final String origin = e.requestHeader('origin');
      if (origin == '') return handle(e, '', preflight: preflight);

      final FutureOr<bool> Function(String)? check = config.allowOriginFunc;
      if (check == null) return handle(e, allowedOrigin(origin), preflight: preflight);
      final FutureOr<bool> allowed = check(origin);
      if (allowed is bool) return handle(e, allowed ? origin : '', preflight: preflight);
      return allowed.then((bool ok) => handle(e, ok ? origin : '', preflight: preflight));
    },
  );
}

bool _matchScheme(String domain, String pattern) {
  final int d = domain.indexOf(':');
  final int p = pattern.indexOf(':');
  return d != -1 && p != -1 && domain.substring(0, d) == pattern.substring(0, p);
}

/// Compares a domain with a * wildcard pattern.
bool _exactWildcardMatch(String domain, String pattern) {
  if (!_matchScheme(domain, pattern)) return false;

  final int d = domain.indexOf('://');
  final int p = pattern.indexOf('://');
  if (d == -1 || p == -1) return false;

  final String domAuth = domain.substring(d + 3);
  // to avoid long loop by invalid long domain
  if (domAuth.length > 253) return false;

  final List<String> domComp = domAuth.split('.');
  final List<String> patComp = pattern.substring(p + 3).split('.');
  if (patComp.length != domComp.length) return false;
  for (int i = 0; i < domComp.length; i++) {
    if (patComp[i] != '*' && patComp[i] != domComp[i]) return false;
  }
  return true;
}
