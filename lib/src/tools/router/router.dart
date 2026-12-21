// Ported from: tools/router/router.go
// Ported from: tools/router/group.go
// Ported from: tools/router/route.go
//
// The route tree with its groups and middlewares. [compile] flattens it, and lib/src/http/dox_routes.dart
// gives the result to the router of Dox, which does the matching and runs the [BeforeHandler] middlewares.
import 'dart:async';

import '../../core/errors.dart';
import '../hook/hook.dart';
import 'error.dart';

export '../hook/hook.dart';
export 'error.dart';
export 'event.dart';

/// Dart only: a middleware that works before the route and never after it. It answers with a [bool]: true goes on to
/// the next middleware, false means that it answered itself (a redirect, a 204). It throws to fail the request.
///
/// Dox runs these as its own middleware, in a plain list in front of the controller, which stays free of Futures
/// (see lib/src/http/dox_routes.dart). A middleware that has to wait for the rest of the chain (eg. to change its
/// answer) is a plain [Handler] with `e.next()`. [func] makes this one work in such a chain too.
class BeforeHandler<T extends Event> extends Handler<T> {
  BeforeHandler({super.id, super.priority, required this.before}) : super(func: _viaNext<T>(before));

  final FutureOr<bool> Function(T e) before;

  static FutureOr<void> Function(T) _viaNext<T extends Event>(FutureOr<bool> Function(T) before) => (T e) {
    final FutureOr<bool> go = before(e);
    if (go is Future<bool>) return go.then((bool ok) => ok ? e.next() : null);
    return go ? e.next() : null;
  };
}

/// A route with the middlewares of all its groups, in the order they run.
class CompiledRoute<T extends Event> {
  CompiledRoute(this.method, this.pattern, this.hook, this.action, {this.isBuiltIn = false});

  /// The HTTP method, empty for any method.
  final String method;

  /// The host (optional) and the path, as in Go's http.ServeMux: "/a/{id}/{rest...}".
  final String pattern;

  final Hook<T> hook;
  final FutureOr<void> Function(T e) action;

  /// Whether the action and all the middlewares are the ones of PocketDox.
  final bool isBuiltIn;

  FutureOr<void> run(T event) {
    if (!isBuiltIn) event.beforeCustomCode();
    return hook.trigger(event, action);
  }
}

/// Router defines the root of a route tree with support for routing sub-groups,
/// middlewares and other common utils.
///
/// Example:
///
///	`r := Router<MyEvent>()`
///
///	// middlewares
///	r.bindFunc(m1)
///
///	// routes
///	r.get("/test", handler1)
///
///	// sub-routers/groups
///	api := r.group("/api")
///	api.get("/admins", handler2)
class Router<T extends Event> extends RouterGroup<T> {
  final Set<Object> _builtIn = Set<Object>.identity();

  /// Marks everything that is registered now as a part of PocketDox. What comes later is custom code.
  void markBuiltIn() {
    void mark(_RouteItem<T> item) {
      _builtIn
        ..add(item)
        ..addAll(item.middlewares);
      if (item is RouterGroup<T>) item._children.forEach(mark);
    }

    mark(this);
  }

  /// Returns all routes with their middlewares.
  List<CompiledRoute<T>> compile() {
    // Note that the not found handler of the server cannot run the group middlewares,
    // so a custom "catch-all" route is needed.
    final Route<T>? fallback = hasRoute('', '/') ? null : route('', '/', (T e) => throw newNotFoundError());

    final List<CompiledRoute<T>> out = <CompiledRoute<T>>[];
    _compile(this, <RouterGroup<T>>[], out);
    // (the routes can change and be compiled again, see plugins/jsvm)
    if (fallback != null) remove(fallback);

    final Set<String> seen = <String>{};
    for (final CompiledRoute<T> r in out) {
      if (!seen.add('${r.method} ${_normalize(r.pattern)}')) {
        throw AppError('pattern "${_join(r.method, r.pattern)}" conflicts with another registered route');
      }
    }
    return out;
  }

  void _compile(RouterGroup<T> group, List<RouterGroup<T>> parents, List<CompiledRoute<T>> out) {
    for (final _RouteItem<T> child in group._children) {
      if (child is RouterGroup<T>) {
        _compile(child, <RouterGroup<T>>[...parents, group], out);
        continue;
      }
      final Route<T> v = child as Route<T>;
      final Hook<T> routeHook = Hook<T>()..isInternal = true;

      // add parent groups middlewares
      for (final RouterGroup<T> p in parents) {
        for (final Handler<T> h in p.middlewares) {
          if (!p._excluded.contains(h.id) && !group._excluded.contains(h.id) && !v._excluded.contains(h.id)) {
            routeHook.bind(h);
          }
        }
      }

      // add current groups middlewares
      for (final Handler<T> h in group.middlewares) {
        if (!group._excluded.contains(h.id) && !v._excluded.contains(h.id)) routeHook.bind(h);
      }

      // add current route middlewares
      for (final Handler<T> h in v.middlewares) {
        if (!v._excluded.contains(h.id)) routeHook.bind(h);
      }

      out.add(
        CompiledRoute<T>(
          v.method,
          _pattern(v, group, parents),
          routeHook,
          v.action,
          isBuiltIn: _builtIn.contains(v) && routeHook.handlers.every(_builtIn.contains),
        ),
      );
    }
  }
}

String _pattern<T extends Event>(Route<T> route, RouterGroup<T> group, List<RouterGroup<T>> parents) =>
    '${parents.map((RouterGroup<T> p) => p.prefix).join()}${group.prefix}${route.path}';

String _join(String method, String pattern) => method == '' ? pattern : '$method $pattern';

final RegExp _placeholder = RegExp(r'\{[^}]*?(\.\.\.)?\}');

/// The pattern without the names of its placeholders.
String _normalize(String pattern) =>
    _stripWildcard(pattern).replaceAllMapped(_placeholder, (Match m) => m[0] == r'{$}' ? r'{$}' : '{${m[1] ?? ''}}');

final RegExp _wildcardPlaceholderRegex = RegExp(r'/\{.+\.\.\.\}$');

/// "remove" all trailing wildcard placeholder, aka. "/abc/{test...}" becomes "/abc/".
String _stripWildcard(String pattern) => pattern.replaceFirst(_wildcardPlaceholderRegex, '/');

/// A [Route] or a [RouterGroup].
sealed class _RouteItem<T extends Event> {
  final Set<String> _excluded = <String>{};

  List<Handler<T>> middlewares = <Handler<T>>[];

  void _bind(List<Handler<T>> handlers) {
    middlewares.addAll(handlers);
    // unmark the newly added middlewares in case they were previously "excluded"
    for (final Handler<T> m in handlers) {
      if (m.id != '') _excluded.remove(m.id);
    }
  }

  void _unbind(List<String> middlewareIds) {
    for (final String id in middlewareIds) {
      if (id == '') continue;
      middlewares.removeWhere((Handler<T> m) => m.id == id);
      _excluded.add(id);
    }
  }
}

/// RouterGroup represents a collection of routes and other sub groups
/// that share common pattern prefix and middlewares.
///
/// (note: the struct is named RouterGroup instead of Group so that it can
/// be embedded in the Router without conflicting with the Group method)
class RouterGroup<T extends Event> extends _RouteItem<T> {
  final List<_RouteItem<T>> _children = <_RouteItem<T>>[];

  String prefix = '';

  /// Group creates and register a new child Group into the current one
  /// with the specified prefix.
  ///
  /// The prefix follows the standard Go net/http ServeMux pattern format ("[HOST]/[PATH]")
  /// and will be concatenated recursively into the final route path, meaning that
  /// only the root level group could have HOST as part of the prefix.
  ///
  /// Returns the newly created group to allow chaining and registering
  /// sub-routes and group specific middlewares.
  RouterGroup<T> group(String prefix) {
    final RouterGroup<T> newGroup = RouterGroup<T>()..prefix = prefix;
    _children.add(newGroup);
    return newGroup;
  }

  /// BindFunc registers a middleware function to the current group.
  ///
  /// The registered middleware functions are "anonymous" and with default priority,
  /// aka. executes in the order they were registered.
  ///
  /// If you need to specify a named middleware (ex. so that it can be removed)
  /// or middleware with custom exec prirority, use [bind] method.
  RouterGroup<T> bindFunc(FutureOr<void> Function(T e) fn) {
    middlewares.add(Handler<T>(func: fn));
    return this;
  }

  /// Bind registers one or multiple middleware handlers to the current group.
  RouterGroup<T> bind(List<Handler<T>> middlewares) {
    _bind(middlewares);
    return this;
  }

  /// Unbind removes one or more middlewares with the specified id(s)
  /// from the current group and its children (if any).
  ///
  /// Anonymous middlewares are not removable, aka. this method does nothing
  /// if the middleware id is an empty string.
  RouterGroup<T> unbind(List<String> middlewareIds) {
    _unbind(middlewareIds);
    // remove from the group children
    for (final _RouteItem<T> child in _children) {
      switch (child) {
        case RouterGroup<T>():
          child.unbind(middlewareIds);
        case Route<T>():
          child.unbind(middlewareIds);
      }
    }
    return this;
  }

  /// Route registers a single route into the current group.
  ///
  /// Note that the final route path will be the concatenation of all parent groups prefixes + the route path.
  /// The path follows the standard Go net/http ServeMux format ("[HOST]/[PATH]"),
  /// meaning that only a top level group route could have HOST as part of the prefix.
  ///
  /// Returns the newly created route to allow attaching route-only middlewares.
  Route<T> route(String method, String path, FutureOr<void> Function(T e) action) {
    final Route<T> route = Route<T>(method, path, action);
    _children.add(route);
    return route;
  }

  /// Any is a shorthand for [route] with "" as route method (aka. matches any method).
  Route<T> any(String path, FutureOr<void> Function(T e) action) => route('', path, action);

  /// GET is a shorthand for [route] with GET as route method.
  Route<T> get(String path, FutureOr<void> Function(T e) action) => route('GET', path, action);

  /// SEARCH is a shorthand for [route] with SEARCH as route method.
  Route<T> search(String path, FutureOr<void> Function(T e) action) => route('SEARCH', path, action);

  /// POST is a shorthand for [route] with POST as route method.
  Route<T> post(String path, FutureOr<void> Function(T e) action) => route('POST', path, action);

  /// DELETE is a shorthand for [route] with DELETE as route method.
  Route<T> delete(String path, FutureOr<void> Function(T e) action) => route('DELETE', path, action);

  /// PATCH is a shorthand for [route] with PATCH as route method.
  Route<T> patch(String path, FutureOr<void> Function(T e) action) => route('PATCH', path, action);

  /// PUT is a shorthand for [route] with PUT as route method.
  Route<T> put(String path, FutureOr<void> Function(T e) action) => route('PUT', path, action);

  /// HEAD is a shorthand for [route] with HEAD as route method.
  Route<T> head(String path, FutureOr<void> Function(T e) action) => route('HEAD', path, action);

  /// OPTIONS is a shorthand for [route] with OPTIONS as route method.
  Route<T> options(String path, FutureOr<void> Function(T e) action) => route('OPTIONS', path, action);

  /// Dart only: takes a route of this group off again.
  void remove(Route<T> route) => _children.remove(route);

  /// HasRoute checks whether the specified route pattern (method + path)
  /// is registered in the current group or its children.
  ///
  /// This could be useful to conditionally register and checks for routes
  /// in order prevent an error on duplicated routes.
  ///
  /// Note that routes with anonymous and named wildcard placeholder are treated as equal,
  /// aka. "GET /abc/" is considered the same as "GET /abc/{something...}".
  bool hasRoute(String method, String path) =>
      _hasRoute(_stripWildcard(_join(method.toUpperCase(), path)), <RouterGroup<T>>[]);

  bool _hasRoute(String pattern, List<RouterGroup<T>> parents) {
    for (final _RouteItem<T> child in _children) {
      switch (child) {
        case RouterGroup<T>():
          if (child._hasRoute(pattern, <RouterGroup<T>>[...parents, this])) return true;
        case Route<T>():
          if (_stripWildcard(_join(child.method, _pattern(child, this, parents))) == pattern) return true;
      }
    }
    return false;
  }
}

class Route<T extends Event> extends _RouteItem<T> {
  Route(String method, this.path, this.action) : method = method.toUpperCase();

  final FutureOr<void> Function(T e) action;
  final String method;
  final String path;

  /// BindFunc registers a middleware function to the current route.
  ///
  /// The registered middleware functions are "anonymous" and with default priority,
  /// aka. executes in the order they were registered.
  ///
  /// If you need to specify a named middleware (ex. so that it can be removed)
  /// or middleware with custom exec prirority, use the [bind] method.
  Route<T> bindFunc(FutureOr<void> Function(T e) fn) {
    middlewares.add(Handler<T>(func: fn));
    return this;
  }

  /// Bind registers one or multiple middleware handlers to the current route.
  Route<T> bind(List<Handler<T>> middlewares) {
    _bind(middlewares);
    return this;
  }

  /// Unbind removes one or more middlewares with the specified id(s) from the current route.
  ///
  /// It also adds the removed middleware ids to an exclude list so that they could be skipped from
  /// the execution chain in case the middleware is registered in a parent group.
  ///
  /// Anonymous middlewares are considered non-removable, aka. this method
  /// does nothing if the middleware id is an empty string.
  Route<T> unbind(List<String> middlewareIds) {
    _unbind(middlewareIds);
    return this;
  }
}
