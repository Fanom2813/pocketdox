// Ported from: apis/realtime.go (the changes of the records are in lib/app/services/realtime_events.service.dart)
//
// Differences: a change of a record looks only at the clients that subscribe to it, clients with the same
// login and the same subscription share one check and one message, and the clients of the other isolates are
// part of it (see realtime_hub.service.dart).
//
// /api/realtime/ws is not in PocketBase: the same clients, rules and hooks over a WebSocket. See docs/websockets.md.
import 'dart:async';
import 'dart:convert';
import 'dart:io' show WebSocket;

import 'package:pocketdox/app/http/middleware/auth.middleware.dart' show trimBearer;
import 'package:pocketdox/app/http/middleware/default.middleware.dart' show isSuperuserIPAllowed;
import 'package:pocketdox/app/http/middleware/rate_limit.middleware.dart' show checkPathRateLimit;
import 'package:pocketdox/app/services/realtime_events.service.dart';
import 'package:pocketdox/app/services/realtime_hub.service.dart';
import 'package:pocketdox/app/services/record_helpers.service.dart';
import 'package:pocketdox/app/services/websocket.service.dart' show SocketHub;
import 'package:pocketdox/src/core/errors.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/core/json_load.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/core/record_query.dart';
import 'package:pocketdox/src/core/record_tokens.dart' show tokenTypeAuth;
import 'package:pocketdox/src/tools/router/router.dart' show ApiError, toApiError;
import 'package:pocketdox/src/tools/subscriptions/subscriptions.dart';
import 'package:pocketdox/src/tools/types/json_raw.dart';
import 'package:pocketdox/src/tools/validation/validation.dart' as validation;

export 'package:pocketdox/app/services/realtime_hub.service.dart' show realtimeClientAuthKey;

/// /api/realtime
abstract final class RealtimeController {
  static Future<void> connect(RequestEvent e) {
    e.response.header()
      ..set('Content-Type', 'text/event-stream')
      ..set('Cache-Control', 'no-store')
      // https://ganigeorgiev.com/pocketbase/discussions/480#discussioncomment-3657640
      // https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_buffering
      ..set('X-Accel-Buffering', 'no');
    return _open(e, _Connection.new);
  }

  /// The same over a WebSocket, where the client can also send its subscriptions.
  static Future<void> connectSocket(RequestEvent e) async {
    if (SocketHub.of(e.app).canAccept(e)) await _open(e, _SocketConnection.new);
  }

  static Future<void> _open(RequestEvent e, _Connection Function(RealtimeConnectRequestEvent) connection) async {
    final RealtimeHub hub = RealtimeHub.of(e.app);
    final RealtimeConnectRequestEvent connectEvent = RealtimeConnectRequestEvent(e)
      ..idleTimeout = const Duration(minutes: 5)
      ..maxTimeout = const Duration(minutes: 30)
      ..client = hub.newClient();

    // could be used as an optional cross-reference check in other API endpoints
    connectEvent.client.set(realtimeClientIPKey, e.realIP());

    await e.app.onRealtimeConnectRequest().trigger(connectEvent, (RealtimeConnectRequestEvent ce) async {
      // register new subscription client
      hub.register(ce.client);
      try {
        await connection(ce).run();
      } finally {
        hub.unregister(ce.client);
      }
    });
  }

  /// note: in case of reconnect, clients will have to resubmit all subscriptions again
  static Future<void> subscribe(RequestEvent e) async {
    final String clientId;
    final List<String> subscriptions;
    try {
      final JsonObject body = JsonObject(e.bindBody());
      clientId = body.string('clientId', '');
      subscriptions = body.strings('subscriptions', const <String>[]);
      await validation.validateAll(<validation.Field>[
        validation.Field('clientId', clientId, <validation.Rule>[validation.required, const validation.Length(1, 255)]),
        validation.Field('subscriptions', subscriptions, _subscriptionRules),
      ]);
    } on Exception catch (err) {
      throw e.badRequestError('', err);
    }

    // find subscription client
    final Client client;
    try {
      client = await RealtimeHub.of(e.app).clientById(clientId);
    } on Exception catch (err) {
      throw e.notFoundError('Missing or invalid client id.', err);
    }
    await _subscribe(e, client, subscriptions);
  }

  static const List<validation.Rule> _subscriptionRules = <validation.Rule>[
    validation.Length(0, 1000),
    validation.Each(<validation.Rule>[validation.Length(0, 2500)]),
  ];

  static Future<void> _subscribe(RequestEvent e, Client client, List<String> subscriptions) async {
    // for now allow only guest->auth upgrades and any other auth change is forbidden
    final Record? clientAuth = realtimeAuthOf(client);
    if (clientAuth != null && !isSameAuth(clientAuth, e.auth)) {
      throw e.forbiddenError("The current and the previous request authorization don't match.");
    }

    final RealtimeSubscribeRequestEvent event = RealtimeSubscribeRequestEvent(e)
      ..client = client
      ..subscriptions = subscriptions;
    await e.app.onRealtimeSubscribeRequest().trigger(event, (RealtimeSubscribeRequestEvent e) {
      e.client
        // update auth state
        ..set(realtimeClientAuthKey, e.auth)
        // unsubscribe from any previous existing subscriptions
        ..unsubscribe()
        // subscribe to the new subscriptions
        ..subscribe(e.subscriptions);

      e.app.logger().debug('Realtime subscriptions updated', <Object?>[
        'clientId',
        e.client.id(),
        'subscriptions',
        e.subscriptions,
      ]);
      return execAfterSuccessTx(e.app, () => e.noContent(204));
    });
  }
}

/// RealtimeClientIPKey is the name of the realtime client store key
/// that holds the IP of the client that initiliazed the realtime connection.
const String realtimeClientIPKey = 'pbRealtimeClientIP';

/// A client that reads this much slower than its messages come is disconnected.
const int _maxWaitingMessages = 1000;

/// The same for the size of the messages that wait. (One larger message can always be sent.)
const int _maxWaitingBytes = 16 << 20;

/// The messages of one connection, in order.
class _Connection {
  _Connection(this._ce);

  final RealtimeConnectRequestEvent _ce;
  final Completer<String> _end = Completer<String>();
  Future<void> _tail = Future<void>.value();
  int _waiting = 0, _waitingBytes = 0;
  Timer? _idleTimer;

  /// Completes when the client is gone.
  Future<void> get _gone => _ce.response.gone;

  FutureOr<void> _write(RealtimeMessageEvent me) {
    me.response.write(me.message.toSSE(me.client.id()));
    return me.flush();
  }

  void _close(String why) {
    if (!_end.isCompleted) _end.complete(why);
  }

  Future<void> run() async {
    final Client client = _ce.client;
    void log(String message, [Object? err]) => _ce.app.logger().debug(message, <Object?>[
      'clientId',
      client.id(),
      if (err != null) ...<Object?>['error', err],
    ]);
    log('Realtime connection established');

    // signalize established connection (aka. fire "connect" message)
    try {
      await _send(Message(name: 'PB_CONNECT', data: utf8.encode('{"clientId":"${client.id()}"}')));
    } on Exception catch (err) {
      log('Realtime connection closed (failed to deliver PB_CONNECT)', err);
      return;
    }

    // a max lifetime timer to prevent accumulating too much connection resources
    final Timer maxTimer = Timer(_ce.maxTimeout, () => _close('cancelled request'));
    // an idle timer to keep track of inactive/forgotten connections
    _resetIdle();
    final StreamSubscription<Message> sub = client.channel().listen(
      _onMessage,
      onDone: () => _close('closed channel'),
    );
    unawaited(_gone.whenComplete(() => _close('cancelled request')));

    final String why = await _end.future;
    maxTimer.cancel();
    _idleTimer?.cancel();
    await sub.cancel();
    log('Realtime connection closed ($why)');
  }

  void _resetIdle() {
    _idleTimer?.cancel();
    _idleTimer = Timer(_ce.idleTimeout, () => _close('cancelled request'));
  }

  void _onMessage(Message m) {
    final int size = m.data.length;
    if (_waiting >= _maxWaitingMessages || (_waiting > 0 && _waitingBytes + size > _maxWaitingBytes)) {
      return _close('the client is too slow');
    }
    _waiting++;
    _waitingBytes += size;
    _tail = _tail.then((_) => _end.isCompleted ? null : _send(m)).then<void>(
      (_) {
        _waiting--;
        _waitingBytes -= size;
        if (!_end.isCompleted) _resetIdle();
      },
      onError: (Object err) {
        _waiting--;
        _close('failed to deliver message: $err');
      },
    );
  }

  Future<void> _send(Message message) async {
    final RealtimeMessageEvent event = RealtimeMessageEvent(_ce)
      ..client = _ce.client
      ..message = message;
    await _ce.app.onRealtimeMessageSend().trigger(event, _write);
  }
}

/// How many messages of a client wait while its subscriptions are set.
const int _maxSocketQueue = 8;

/// A connection over a WebSocket. Both sides send the JSON text `["name", data]`.
class _SocketConnection extends _Connection {
  _SocketConnection(super.ce);

  static const AppError _wrongMessage = AppError('expected ["subscribe", {"subscriptions": [...]}]');

  late final WebSocket _socket;
  final Completer<void> _done = Completer<void>();
  Future<void> _requests = Future<void>.value();
  int _queued = 0;

  @override
  Future<void> get _gone => _done.future;

  // (the server disconnects a client that does not read)
  @override
  void _write(RealtimeMessageEvent me) => _socket.addUtf8Text(me.message.socketText);

  @override
  Future<void> run() async {
    // the login of the request. Later only the client has it, because it loses it with a new password.
    if (_ce.auth != null) _ce.client.set(realtimeClientAuthKey, _ce.auth);
    _socket = await SocketHub.accept(_ce);
    _socket.listen(_onRequest, onError: (Object _) {}, onDone: _done.complete);
    try {
      await super.run();
    } finally {
      unawaited(_socket.close(1001));
    }
  }

  void _onRequest(Object? frame) {
    if (_queued >= _maxSocketQueue) return _close('too many messages');
    _queued++;
    _requests = _requests.then((_) => _answer(frame)).whenComplete(() => _queued--);
  }

  Future<void> _answer(Object? frame) async {
    if (_end.isCompleted) return;
    String name = 'subscribed';
    Object? data;
    try {
      data = await _subscribe(frame);
    } catch (err) {
      // (like the middlewares of a request: an Error is a bug, and the client only gets a general text)
      final ApiError apiErr = err is Error ? _ce.internalServerError('', err) : toApiError(err);
      _ce.app.logger().debug('Realtime subscribe failed', <Object?>['clientId', _ce.client.id(), 'error', '$err']);
      name = 'error';
      data = apiErr.toJson();
    }
    if (!_end.isCompleted) _socket.add(encodeJson(<Object?>[name, data]));
  }

  /// `["subscribe", {"subscriptions": [...], "token": "..."}]` does what POST /api/realtime does, with its checks.
  Future<List<String>> _subscribe(Object? frame) async {
    final RequestEvent e = RequestEvent.of(_ce);
    final List<String> subscriptions;
    final String token;
    try {
      final Object? packet = frame is String ? jsonDecode(frame) : null;
      if (packet is! List<Object?> || packet.length != 2 || packet[0] != 'subscribe') throw _wrongMessage;
      final Object? options = packet[1];
      if (options is! Map<String, Object?>) throw _wrongMessage;
      final JsonObject body = JsonObject(options);
      subscriptions = body.strings('subscriptions', const <String>[]);
      token = trimBearer(body.string('token', ''));
      await validation.validateAll(<validation.Field>[
        validation.Field('subscriptions', subscriptions, RealtimeController._subscriptionRules),
      ]);
    } on Exception catch (err) {
      throw e.badRequestError('', err);
    }

    e.auth = realtimeAuthOf(_ce.client);
    if (token != '') {
      try {
        e.auth = e.app.findAuthRecordByToken(token, const <String>[tokenTypeAuth]);
      } on Exception catch (err) {
        throw e.unauthorizedError('', err);
      }
    }
    if (e.hasSuperuserAuth() && !isSuperuserIPAllowed(e.app, e.realIP())) {
      throw e.forbiddenError('', const AppError('superuser IP is not whitelisted'));
    }
    checkPathRateLimit(e, const <String>['POST /api/realtime', '/api/realtime']);

    await RealtimeController._subscribe(e, _ce.client, subscriptions);
    return _ce.client.subscriptions().keys.toList();
  }
}
