// Dart only: WebSocket routes, with the API of the Fanom2813 fork of PocketBun (src/apis/websocket.ts).
//
// Dox checks the request and speaks the protocol, here are the rooms, the accounts and the named events. A
// connection belongs to one isolate. A message for more than one connection also goes to the isolates that have
// connections, over a port of their own.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dox_core/dox_core.dart' show Dox, IsolateBus;
import 'package:dox_http_native/dox_http_native.dart' show NativeWebSocket;
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/event_request.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/tools/router/router.dart';
import 'package:pocketdox/src/tools/security/security.dart';

/// The largest message that a client can send.
const int _maxMessageSize = 64 << 10;

/// How many messages of one client wait while its handler is busy.
const int _maxQueue = 8;

/// What a WebSocket route does. The handlers of one connection run one after the other.
class SocketRoute {
  const SocketRoute({this.upgrade, this.open, this.message, this.events, this.close});

  /// Runs before the connection is accepted. The result is [SocketClient.data]. To refuse the connection,
  /// write a response or throw an ApiError.
  final FutureOr<Object?> Function(RequestEvent e)? upgrade;
  final FutureOr<void> Function(SocketClient ws)? open;

  /// Gets a String or a Uint8List.
  final FutureOr<void> Function(SocketClient ws, Object frame)? message;

  /// The handlers of named events. With them a text message has to be `["name", data]`.
  final Map<String, FutureOr<void> Function(SocketClient ws, Object? data)>? events;
  final FutureOr<void> Function(SocketClient ws, int code, String reason)? close;
}

/// Who gets a message. Every selector gives a new destination.
class SocketDestination {
  const SocketDestination._(this._hub, this._to);

  final SocketHub _hub;
  final _Selection _to;

  SocketDestination _with({
    bool? local,
    String? endpoint,
    List<String>? topics,
    List<String>? without,
    String? socket,
  }) => SocketDestination._(
    _hub,
    _Selection(
      local: local ?? _to.local,
      endpoint: endpoint ?? _to.endpoint,
      topics: topics ?? _to.topics,
      without: without == null ? _to.without : <String>[..._to.without, ...without],
      socket: socket ?? _to.socket,
      sender: _to.sender,
    ),
  );

  /// Only the connections of this isolate.
  SocketDestination get local => _with(local: true);

  /// The connections of one route, by its pattern.
  SocketDestination of(String path) => _with(endpoint: 'n:$path');

  /// The connections in the [room].
  SocketDestination to(String room) => toRooms(<String>[room]);

  /// The connections that are in at least one of the [rooms].
  SocketDestination toRooms(List<String> rooms) => _with(topics: <String>[for (final String r in rooms) 'r:$r']);

  /// One connection.
  SocketDestination toSocket(String id) => _with(socket: id);

  /// All connections of an account.
  SocketDestination toUser(String id, [String collection = 'users']) => toUsers(<String>[id], collection);

  SocketDestination toUsers(List<String> ids, [String collection = 'users']) {
    final String c = _hub._collectionId(collection);
    return _with(topics: <String>[for (final String id in ids) 'u:$c:$id']);
  }

  /// Leaves the connections in the [room] out.
  SocketDestination except(String room) => _with(without: <String>['r:$room']);

  /// Leaves the connections of an account out.
  SocketDestination exceptUser(String id, [String collection = 'users']) =>
      _with(without: <String>['u:${_hub._collectionId(collection)}:$id']);

  /// Sends a String, or a list of bytes.
  void send(Object frame) => _hub._publish(_to, frame);

  /// Sends a named event: the text `["event", data]`.
  void emit(String event, [Object? data]) => send(jsonEncode(<Object?>[event, data]));
}

class _Selection {
  const _Selection({
    this.local = false,
    this.endpoint,
    this.topics,
    this.without = const <String>[],
    this.socket,
    this.sender,
  });

  final bool local;
  final String? endpoint;

  /// Rooms (`r:name`) and accounts (`u:collection:id`). Null is everybody.
  final List<String>? topics;
  final List<String> without;
  final String? socket;

  /// The connection that sends, which does not get its own message.
  final String? sender;
}

/// An open connection.
class SocketClient {
  SocketClient._(this._hub, this.route, this._endpoint, this._socket, this._auth, this._expires, this.remoteAddress, this.data);

  final SocketHub _hub;
  final SocketRoute route;
  final String _endpoint;
  final WebSocket _socket;
  final Record? _auth;
  final DateTime? _expires;

  final String id = randomString(24);
  final String remoteAddress;

  /// What [SocketRoute.upgrade] gave.
  Object? data;

  late final String _tokenKey = _auth?.tokenKey() ?? '';

  /// The account of the connection, or empty.
  late final String userId = _auth?.id ?? '';
  late final String collection = _auth?.collection().name ?? '';
  late final String collectionId = _auth?.collection().id ?? '';

  final Set<String> _topics = <String>{};
  List<Object>? _queue;
  bool _busy = false, _closed = false;

  SocketDestination get _all => SocketDestination._(_hub, _Selection(sender: id));

  /// Everybody but this connection.
  SocketDestination get broadcast => _all;

  SocketDestination get local => _all.local;
  SocketDestination of(String path) => _all.of(path);
  SocketDestination to(String room) => _all.to(room);
  SocketDestination toRooms(List<String> rooms) => _all.toRooms(rooms);
  SocketDestination toSocket(String id) => _all.toSocket(id);
  SocketDestination toUser(String id, [String collection = 'users']) => _all.toUser(id, collection);
  SocketDestination toUsers(List<String> ids, [String collection = 'users']) => _all.toUsers(ids, collection);
  SocketDestination except(String room) => _all.except(room);
  SocketDestination exceptUser(String id, [String collection = 'users']) => _all.exceptUser(id, collection);

  /// Sends a String, or a list of bytes, to this connection. A client that does not read is closed.
  void send(Object frame) => _socket.add(frame);

  /// Sends a named event to this connection.
  void emit(String event, [Object? data]) => send(jsonEncode(<Object?>[event, data]));

  void join(String room) => _hub._join(this, 'r:$room');

  void leave(String room) => _hub._leave(this, 'r:$room');

  void leaveAll() {
    for (final String t in _topics.where((String t) => t.startsWith('r:')).toList()) {
      _hub._leave(this, t);
    }
  }

  bool inRoom(String room) => _topics.contains('r:$room');

  /// Closes the connection. (Dox can not send the codes 1012 to 1014, they go out as 1001, "going away".)
  void close([int? code, String? reason]) =>
      unawaited(_socket.close(code != null && code >= 1012 && code <= 1014 ? 1001 : code, reason));

  // ---- the handlers

  void _start() {
    _socket.listen(
      (Object? frame) => _onFrame(frame!),
      onError: (Object _) {},
      onDone: () => _end(_socket.closeCode ?? 1006, _socket.closeReason ?? ''),
    );
    _run(() => route.open?.call(this));
  }

  void _onFrame(Object frame) {
    if (_closed) return;
    if (!_busy) return _dispatch(frame);
    final List<Object> queue = _queue ??= <Object>[];
    queue.length >= _maxQueue ? close(1013, 'Handler busy') : queue.add(frame);
  }

  void _dispatch(Object frame) {
    if (_isExpired) return close(1008, 'Session expired');
    final Map<String, FutureOr<void> Function(SocketClient ws, Object? data)>? events = route.events;
    if (events == null || frame is! String) {
      return _run(() => route.message?.call(this, frame));
    }
    final Object? packet;
    try {
      packet = jsonDecode(frame);
    } on FormatException {
      return close(1007, 'Invalid JSON');
    }
    final FutureOr<void> Function(SocketClient ws, Object? data)? handler =
        packet is List<Object?> && packet.isNotEmpty ? events[packet[0]] : null;
    if (handler == null) return close(1008, 'Unknown event');
    _run(() => handler(this, (packet as List<Object?>).elementAtOrNull(1)));
  }

  void _run(FutureOr<void> Function() handler) {
    final FutureOr<void> r;
    try {
      r = handler();
    } catch (e) {
      return _fail(e);
    }
    if (r is! Future<void>) return;
    _busy = true;
    r.then((_) {
      _busy = false;
      while (!_busy && !_closed && (_queue?.isNotEmpty ?? false)) {
        _dispatch(_queue!.removeAt(0));
      }
    }, onError: _fail);
  }

  void _fail(Object error) {
    _busy = false;
    _hub._app.logger().error('WebSocket handler failed', <Object?>['route', _endpoint.substring(2), 'error', '$error']);
    if (_hub._app.isDev()) stderr.writeln('WebSocket handler failed: $error');
    if (!_closed) close(1011, 'Handler failed');
  }

  bool get _isExpired => _expires != null && !_expires.isAfter(DateTime.now());

  void _end(int code, String reason) {
    if (_closed) return;
    _closed = true;
    _queue = null;
    _hub._remove(this);
    _run(() => route.close?.call(this, code, reason));
  }
}

final Expando<SocketHub> _hubs = Expando<SocketHub>();

/// The connections of this isolate, and the way to the ones of the others.
class SocketHub {
  SocketHub._(this._app);

  /// The hub of [app].
  factory SocketHub.of(App app) => _hubs[app.subscriptionsBroker()] ??= SocketHub._(app);

  final App _app;
  final int _me = Dox().isolateId;

  /// The websites that can connect, see `ServeConfig.allowedOrigins`.
  List<String> allowedOrigins = const <String>[];

  /// The open connections of this isolate by their id.
  final Map<String, SocketClient> clients = <String, SocketClient>{};
  final Map<String, Set<SocketClient>> _topics = <String, Set<SocketClient>>{};
  Timer? _expiry;

  /// Everybody.
  late final SocketDestination io = SocketDestination._(this, const _Selection());

  /// Everybody but the connection with this [id].
  SocketDestination from(String id) => SocketDestination._(this, _Selection(sender: id));

  ReceivePort? _inbox;
  final Map<int, SendPort> _others = <int, SendPort>{};

  /// The other isolates that have connections.
  final Set<int> _active = <int>{};

  // ---- the other isolates

  /// Joins the other isolates of the server, if there are any.
  void start() {
    if (_inbox != null || Dox().isolateCount < 2) return;
    _inbox = ReceivePort()..listen((Object? m) => _onMessage(m! as List<Object?>));
    final List<Object?> hello = <Object?>['hello', _me, _inbox!.sendPort];
    IsolateBus.instance.on('pb:websocket').listen((Object? m) {
      _onMessage(m! as List<Object?>);
      // the new one does not know this isolate yet
      final SendPort port = (m as List<Object?>)[2]! as SendPort;
      port.send(hello);
      if (clients.isNotEmpty) port.send(<Object?>['active', _me, true]);
    });
    IsolateBus.instance.publish('pb:websocket', hello);
  }

  void stop() {
    _inbox?.close();
    _inbox = null;
    _others.clear();
    _active.clear();
    _expiry?.cancel();
  }

  void _tell(List<Object?> message, [Iterable<int>? to]) {
    for (final int id in to ?? _others.keys) {
      _others[id]?.send(message);
    }
  }

  void _onMessage(List<Object?> m) {
    switch (m[0]) {
      case 'hello':
        _others[m[1]! as int] = m[2]! as SendPort;
        _active.remove(m[1]);
      case 'active':
        (m[2]! as bool) ? _active.add(m[1]! as int) : _active.remove(m[1]);
      case 'send':
        _deliver(m[1]! as _Selection, m[2]! as Uint8List, isText: m[3]! as bool);
      case 'revoke':
        _revoke(m[1]! as String, m[2] as String?, m[3] as String?);
    }
  }

  // ---- connections

  void _add(SocketClient ws) {
    clients[ws.id] = ws;
    _join(ws, ws._endpoint);
    if (ws.userId != '') _join(ws, 'u:${ws.collectionId}:${ws.userId}');
    if (clients.length == 1) _tell(<Object?>['active', _me, true]);
    if (ws._expires != null) {
      _expiry ??= Timer.periodic(const Duration(seconds: 1), (_) {
        for (final SocketClient c in clients.values) {
          if (c._isExpired) c.close(1008, 'Session expired');
        }
      });
    }
  }

  void _remove(SocketClient ws) {
    clients.remove(ws.id);
    for (final String t in ws._topics.toList()) {
      _leave(ws, t);
    }
    if (clients.isNotEmpty) return;
    _tell(<Object?>['active', _me, false]);
    _expiry?.cancel();
    _expiry = null;
  }

  void _join(SocketClient ws, String topic) {
    if (!ws._closed && ws._topics.add(topic)) (_topics[topic] ??= <SocketClient>{}).add(ws);
  }

  void _leave(SocketClient ws, String topic) {
    if (!ws._topics.remove(topic)) return;
    final Set<SocketClient>? all = _topics[topic]?..remove(ws);
    if (all != null && all.isEmpty) _topics.remove(topic);
  }

  /// Closes the connections of [routes], whose handlers go away.
  void closeRoutes(Set<SocketRoute> routes) {
    for (final SocketClient ws in clients.values.toList()) {
      if (!routes.contains(ws.route)) continue;
      ws
        ..close(1012, 'Service restart')
        .._end(1012, 'Service restart');
    }
  }

  // ---- messages

  String _collectionId(String nameOrId) => _app.findCachedCollectionByNameOrId(nameOrId).id;

  void _publish(_Selection to, Object frame) {
    final bool isText = frame is String;
    // (one copy for all connections)
    final Uint8List bytes = switch (frame) {
      final String s => utf8.encode(s),
      final Uint8List b => b,
      final List<int> l => Uint8List.fromList(l),
      _ => throw ArgumentError.value(frame, 'frame', 'must be a String or a list of bytes'),
    };
    _deliver(to, bytes, isText: isText);
    if (!to.local && _active.isNotEmpty) _tell(<Object?>['send', to, bytes, isText], _active);
  }

  void _deliver(_Selection to, Uint8List bytes, {required bool isText}) {
    final List<String>? topics = to.topics;
    final Iterable<SocketClient> found;
    if (to.socket != null) {
      found = <SocketClient>[?clients[to.socket]];
    } else if (topics == null) {
      found = to.endpoint == null ? clients.values : _topics[to.endpoint] ?? const <SocketClient>[];
    } else if (topics.length == 1) {
      found = _topics[topics[0]] ?? const <SocketClient>[];
    } else {
      found = <SocketClient>{for (final String t in topics) ...?_topics[t]};
    }
    for (final SocketClient ws in found) {
      if (ws.id == to.sender || (to.endpoint != null && to.endpoint != ws._endpoint)) continue;
      if (to.without.isNotEmpty && to.without.any(ws._topics.contains)) continue;
      isText ? ws._socket.addUtf8Text(bytes) : ws._socket.add(bytes);
    }
  }

  // ---- accounts

  /// Closes the connections of an auth collection, or of one account, whose token key is not [tokenKey].
  void revoke(String collectionId, [String? id, String? tokenKey]) {
    _revoke(collectionId, id, tokenKey);
    if (_active.isNotEmpty) _tell(<Object?>['revoke', collectionId, id, tokenKey], _active);
  }

  void _revoke(String collectionId, String? id, String? tokenKey) {
    final Iterable<SocketClient> found = id == null
        ? clients.values.where((SocketClient ws) => ws.collectionId == collectionId)
        : _topics['u:$collectionId:$id'] ?? const <SocketClient>[];
    for (final SocketClient ws in found) {
      if (tokenKey == null || ws._tokenKey != tokenKey) ws.close(1008, 'Session revoked');
    }
  }

  /// Whether there are connections, here or in another isolate.
  bool get hasClients => clients.isNotEmpty || _active.isNotEmpty;

  // ---- new connections

  bool _isAllowed(HttpRequest req) {
    final String? origin = req.headers.value('origin');
    if (origin == null || allowedOrigins.contains('*') || allowedOrigins.contains(origin)) return true;
    // (the port of a proxy in front of the server is not known here, so the scheme does not count)
    return Uri.tryParse(origin)?.authority == req.headers.value(HttpHeaders.hostHeader);
  }

  /// Whether [e] can become a WebSocket. If not, the answer is written.
  bool canAccept(RequestEvent e) {
    final HttpRequest req = e.request.httpRequest;
    if (!NativeWebSocket.isUpgradeRequest(req)) {
      e.response.header().set('Upgrade', 'websocket');
      e.noContent(426);
    } else if (!_isAllowed(req)) {
      e.noContent(403);
    } else {
      return true;
    }
    return false;
  }

  /// Accepts the WebSocket of [e], after [canAccept].
  static Future<WebSocket> accept(RequestEvent e) async {
    e.response.hijack(101);
    return (await NativeWebSocket.upgrade(e.request.httpRequest, maxMessageSize: _maxMessageSize))
      // (finds clients that are gone without a word)
      ..pingInterval = const Duration(seconds: 60);
  }

  Future<void> _upgrade(RequestEvent e, SocketRoute route, String path) async {
    if (!canAccept(e)) return;
    final Object? data = await route.upgrade?.call(e);
    if (e.response.written()) return;

    DateTime? expires;
    final String token = e.requestHeader('authorization').replaceFirst(RegExp('^Bearer ', caseSensitive: false), '');
    if (e.auth != null && token != '') {
      if (parseUnverifiedJWT(token)['exp'] case final num seconds) {
        expires = DateTime.fromMillisecondsSinceEpoch(seconds.toInt() * 1000);
      }
    }
    final String ip = e.realIP();
    final WebSocket socket = await accept(e);
    final SocketClient ws = SocketClient._(this, route, 'n:$path', socket, e.auth, expires, ip, data);
    _add(ws);
    ws._start();
  }
}

extension WebSocketRouter on RouterGroup<RequestEvent> {
  /// Adds a WebSocket route. The middlewares run before the connection is accepted.
  ///
  /// ```dart
  /// e.router.ws('/ws/chat', SocketRoute(
  ///   open: (ws) => ws.join('chat'),
  ///   events: {'chat': (ws, text) => ws.to('chat').emit('chat', text)},
  /// ), [requireAuth()]);
  /// ```
  Route<RequestEvent> ws(
    String path,
    SocketRoute route, [
    List<Handler<RequestEvent>> middlewares = const <Handler<RequestEvent>>[],
  ]) => get(path, (RequestEvent e) => SocketHub.of(e.app)._upgrade(e, route, path))..bind(middlewares);
}

extension WebSocketApp on BaseApp {
  /// The WebSocket connections of all isolates.
  SocketDestination ws() => SocketHub.of(this).io;
}
