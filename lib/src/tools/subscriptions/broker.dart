// Ported from: tools/subscriptions/broker.go
import '../errors.dart';
import '../store/store.dart';
import 'client.dart';

export 'client.dart';
export 'message.dart';

/// Manages the subscriptions clients of one isolate.
class Broker {
  final Store<String, Client> _store = Store<String, Client>();

  /// A shallow copy of all registered clients indexed with their connection id.
  Map<String, Client> clients() => _store.getAll();

  /// Splits the current clients into chunks.
  List<List<Client>> chunkedClients(int chunkSize) {
    final List<Client> all = _store.values();
    if (chunkSize <= 0) return <List<Client>>[if (all.isNotEmpty) all];
    return <List<Client>>[
      for (int i = 0; i < all.length; i += chunkSize)
        all.sublist(i, i + chunkSize > all.length ? all.length : i + chunkSize),
    ];
  }

  /// The total number of registered clients.
  int totalClients() => _store.length();

  /// Finds a registered client by its id.
  ///
  /// Throws when a client with [clientId] is not registered.
  Client clientById(String clientId) =>
      _store.get(clientId) ??
      (throw MessageException(
        'no client associated with connection ID "$clientId"',
      ));

  /// Adds a new client to the broker instance.
  void register(Client client) {
    _store.set(client.id(), client);
    if (client is! DefaultClient) return;
    void index(String topic, bool added) {
      if (added) {
        (_byTopic[topic] ??= <DefaultClient>{}).add(client);
      } else if (_byTopic[topic] case final Set<DefaultClient> all) {
        all.remove(client);
        if (all.isEmpty) _byTopic.remove(topic);
      }
    }

    client.onTopic = index;
    for (final String topic in client.topics) {
      index(topic, true);
    }
  }

  final Map<String, Set<DefaultClient>> _byTopic = <String, Set<DefaultClient>>{};

  /// The clients with a subscription of [topic]. Go looks at every client for each change of a record.
  Iterable<DefaultClient> clientsOf(String topic) => _byTopic[topic] ?? const <DefaultClient>[];

  /// Removes a single client by its id and marks it as discarded.
  ///
  /// If a client with [clientId] doesn't exist, this method does nothing.
  void unregister(String clientId) {
    final Client? client = _store.get(clientId);
    if (client == null) return;
    if (client is DefaultClient) {
      for (final String topic in client.topics) {
        client.onTopic?.call(topic, false);
      }
      client.onTopic = null;
    }
    client.discard();
    _store.remove(clientId);
  }
}
