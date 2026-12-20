// Ported from: tools/subscriptions/broker_test.go
import 'package:pocketdox/src/tools/subscriptions/broker.dart';
import 'package:test/test.dart';

void main() {
  test('NewBroker', () {
    final Broker b = Broker();

    // Go: b.Clients() == nil. A Dart map is never null.
    expect(b.clients(), isNotNull, reason: 'Expected clients map to be initialized');
  });

  test('Clients', () {
    final Broker b = Broker();

    expect(b.clients().length, 0);

    b.register(DefaultClient());
    b.register(DefaultClient());

    // check if it is a shallow copy
    final Map<String, Client> clients = b.clients();
    clients.clear();

    // should return a new copy
    expect(b.clients().length, 2);
  });

  test('ChunkedClients', () {
    final Broker b = Broker();

    List<List<Client>> chunks = b.chunkedClients(2);
    expect(chunks.length, 0);

    b.register(DefaultClient());
    b.register(DefaultClient());
    b.register(DefaultClient());

    chunks = b.chunkedClients(2);
    expect(chunks.length, 2);

    expect(chunks[0].length, 2, reason: 'Expected the first chunk to have 2 clients');
    expect(chunks[1].length, 1, reason: 'Expected the second chunk to have 1 client');
  });

  test('TotalClients', () {
    final Broker b = Broker();

    expect(b.totalClients(), 0);

    b.register(DefaultClient());
    b.register(DefaultClient());

    expect(b.totalClients(), 2);
  });

  test('ClientById', () {
    final Broker b = Broker();

    final DefaultClient clientA = DefaultClient();
    final DefaultClient clientB = DefaultClient();
    b.register(clientA);
    b.register(clientB);

    final Client resultClient = b.clientById(clientA.id());
    expect(resultClient.id(), clientA.id());

    expect(() => b.clientById('missing'), throwsA(anything), reason: 'Expected error, found client');
  });

  test('Register', () {
    final Broker b = Broker();

    final DefaultClient client = DefaultClient();
    b.register(client);

    // must not throw
    b.clientById(client.id());
  });

  test('Unregister', () {
    final Broker b = Broker();

    final DefaultClient clientA = DefaultClient();
    final DefaultClient clientB = DefaultClient();
    b.register(clientA);
    b.register(clientB);

    b.clientById(clientA.id());

    b.unregister(clientA.id());

    expect(() => b.clientById(clientA.id()), throwsA(anything), reason: 'Expected error, found client');

    // clientB shouldn't have been removed
    b.clientById(clientB.id());
  });
}
