// Ported from: core/event_request.go
import 'package:dox_core/dox_core.dart';

import '../tools/inflector/inflector.dart';
import '../tools/router/event.dart';
import 'base.dart';
import 'record_model.dart';
import 'record_model_superusers.dart';
import 'settings_model.dart';

/// Common request store keys used by the middlewares and api handlers.
const String requestEventKeyInfoContext = 'infoContext';

/// What all events of one request share.
class RequestState extends EventState {
  // ignore: avoid_types_as_parameter_names
  RequestState(this.app, super.request, {super.detached});

  App app;
  Record? auth;
  RequestInfo? info;

  /// Dart only: set by the activityLogger and panicRecover middlewares. The router (lib/src/http/dox_routes.dart)
  /// logs the request and turns an [Error] into a 500 when the route is done, so that they cover what Dox runs
  /// before the controller too.
  bool logs = false;
  bool recovers = false;
}

/// The logic of [RequestEvent.realIP] for places that have no event yet (eg. the routes that read their own body).
/// [header] gives all the lines of a request header and [remoteIP] is the already normalized remote address.
String realIPOf(TrustedProxyConfig proxy, List<String>? Function(String name) header, String remoteIP) {
  for (final String h in proxy.headers) {
    final List<String>? values = header(h);
    if (values == null || values.isEmpty || values.last == '') continue;

    // extract the last header value as we expect to be the one controlled by the proxy
    final List<String> ips = values.last.split(',');
    for (final String ip in proxy.useLeftmostIP ? ips : ips.reversed) {
      final String? parsed = expandIP(ip.trim());
      if (parsed != null) return parsed;
    }
  }
  return remoteIP;
}

/// RequestEvent defines the PocketBase router handler event.
class RequestEvent extends RouterEvent<RequestState> {
  RequestEvent(App app, DoxRequest request) : super(RequestState(app, request));

  /// An event whose response is only collected, for a part of a batch.
  RequestEvent.detached(App app, DoxRequest request) : super(RequestState(app, request, detached: true));

  /// An event that shares the request, the response, the auth record and the store of [e].
  RequestEvent.of(RequestEvent e) : super(e.state);

  App get app => state.app;
  set app(App v) => state.app = v;

  Record? get auth => state.auth;
  set auth(Record? v) => state.auth = v;

  /// RealIP returns the "real" IP address from the configured trusted proxy headers.
  ///
  /// If Settings.trustedProxy is not configured or the found IP is empty,
  /// it fallbacks to e.remoteIP().
  ///
  /// NB!
  /// Be careful when used in a security critical context as it relies on
  /// the trusted proxy to be properly configured and your app to be accessible only through it.
  /// If you are not sure, use e.remoteIP().
  String realIP() => realIPOf(app.settings().trustedProxy, (String h) => this.request.httpHeaders[h], remoteIP());

  /// HasSuperuserAuth checks whether the current RequestEvent has superuser authentication loaded.
  bool hasSuperuserAuth() => state.auth?.isSuperuser() ?? false;

  /// RequestInfo parses the current request into RequestInfo instance.
  ///
  /// Note that the returned result is cached to avoid copying the request data multiple times
  /// but the auth state and other common store items are always refreshed in case they were changed by another handler.
  RequestInfo requestInfo() {
    final Object? ctx = get(requestEventKeyInfoContext);
    final String infoCtx = ctx is String && ctx != '' ? ctx : requestInfoContextDefault;
    return (state.info ??= RequestInfo._of(state, bindBody()))
      ..auth = auth
      ..context = infoCtx;
  }
}

// -------------------------------------------------------------------

const String requestInfoContextDefault = 'default';
const String requestInfoContextExpand = 'expand';
const String requestInfoContextRealtime = 'realtime';
const String requestInfoContextProtectedFile = 'protectedFile';
const String requestInfoContextBatch = 'batch';
const String requestInfoContextOAuth2 = 'oauth2';
const String requestInfoContextOTP = 'otp';
const String requestInfoContextPasswordAuth = 'password';

/// RequestInfo defines a HTTP request data struct, usually used
/// as part of the `@request.*` filter resolver.
///
/// The Query and Headers fields contains only the first value for each found entry.
class RequestInfo {
  RequestInfo({
    Map<String, String>? query,
    Map<String, String>? headers,
    Map<String, Object?>? body,
    this.auth,
    this.method = '',
    this.context = requestInfoContextDefault,
  }) : _query = query ?? <String, String>{},
       _headers = headers ?? <String, String>{},
       body = body ?? <String, Object?>{};

  RequestInfo._of(EventState state, this.body) : _state = state, method = state.request.method, context = '';

  RequestInfo._shared(RequestInfo o, this.context, this.auth)
    : _state = o._state,
      _query = o._query,
      _headers = o._headers,
      body = o.body,
      method = o.method;

  // Most requests never look at the query or the headers, so they are read on first use.
  EventState? _state;
  Map<String, String>? _query;
  Map<String, String>? _headers;

  Map<String, String> get query => _query ??= _readQuery();
  set query(Map<String, String> v) => _query = v;

  Map<String, String> get headers => _headers ??= _readHeaders();
  set headers(Map<String, String> v) => _headers = v;

  Map<String, Object?> body;
  Record? auth;
  String method;
  String context;

  Map<String, String> _readQuery() => <String, String>{
    for (final MapEntry<String, List<String>> e in (_state!.uri ?? _state!.request.uri).queryParametersAll.entries)
      e.key: e.value.first,
  };

  /// For consistency with the JS SDKs, the header keys are normalized to snake_case.
  /// ("X-Token" is converted to "x_token")
  Map<String, String> _readHeaders() {
    final Map<String, String> result = <String, String>{};
    _state!.request.httpHeaders.forEach((String name, List<String> values) {
      if (values.isNotEmpty) result[snakecase(name)] = values.first;
    });
    // (an empty one is removed)
    _state!.headers?.forEach(
      (String name, String value) => value == '' ? result.remove(snakecase(name)) : result[snakecase(name)] = value,
    );
    return result;
  }

  /// HasSuperuserAuth checks whether the current RequestInfo instance has superuser authentication loaded.
  bool hasSuperuserAuth() => auth?.isSuperuser() ?? false;

  /// A copy that shares the data of this one, for another [context] and, with [changeAuth], another [auth].
  RequestInfo withContext(String context, {Record? auth, bool changeAuth = false}) =>
      RequestInfo._shared(this, context, changeAuth ? auth : this.auth);

  /// Clone creates a new shallow copy of the current RequestInfo and its Auth record (if any).
  RequestInfo clone() => RequestInfo(
    method: method,
    context: context,
    query: <String, String>{...query},
    body: <String, Object?>{...body},
    headers: <String, String>{...headers},
    auth: auth?.fresh(),
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'query': query,
    'headers': headers,
    'body': body,
    'auth': auth,
    'method': method,
    'context': context,
  };
}
