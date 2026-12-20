// Ported from: tools/subscriptions/client.go
import 'dart:async';
import 'dart:convert';

import '../cast.dart' show toStringValue;
import '../inflector/inflector.dart';
import '../security/random.dart';
import 'message.dart';

const String _optionsParam = 'options';

/// The request options (query params, headers, etc.) for a single
/// subscription topic.
class SubscriptionOptions {
  SubscriptionOptions({Map<String, String>? query, Map<String, String>? headers})
    : query = query ?? <String, String>{},
      headers = headers ?? <String, String>{};

  final Map<String, String> query;
  final Map<String, String> headers;

  Map<String, Object> toJson() => <String, Object>{
    'query': query,
    'headers': headers,
  };
}

/// A generic subscription client.
abstract interface class Client {
  /// The unique id of the client.
  String id();

  /// The client's communication channel. It ends after [discard].
  ///
  /// Only one listener can read it. Messages that were sent before it listens,
  /// or while it is paused, wait in memory.
  Stream<Message> channel();

  /// A shallow copy of the client subscriptions matching the prefixes.
  /// If no prefix is specified, returns all subscriptions.
  Map<String, SubscriptionOptions> subscriptions([List<String> prefixes]);

  /// Subscribes the client to the provided subscriptions list.
  ///
  /// Each subscription can also have "options" (json serialized
  /// [SubscriptionOptions]) as query parameter:
  ///
  /// ```dart
  /// client.subscribe(<String>[
  ///   'subscriptionA',
  ///   'subscriptionB?options={"query":{"a":1},"headers":{"x_token":"abc"}}',
  /// ]);
  /// ```
  void subscribe(List<String> subs);

  /// Unsubscribes the client from the provided subscriptions list (or from all
  /// when it is empty).
  void unsubscribe([List<String> subs]);

  /// Checks if the client is subscribed to [sub].
  bool hasSubscription(String sub);

  /// Stores any value to the client's context.
  void set(String key, Object? value);

  /// Removes a single value from the client's context.
  void unset(String key);

  /// Retrieves the key value from the client's context.
  Object? get(String key);

  /// Marks the client as "discarded" (and closes its channel), meaning that it
  /// shouldn't be used anymore for sending new messages.
  ///
  /// It is safe to call it multiple times.
  void discard();

  /// Whether the client has been "discarded" and should no longer be used.
  bool isDiscarded();

  /// Sends the specified message to the client's channel (if not discarded).
  void send(Message m);
}

/// A generic subscription client.
class DefaultClient implements Client {
  DefaultClient({String? id}) : _id = id ?? randomString(40);

  final String _id;

  /// The subscriptions by topic, which is the part before the "?". The broker finds clients with it.
  final Map<String, Map<String, SubscriptionOptions>> _topics =
      <String, Map<String, SubscriptionOptions>>{};

  /// Called when the first subscription of a topic comes (true) and the last one goes (false).
  void Function(String topic, bool added)? onTopic;

  Iterable<String> get topics => _topics.keys;

  /// The subscriptions of one topic, with their options.
  Map<String, SubscriptionOptions> subscriptionsOf(String topic) =>
      _topics[topic] ?? const <String, SubscriptionOptions>{};

  static String _topicOf(String sub) {
    final int q = sub.indexOf('?');
    return q < 0 ? sub : sub.substring(0, q);
  }

  void _forget(String sub) {
    if (_subscriptions.remove(sub) == null) return;
    final String topic = _topicOf(sub);
    final Map<String, SubscriptionOptions> all = _topics[topic]!..remove(sub);
    if (all.isNotEmpty) return;
    _topics.remove(topic);
    onTopic?.call(topic, false);
  }

  final Map<String, Object?> _store = <String, Object?>{};
  final Map<String, SubscriptionOptions> _subscriptions =
      <String, SubscriptionOptions>{};

  // sync: the listener gets a message at once, with no extra event loop turn
  final StreamController<Message> _channel = StreamController<Message>(
    sync: true,
  );

  @override
  String id() => _id;

  @override
  Stream<Message> channel() => _channel.stream;

  @override
  Map<String, SubscriptionOptions> subscriptions([
    List<String> prefixes = const <String>[],
  ]) {
    if (prefixes.isEmpty) {
      return Map<String, SubscriptionOptions>.of(_subscriptions);
    }
    final Map<String, SubscriptionOptions> result =
        <String, SubscriptionOptions>{};
    for (final String prefix in prefixes) {
      _subscriptions.forEach((String s, SubscriptionOptions options) {
        // a "?" counts as the end of each topic, so that it can be used as an
        // end separator when looking only for the main subscription topic
        if (s.startsWith(prefix) ||
            prefix.length == s.length + 1 &&
                prefix.codeUnitAt(s.length) == 0x3f &&
                prefix.startsWith(s)) {
          result[s] = options;
        }
      });
    }
    return result;
  }

  /// Empty subscriptions (aka. "") are ignored.
  @override
  void subscribe(List<String> subs) {
    for (final String s in subs) {
      if (s == '') continue;
      final String topic = _topicOf(s);
      final Map<String, SubscriptionOptions>? all = _topics[topic];
      if (all == null) onTopic?.call(topic, true);
      (all ?? (_topics[topic] = <String, SubscriptionOptions>{}))[s] =
          _subscriptions[s] = _parseOptions(s);
    }
  }

  static SubscriptionOptions _parseOptions(String s) {
    final SubscriptionOptions options = SubscriptionOptions();
    final String raw = _queryParam(s, _optionsParam);
    if (raw == '') return options;
    Object? json;
    try {
      json = jsonDecode(raw);
    } on FormatException {
      return options;
    }
    if (json is! Map<String, dynamic>) return options;

    // (currently only single string values are supported for consistency with
    // the default routes handling)
    final Object? query = json['query'], headers = json['headers'];
    if (query is Map<String, dynamic>) {
      query.forEach((String k, Object? v) {
        options.query[k] = toStringValue(v);
      });
    }
    // normalize headers name and values, eg. "X-Token" is converted to "x_token"
    if (headers is Map<String, dynamic>) {
      headers.forEach((String k, Object? v) {
        options.headers[snakecase(k)] = toStringValue(v);
      });
    }
    return options;
  }

  /// The first [name] query parameter of [url], or ''.
  static String _queryParam(String url, String name) {
    final int hash = url.indexOf('#');
    final String u = hash < 0 ? url : url.substring(0, hash);
    final int q = u.indexOf('?');
    if (q < 0) return '';
    for (final String pair in u.substring(q + 1).split('&')) {
      if (pair == '' || pair.contains(';')) continue; // Go refuses a ;
      final int eq = pair.indexOf('=');
      try {
        final String key = Uri.decodeQueryComponent(
          eq < 0 ? pair : pair.substring(0, eq),
        );
        if (key == name) {
          return eq < 0 ? '' : Uri.decodeQueryComponent(pair.substring(eq + 1));
        }
      } on ArgumentError {
        continue;
      } on FormatException {
        continue;
      }
    }
    return '';
  }

  /// If [subs] is not set, this method removes all client's subscriptions.
  @override
  void unsubscribe([List<String> subs = const <String>[]]) {
    if (subs.isEmpty) {
      _subscriptions.keys.toList().forEach(_forget);
    } else {
      subs.forEach(_forget);
    }
  }

  @override
  bool hasSubscription(String sub) => _subscriptions.containsKey(sub);

  @override
  Object? get(String key) => _store[key];

  @override
  void set(String key, Object? value) => _store[key] = value;

  @override
  void unset(String key) => _store.remove(key);

  @override
  void discard() {
    if (!_channel.isClosed) unawaited(_channel.close());
  }

  @override
  bool isDiscarded() => _channel.isClosed;

  @override
  void send(Message m) {
    if (!_channel.isClosed) _channel.add(m);
  }
}
