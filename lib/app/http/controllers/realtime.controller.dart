// Ported from: apis/realtime.go (the changes of the records are in lib/app/services/realtime_events.dart)
//
// Differences: a change of a record looks only at the clients that subscribe to it, clients with the same
// login and the same subscription share one check and one message, and the clients of the other isolates are
// part of it (see realtime_hub.dart).
import 'dart:async';
import 'dart:convert';

import 'package:pocketdox/app/services/realtime_events.dart';
import 'package:pocketdox/app/services/realtime_hub.dart';
import 'package:pocketdox/app/services/record_helpers.dart';
import 'package:pocketdox/src/core/event_request.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/core/json_load.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/tools/subscriptions/subscriptions.dart';
import 'package:pocketdox/src/tools/validation/validation.dart' as validation;

export 'package:pocketdox/app/services/realtime_hub.dart' show realtimeClientAuthKey;

/// /api/realtime
abstract final class RealtimeController {
  static Future<void> connect(RequestEvent e) async {
    e.response.header()
      ..set('Content-Type', 'text/event-stream')
      ..set('Cache-Control', 'no-store')
      // https://ganigeorgiev.com/pocketbase/discussions/480#discussioncomment-3657640
      // https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_buffering
      ..set('X-Accel-Buffering', 'no');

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
        await _Connection(ce).run();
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
        validation.Field('subscriptions', subscriptions, const <validation.Rule>[
          validation.Length(0, 1000),
          validation.Each(<validation.Rule>[validation.Length(0, 2500)]),
        ]),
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

/// The messages of one connection, in order.
class _Connection {
  _Connection(this._ce);

  final RealtimeConnectRequestEvent _ce;
  final Completer<String> _end = Completer<String>();
  Future<void> _tail = Future<void>.value();
  int _waiting = 0;
  Timer? _idleTimer;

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
    unawaited(_ce.response.gone.whenComplete(() => _close('cancelled request')));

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
    if (_waiting >= _maxWaitingMessages) return _close('the client is too slow');
    _waiting++;
    _tail = _tail.then((_) => _end.isCompleted ? null : _send(m)).then<void>(
      (_) {
        _waiting--;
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
    await _ce.app.onRealtimeMessageSend().trigger(event, (RealtimeMessageEvent me) {
      me.response.write(me.message.toSSE(me.client.id()));
      return me.flush();
    });
  }
}
