// Dart only: gives the PocketBase routes to the router of Dox.
//
// Dox finds the route (a tree per HTTP method, most specific pattern first, the same order as Go's
// http.ServeMux). Three things of ServeMux are added here:
//   - a pattern without a method answers every method, and GET also answers HEAD
//   - "/a" and "/a/" are two paths (Dox treats them as one)
//   - "/a/{rest...}" also matches "/a/"
//
// The middlewares of a route that only work before it (BeforeHandler) are middlewares of Dox: Dox runs them from the
// list of the route, with no Future when none waits. The rest of the chain of PocketBase runs in the controller.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/http/http_request_handler.dart' show runRoute;
import 'package:dox_core/http/http_route_handler.dart' show httpRouteHandler;
import 'package:dox_core/http/request/form_data_visitor.dart';
import 'package:dox_core/http/request/form_input.dart';
import 'package:dox_core/http/request/http_request_body.dart';
import 'package:dox_core/router/route_data.dart';
import 'package:dox_core/router/route_index.dart' show RouteMatch;
import 'package:dox_core/utils/utils.dart' show requestPath;
import 'package:pocketdox/app/http/middleware/body_limit.middleware.dart';
import 'package:pocketdox/app/http/middleware/auth.middleware.dart';
import 'package:pocketdox/app/http/middleware/default.middleware.dart';
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/event_request.dart';
import 'package:pocketdox/src/core/record_model_superusers.dart';
import 'package:pocketdox/src/core/record_tokens.dart';
import 'package:pocketdox/src/tools/router/router.dart' hide Route, Router, RouterGroup;
import 'package:pocketdox/src/tools/router/router.dart' as pb show Router;

const List<String> _methods = <String>['GET', 'HEAD', 'POST', 'PUT', 'PATCH', 'DELETE', 'OPTIONS', 'SEARCH'];

enum _Kind { exact, slash, rest }

class _Part {
  _Part(this.text, this.isParam);
  final String text;
  final bool isParam;
}

/// A route with its pattern taken apart.
class _Entry {
  _Entry(this.route) {
    String path = route.pattern;
    final int slash = path.indexOf('/');
    if (slash < 0) throw ArgumentError('invalid route pattern "$path": it must have a path');
    host = path.substring(0, slash);
    path = path.substring(slash + 1);

    final List<String> segments = path.split('/');
    final String last = segments.removeLast();
    if (last == r'{$}') {
      kind = _Kind.slash;
    } else if (last == '') {
      kind = _Kind.rest;
    } else if (last.startsWith('{') && last.endsWith('...}')) {
      kind = _Kind.rest;
      restName = last.substring(1, last.length - 4);
    } else {
      segments.add(last);
    }
    for (final String s in segments) {
      final bool param = s.startsWith('{') && s.endsWith('}');
      parts.add(_Part(param ? s.substring(1, s.length - 1) : s, param));
    }
    base = '/${parts.map((_Part p) => p.isParam ? '{${p.text}}' : _encode(p.text)).join('/')}';
    shape = '$host/${parts.map((_Part p) => p.isParam ? '{}' : p.text).join('/')} ${kind.name}';
  }

  final CompiledRoute<RequestEvent> route;

  /// The middlewares that Dox runs: the leading handlers of the route that only work before it (see [BeforeHandler]).
  /// The rest of the chain, from the first handler that waits for `e.next()`, and the action run in [tail].
  late final List<BeforeHandler<RequestEvent>> before = <BeforeHandler<RequestEvent>>[
    ...route.hook.handlers
        .takeWhile((Handler<RequestEvent> h) => h is BeforeHandler<RequestEvent>)
        .cast<BeforeHandler<RequestEvent>>(),
  ];

  late final Hook<RequestEvent> tail = _tailOf(route.hook.handlers.skip(before.length));

  static Hook<RequestEvent> _tailOf(Iterable<Handler<RequestEvent>> handlers) {
    final Hook<RequestEvent> hook = Hook<RequestEvent>()..isInternal = true;
    handlers.forEach(hook.bind);
    return hook;
  }

  /// Runs what Dox did not run before the controller.
  FutureOr<void> runTail(RequestEvent event) {
    if (!route.isBuiltIn) event.beforeCustomCode();
    return tail.trigger(event, route.action);
  }

  late final String host;
  final List<_Part> parts = <_Part>[];
  _Kind kind = _Kind.exact;
  String restName = '';

  /// The path without the wildcard at the end.
  late final String base;

  /// Equal for patterns that match the same paths.
  late final String shape;

  late final String label = route.method == '' ? route.pattern : '${route.method} ${route.pattern}';

  /// Whether a [bodyLimit] of the route turns the limit off.
  late final bool hasNoBodyLimit = (_bodyLimit ?? 1) <= 0;

  int? get _bodyLimit {
    int? limit;
    for (final Handler<RequestEvent> h in route.hook.handlers) {
      if (h is BodyLimitHandler) limit = h.limit;
    }
    return limit;
  }

  bool get onlySuperusers =>
      route.hook.handlers.any((Handler<RequestEvent> h) => h.id == defaultRequireSuperuserAuthMiddlewareId);

  /// The placeholder values when this route matches the [segments] of a path, else null.
  Map<String, dynamic>? match(List<String> segments, String requestHost) {
    if (host != '' && host != requestHost) return null;
    final int n = parts.length;
    if (kind == _Kind.rest ? segments.length <= n : segments.length != (kind == _Kind.slash ? n + 1 : n)) return null;
    if (kind == _Kind.slash && segments.last != '') return null;

    final Map<String, dynamic> out = <String, dynamic>{};
    for (int i = 0; i < n; i++) {
      final String value = _decode(segments[i]);
      if (parts[i].isParam) {
        if (value == '') return null;
        out[parts[i].text] = value;
      } else if (value != parts[i].text) {
        return null;
      }
    }
    if (restName != '') out[restName] = _decode(segments.sublist(n).join('/'));
    return out;
  }

  /// Negative when this pattern is more specific than [other].
  int compareTo(_Entry other) {
    if ((host == '') != (other.host == '')) return host == '' ? 1 : -1;
    for (int i = 0; i < parts.length && i < other.parts.length; i++) {
      if (parts[i].isParam != other.parts[i].isParam) return parts[i].isParam ? 1 : -1;
    }
    if (parts.length != other.parts.length) return other.parts.length - parts.length;
    return kind.index - other.kind.index;
  }
}

/// The way clients write [s] in a path.
String _encode(String s) => Uri(pathSegments: <String>[s]).path;

String _decode(String s) {
  if (!s.contains('%')) return s;
  try {
    return Uri.decodeComponent(s);
  } on ArgumentError {
    return s;
  } on FormatException {
    return s;
  }
}

/// The routes of one app.
class DoxRoutes {
  DoxRoutes(this.app, pb.Router<RequestEvent> router)
    : _entries = <_Entry>[for (final CompiledRoute<RequestEvent> r in router.compile()) _Entry(r)] {
    for (final _Entry e in _entries) {
      if (!_methods.contains(e.route.method) && e.route.method != '') _custom.add(e.route.method);
    }
    for (final String method in <String>[..._methods, ..._custom]) {
      final List<_Entry> all = _byMethod[method] = _forMethod(method);
      _folders[method] = <_Entry>[
        for (final _Entry e in all)
          if (e.kind != _Kind.exact && e.parts.isNotEmpty) e,
      ];
    }
  }

  final App app;
  final List<_Entry> _entries;
  final Set<String> _custom = <String>{};
  final Map<String, List<_Entry>> _byMethod = <String, List<_Entry>>{};

  /// The routes that end with a slash, except "/".
  final Map<String, List<_Entry>> _folders = <String, List<_Entry>>{};

  /// Go's ServeMux redirects "/a" to "/a/" when "/a/" is the start of a folder route and "/a" has no route.
  DoxResponse? _redirectToSlash(DoxRequest req, String path) {
    final List<_Entry> folders = _folders[req.method] ?? const <_Entry>[];
    if (folders.isEmpty || path.endsWith('/')) return null;
    final List<String> segments = <String>[...path.substring(1).split('/'), ''];
    for (final _Entry e in folders) {
      if (e.parts.length + 1 != segments.length) continue;
      if (e.match(segments, (req.httpHeaders.value('host') ?? '').split(':').first.toLowerCase()) != null) {
        return _temporaryRedirect(req, '$path/');
      }
    }
    return null;
  }

  /// All routes that answer [method]. A route of exactly that method wins over one for any method.
  List<_Entry> _forMethod(String method) {
    final Map<String, _Entry> out = <String, _Entry>{};
    for (final String m in <String>[method, if (method == 'HEAD') 'GET', '']) {
      for (final _Entry e in _entries) {
        if (e.route.method == m) out.putIfAbsent(e.shape, () => e);
      }
    }
    return out.values.toList();
  }

  /// What [register] has put into the tables of Dox.
  final List<RouteData> _registered = <RouteData>[];
  final List<String> _mounted = <String>[];

  /// The routes that are in use now, for each app.
  static final Expando<DoxRoutes> _current = Expando<DoxRoutes>();

  /// Adds the routes to the route table of Dox, in the place of the ones that [app] had there before. The routes of
  /// others, eg. of the Dox app that PocketDox is a part of, stay.
  void register() {
    final Route dox = Route();
    final DoxRoutes? old = _current[app];
    final int at = old == null ? -1 : dox.routes.indexWhere(old._registered.contains);
    old?._unregister();
    // (Dox keeps its index when the number of routes stays the same)
    dox.index;
    final List<RouteData> table = <RouteData>[];
    _byMethod.forEach((String method, List<_Entry> entries) {
      final List<RouteData> second = <RouteData>[];
      for (final _Entry e in entries) {
        final String? domain = e.host == '' ? null : e.host;
        // Dox runs the middlewares: first the check of the path, then the ones that only work before the route, last the
        // controller, which runs the rest of the chain of PocketBase
        final List<dynamic> handler = <dynamic>[
          _Begin(this, e),
          for (final BeforeHandler<RequestEvent> h in e.before) _Stage(h),
          (DoxRequest req) => _controller(e, req),
        ];
        if (e.kind != _Kind.rest) {
          table.add(RouteData(method: method, path: e.base, controllers: handler, domain: domain));
          continue;
        }
        final String name = e.restName == '' ? 'pbRest' : e.restName;
        table.add(
          RouteData(
            method: method,
            path: '${e.base == '/' ? '' : e.base}/{$name*}',
            controllers: handler,
            domain: domain,
          ),
        );
        // an explicit route of this path comes first
        second.add(RouteData(method: method, path: e.base, controllers: handler, domain: domain));
      }
      table.addAll(second);
    });

    dox.routes.insertAll(at < 0 ? dox.routes.length : at, table);

    // the methods that no route names (eg. PROPFIND) go to the routes for any method
    Route.fallback((DoxRequest req) => _slow(req), when: (HttpRequest _) => true);

    _registered
      ..addAll(table)
      ..add(dox.fallbacks.last);
    _mountUnlimitedBodies();
    _current[app] = this;
  }

  void _unregister() {
    final Set<RouteData> mine = Set<RouteData>.identity()..addAll(_registered);
    Route()
      ..routes.removeWhere(mine.contains)
      ..fallbacks.removeWhere(mine.contains);
    _mounted.forEach(Route.unmount);
  }

  /// The first middleware: what ServeMux does before any middleware, and the event for the rest. It answers when
  /// the request has to be redirected or goes to another route than the one Dox found.
  FutureOr<dynamic> _begin(_Entry e, DoxRequest req) {
    final String path = requestPath(req.httpRequest);
    if (_redirectToClean(req, path) case final DoxResponse r) return r;
    final bool slash = path.length > 1 && path.codeUnitAt(path.length - 1) == 0x2F;
    Map<String, dynamic> values = req.param;
    if (e.kind == _Kind.exact) {
      if (slash) return _slow(req);
    } else if (e.kind == _Kind.slash) {
      if (!slash && path != '/') return _slow(req);
    } else {
      final String name = e.restName == '' ? 'pbRest' : e.restName;
      final Object? rest = values[name];
      if (rest == null) {
        // "/a" is not "/a/"
        if (!slash && path != '/') return _slow(req);
        values = <String, dynamic>{...values, name: ''};
      } else if (!slash) {
        if (_redirectToSlash(req, path) case final DoxResponse r) return r;
      } else {
        values = <String, dynamic>{...values, name: '$rest/'};
      }
    }
    final FutureOr<void> sync = app.syncShared();
    if (sync is Future<void>) return sync.then((_) => _open(e, req, values));
    return _open(e, req, values);
  }

  RequestEvent _newEvent(_Entry e, DoxRequest req, Map<String, dynamic> values) {
    final RequestEvent event = RequestEvent(app, req);
    event.state
      ..pattern = e.label
      ..pathValues = values;
    return event;
  }

  /// Makes the event of the request, for the middlewares and the controller after this one.
  DoxRequest _open(_Entry e, DoxRequest req, Map<String, dynamic> values) {
    req.boundValues[_eventKey] = _newEvent(e, req, values);
    return req;
  }

  static const String _eventKey = 'pbEvent';

  /// The last item of a route: runs what is left of the chain of PocketBase, and the action.
  FutureOr<DoxResponse> _controller(_Entry e, DoxRequest req) =>
      _execute(req.boundValues[_eventKey]! as RequestEvent, e.runTail);

  /// Finds the route like Go's ServeMux, for the few paths where Dox and ServeMux differ.
  FutureOr<DoxResponse> _slow(DoxRequest req) {
    final String path = requestPath(req.httpRequest);
    if (_redirectToClean(req, path) case final DoxResponse r) return r;
    final (_Entry, Map<String, dynamic>)? found = _find(req.method, path, req.httpHeaders.value('host'));
    if (found == null || found.$1.kind == _Kind.rest) {
      if (_redirectToSlash(req, path) case final DoxResponse r) return r;
    }
    // the router always has a route for everything, but its path can be taken by a host
    if (found == null) return _done(RequestEvent(app, req), newNotFoundError());
    return _run(found.$1, req, found.$2);
  }

  /// The most specific route of a path, with its placeholder values.
  (_Entry, Map<String, dynamic>)? _find(String method, String path, String? hostHeader) {
    final List<String> segments = path.substring(1).split('/');
    final String host = (hostHeader ?? '').split(':').first.toLowerCase();
    (_Entry, Map<String, dynamic>)? best;
    for (final _Entry e in _byMethod[method] ?? _forMethod('')) {
      if (best != null && e.compareTo(best.$1) >= 0) continue;
      final Map<String, dynamic>? values = e.match(segments, host);
      if (values != null) best = (e, values);
    }
    return best;
  }

  /// The whole chain of PocketBase, for a route that Dox did not find (see [_slow]).
  FutureOr<DoxResponse> _run(_Entry e, DoxRequest req, Map<String, dynamic> values) {
    final FutureOr<void> sync = app.syncShared();
    if (sync is Future<void>) return sync.then((_) => _runAll(e, req, values));
    return _runAll(e, req, values);
  }

  FutureOr<DoxResponse> _runAll(_Entry e, DoxRequest req, Map<String, dynamic> values) =>
      _execute(_newEvent(e, req, values), e.route.run);

  /// Runs [run] and makes the response of what happens. A route that never waits makes no Future.
  FutureOr<DoxResponse> _execute(RequestEvent event, FutureOr<void> Function(RequestEvent) run) {
    try {
      final FutureOr<void> result = run(event);
      if (result is Future<void>) return _finish(result, event);
    } catch (err, stack) {
      return _done(event, err, stack);
    }
    return _done(event, null);
  }

  Future<DoxResponse> _finish(Future<void> result, RequestEvent event) async {
    Object? error;
    StackTrace? stack;
    try {
      await result;
    } catch (err, trace) {
      error = err;
      stack = trace;
    }
    // (the head of a streamed answer is out, so its error can only end it)
    if (!event.response.streaming) return _done(event, error, stack);
    _log(event, error, stack);
    await event.response.end();
    return DoxResponse(null); // Dox does not send it
  }

  // ---------------------------------------------------------------------

  /// Dox reads a body before the route runs, up to the limit of the config. The few routes without a limit
  /// (eg. the upload of a backup) read it here. An upload goes to a temp file, not to the memory.
  void _mountUnlimitedBodies() {
    for (final _Entry e in _entries) {
      if (!e.hasNoBodyLimit) continue;
      final Iterable<_Part> start = e.parts.takeWhile((_Part p) => !p.isParam);
      final String prefix = '/${start.map((_Part p) => _encode(p.text)).join('/')}';
      Route.mount(prefix, _readUnlimited);
      _mounted.add(prefix);
    }
  }

  Future<void> _readUnlimited(HttpRequest req) async {
    final RouteMatch? match = httpRouteHandler(req);
    if (match != null) runRoute(req, match, body: await _unlimitedBody(req));
  }

  /// The body of a request to a route without a limit. Null when Dox has to read it.
  Future<RequestBody?> _unlimitedBody(HttpRequest req) async {
    final ContentType? type = HttpBody.contentTypeOf(req.headers);
    if (type == null) return null;
    final bool form = HttpBody.isFormData(type);
    final bool json = !form && HttpBody.isJson(type);
    if (!form && !json && !HttpBody.isUrlEncoded(type)) return null;

    final _Entry? e = _find(req.method, requestPath(req), req.headers.value('host'))?.$1;
    if (e == null || !e.hasNoBodyLimit) return null;
    // (the middleware of the route refuses the request)
    if (e.onlySuperusers && !_fromSuperuser(req)) return RequestBody.empty();

    if (form) {
      final FormDataVisitor visitor = FormDataVisitor(req, req, boundary: type.parameters['boundary']);
      await visitor.process();
      return RequestBody(
        const FormInput().nested(visitor.inputs, () => visitor.parts),
        kind: BodyKind.multipart,
        parts: visitor.parts,
      );
    }
    final Uint8List bytes = await HttpBody.readBytes(req, noBodyLimit);
    if (bytes.isEmpty) return RequestBody.empty();
    try {
      if (json) {
        final Object? data = jsonDecode(utf8.decode(bytes));
        return RequestBody(data is Map<String, dynamic> ? data : <String, dynamic>{}, kind: BodyKind.json, json: data);
      }
      final String text = utf8.decode(bytes, allowMalformed: true);
      return RequestBody(Uri.splitQueryString(text), kind: BodyKind.urlEncoded, text: text);
    } on FormatException {
      return RequestBody(<String, dynamic>{}, kind: json ? BodyKind.invalidJson : BodyKind.urlEncoded, text: '');
    }
  }

  bool _fromSuperuser(HttpRequest req) => isSuperuserSender(
    app,
    req.headers.value('authorization') ?? '',
    (String h) => req.headers[h],
    req.connectionInfo?.remoteAddress.address,
  );
}

/// Whether a request is sent by a superuser, before the middlewares ran. It decides if the body of a route
/// without a limit is read (see [DoxRoutes._unlimitedBody]).
///
/// It does what the loadAuthToken and superuserIPsWhitelist middlewares do: only a regular auth token
/// (not eg. a file token) of a superuser that comes from a whitelisted IP is accepted.
bool isSuperuserSender(
  App app,
  String authorization,
  List<String>? Function(String name) header,
  String? remoteAddress,
) {
  try {
    final String token = trimBearer(authorization);
    if (token == '' || !app.findAuthRecordByToken(token, const <String>[tokenTypeAuth]).isSuperuser()) return false;
    final String realIP = realIPOf(app.settings().trustedProxy, header, normalizeRemoteIP(remoteAddress));
    return isSuperuserIPAllowed(app, realIP);
  } on Exception {
    return false;
  }
}

/// Go's ServeMux redirects a path with "//", "/./" or "/../" to the clean one.
DoxResponse? _redirectToClean(DoxRequest req, String path) {
  if (!path.contains('//') && !path.contains('/.')) return null;
  final List<String> out = <String>[];
  for (final String s in path.split('/')) {
    if (s == '..') {
      if (out.isNotEmpty) out.removeLast();
    } else if (s != '' && s != '.') {
      out.add(s);
    }
  }
  String clean = '/${out.join('/')}';
  if (path.endsWith('/') && clean != '/') clean += '/';
  return clean == path ? null : _temporaryRedirect(req, clean);
}

DoxResponse _temporaryRedirect(DoxRequest req, String path) {
  // (ServeMux answers before any middleware)
  final HttpHeaders h = req.httpRequest.response.headers;
  const <String>['x-frame-options', 'x-content-type-options', 'x-xss-protection'].forEach(h.removeAll);
  final String query = req.httpRequest.uri.query;
  final String url = query == '' ? path : '$path?$query';
  final String html = url
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&#34;');
  return DoxResponse(req.method == 'GET' ? '<a href="$html">Temporary Redirect</a>.\n\n' : null)
      .statusCode(307)
      .contentType(ContentType.html)
      .header('Location', url);
}

/// The error of a request as the activityLogger and panicRecover middlewares want it, once the route is done.
Object? _log(RequestEvent e, Object? err, StackTrace? stack) {
  final Object? error = err is Error && e.state.recovers
      ? recoverPanic(err, stack ?? err.stackTrace ?? StackTrace.current)
      : err;
  if (e.state.logs) logRequest(e, error);
  return error;
}

/// ErrorHandler: the response of a route that is done, with the error [err] (if any) written as JSON when nothing
/// is written yet.
DoxResponse _done(RequestEvent e, Object? err, [StackTrace? stack]) {
  final Object? error = _log(e, err, stack);
  if (error != null && !e.written()) writeApiError(e, error);
  return e.response.toDox();
}

/// A middleware of PocketBase that works before the route ([BeforeHandler]), run by Dox.
class _Stage implements IDoxMiddleware {
  _Stage(this.handler);

  final BeforeHandler<RequestEvent> handler;

  @override
  dynamic handle(IDoxRequest req) {
    final DoxRequest r = req as DoxRequest;
    final RequestEvent event = r.boundValues[DoxRoutes._eventKey]! as RequestEvent;
    try {
      final FutureOr<bool> go = handler.before(event);
      if (go is Future<bool>) {
        return go.then(
          (bool ok) => ok ? r : _done(event, null),
          onError: (Object err, StackTrace stack) => _done(event, err, stack),
        );
      }
      return go ? r : _done(event, null);
    } catch (err, stack) {
      return _done(event, err, stack);
    }
  }
}

/// The first middleware of a route, see [DoxRoutes._begin].
class _Begin implements IDoxMiddleware {
  _Begin(this.routes, this.entry);

  final DoxRoutes routes;
  final _Entry entry;

  @override
  dynamic handle(IDoxRequest req) => routes._begin(entry, req as DoxRequest);
}

void writeApiError(RequestEvent e, Object err) {
  final ApiError api = toApiError(err);
  e.response.header().setIfEmpty('Content-Type', 'application/json');
  // (as a map, because Dox hides the text of a payload that is an Exception)
  e.response.send(api.status, e.request.method == 'HEAD' ? null : api.toJson());
}
