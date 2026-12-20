// Dart only: one list of realtime clients for all isolates of the server.
//
// Go has every client in one memory. Here a connection belongs to one isolate, but the request that changes
// a record or sets the subscriptions can arrive at any isolate. So each isolate has a mirror of all clients:
// the isolate that changes a record checks the rules for all of them (inside of the right transaction, like
// Go) and sends the finished messages to the isolates that own the connections.
//
// The isolates talk over their own ports. The bus of Dox is only used to find each other.
import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dox_core/dox_core.dart' show Dox, IsolateBus;
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/core/record_query.dart';
import 'package:pocketdox/src/tools/subscriptions/subscriptions.dart';

/// RealtimeClientAuthKey is the name of the realtime client store key that holds its auth state.
const String realtimeClientAuthKey = 'auth';

const String _channel = 'pb:realtime';

final Expando<RealtimeHub> _hubs = Expando<RealtimeHub>();

class RealtimeHub {
  RealtimeHub._(this._app);

  /// The hub of [app].
  factory RealtimeHub.of(App app) => _hubs[app.subscriptionsBroker()] ??= RealtimeHub._(app);

  final App _app;
  final int _id = Dox().isolateId;

  ReceivePort? _inbox;
  final Map<int, SendPort> _others = <int, SendPort>{};

  Broker get _broker => _app.subscriptionsBroker();

  /// True when there are other isolates.
  bool get isShared => _inbox != null;

  /// Joins the other isolates of the server, if there are any.
  void start() {
    if (_inbox != null || Dox().isolateCount < 2) return;
    _inbox = ReceivePort()..listen((Object? m) => _onMessage(m! as List<Object?>));
    IsolateBus.instance.on(_channel).listen((Object? m) {
      final List<Object?> hello = m! as List<Object?>;
      _meet(hello[0]! as int, hello[1]! as SendPort);
      // the new one does not know this isolate yet
      (hello[1]! as SendPort).send(<Object?>['hello', _id, _inbox!.sendPort]);
      _sendOwnClients(hello[1]! as SendPort);
    });
    IsolateBus.instance.publish(_channel, <Object?>[_id, _inbox!.sendPort]);
  }

  void stop() {
    _inbox?.close();
    _inbox = null;
    _others.clear();
  }

  void _meet(int id, SendPort port) {
    // an isolate that comes back after a crash has lost its connections
    if (_others.containsKey(id)) {
      for (final Client c in _broker.clients().values) {
        if (c is SharedClient && c._owner == id) _broker.unregister(c.id());
      }
    }
    _others[id] = port;
  }

  void _sendOwnClients(SendPort port) {
    for (final Client c in _broker.clients().values) {
      if (c is! SharedClient || c._owner != _id) continue;
      port.send(<Object?>['join', c.id(), _id]);
      port.send(<Object?>['subs', c.id(), c.subscriptions().keys.toList()]);
      c._values.forEach((String k, Object? v) => port.send(<Object?>['set', c.id(), k, v]));
    }
  }

  void _publish(List<Object?> message) {
    for (final SendPort p in _others.values) {
      p.send(message);
    }
  }

  void _onMessage(List<Object?> m) {
    switch (m[0]) {
      case 'hello':
        _others[m[1]! as int] = m[2]! as SendPort;
        return;
      case 'join':
        _broker.register(SharedClient._(this, m[2]! as int, id: m[1]! as String));
        return;
      case 'messages':
        final Message message = Message(name: m[2]! as String, data: m[3]! as Uint8List);
        for (final String id in (m[1]! as List<Object?>).cast<String>()) {
          _find(id)?.send(message);
        }
        return;
    }
    final Client? client = _find(m[1]! as String);
    if (client is! SharedClient) return;
    client._silent = true;
    try {
      switch (m[0]) {
        case 'leave':
          _broker.unregister(client.id());
        case 'subs':
          client
            ..unsubscribe()
            ..subscribe((m[2]! as List<Object?>).cast<String>());
        case 'set':
          client._receive(m[2]! as String, m[3]);
        case 'unset':
          client.unset(m[2]! as String);
      }
    } finally {
      client._silent = false;
    }
  }

  Client? _find(String id) {
    try {
      return _broker.clientById(id);
    } on Exception {
      return null;
    }
  }

  /// A client for a new connection of this isolate.
  Client newClient() => isShared ? SharedClient._(this, _id) : DefaultClient();

  /// Adds the [client] of a new connection to the broker of every isolate.
  void register(Client client) {
    if (client is SharedClient) {
      _publish(<Object?>['join', client.id(), _id]);
      client._values.forEach((String k, Object? v) => _publish(<Object?>['set', client.id(), k, v]));
    }
    _broker.register(client);
  }

  void unregister(Client client) {
    if (client is SharedClient) _publish(<Object?>['leave', client.id()]);
    _broker.unregister(client.id());
  }

  /// The client with [id]. The news of a connection of another isolate can still be on its way.
  Future<Client> clientById(String id) async {
    for (int i = 0; isShared && i < 5; i++) {
      final Client? c = _find(id);
      if (c != null) return c;
      await Future<void>.delayed(Duration(milliseconds: i * 10));
    }
    return _broker.clientById(id);
  }

  /// Sends each message to its clients, with one message per isolate.
  void deliver(Iterable<Delivery> deliveries) {
    for (final Delivery d in deliveries) {
      Map<int, List<String>>? remote;
      for (final Client c in d.clients) {
        if (c is SharedClient && c._owner != _id) {
          ((remote ??= <int, List<String>>{})[c._owner] ??= <String>[]).add(c.id());
        } else {
          c.send(d.message);
        }
      }
      remote?.forEach(
        (int owner, List<String> ids) =>
            _others[owner]?.send(<Object?>['messages', ids, d.message.name, d.message.data]),
      );
    }
  }
}

/// One message and the clients that get it.
class Delivery {
  Delivery(this.message);

  final Message message;
  final List<Client> clients = <Client>[];
}

/// A client that every isolate has a copy of. A change of one copy goes to the others.
class SharedClient extends DefaultClient {
  SharedClient._(this._hub, this._owner, {super.id});

  final RealtimeHub _hub;

  /// The isolate with the connection.
  final int _owner;

  /// True while a change of another copy is applied.
  bool _silent = false;

  /// What the other copies know, in the form that is sent.
  final Map<String, Object?> _values = <String, Object?>{};

  void _tell(List<Object?> message) {
    if (!_silent) _hub._publish(message);
  }

  void _tellSubscriptions() => _tell(<Object?>['subs', id(), subscriptions().keys.toList()]);

  @override
  void subscribe(List<String> subs) {
    super.subscribe(subs);
    _tellSubscriptions();
  }

  @override
  void unsubscribe([List<String> subs = const <String>[]]) {
    super.unsubscribe(subs);
    _tellSubscriptions();
  }

  @override
  void set(String key, Object? value) {
    super.set(key, value);
    if (value is Record) {
      _values[key] = _RecordRef(value.collection().id, value.id, value.collection().isAuth() ? value.tokenKey() : null);
    } else if (_isPlain(value)) {
      _values[key] = value;
    } else {
      // only this isolate can have it
      unset(key);
      super.set(key, value);
      return;
    }
    _tell(<Object?>['set', id(), key, _values[key]]);
  }

  static bool _isPlain(Object? v) => switch (v) {
    null || String() || num() || bool() => true,
    final List<Object?> l => l.every(_isPlain),
    final Map<Object?, Object?> m => m.keys.every(_isPlain) && m.values.every(_isPlain),
    _ => false,
  };

  void _receive(String key, Object? value) {
    _values[key] = value;
    super.set(key, value);
  }

  @override
  void unset(String key) {
    super.unset(key);
    if (_values.remove(key) != null) _tell(<Object?>['unset', id(), key]);
  }

  /// A record of another isolate is loaded when somebody asks for it.
  @override
  Object? get(String key) {
    final Object? v = super.get(key);
    if (v is! _RecordRef) return v;
    Record? record;
    try {
      record = _hub._app.findRecordById(v.collectionId, v.id);
    } on Exception {
      // it is deleted
    }
    // (a new token key means that the old login is not valid any more)
    if (record == null || (v.tokenKey != null && record.tokenKey() != v.tokenKey)) {
      unset(key);
      return null;
    }
    super.set(key, record);
    return record;
  }

  @override
  void send(Message m) {
    if (_owner == _hub._id) {
      super.send(m);
    } else {
      _hub.deliver(<Delivery>[Delivery(m)..clients.add(this)]);
    }
  }
}

/// How a record goes to another isolate.
class _RecordRef {
  const _RecordRef(this.collectionId, this.id, this.tokenKey);

  final String collectionId;
  final String id;
  final String? tokenKey;
}
