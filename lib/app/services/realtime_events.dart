// Ported from: apis/realtime.go (the hooks that send the changes of the records to the clients)
import 'dart:async';
import 'dart:convert';

import 'package:pocketdox/app/services/realtime_hub.dart';
import 'package:pocketdox/app/services/record_helpers.dart';
import 'package:pocketdox/app/services/websocket.dart';
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/collection_model.dart';
import 'package:pocketdox/src/core/collection_query.dart';
import 'package:pocketdox/src/core/db_model.dart';
import 'package:pocketdox/src/core/event_request.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/core/log_model.dart';
import 'package:pocketdox/src/core/record_field_resolver.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/core/record_proxy.dart';
import 'package:pocketdox/src/core/record_query.dart';
import 'package:pocketdox/src/core/record_query_expand.dart';
import 'package:pocketdox/src/tools/dbx/dbx.dart';
import 'package:pocketdox/src/tools/picker/picker.dart';
import 'package:pocketdox/src/tools/router/router.dart';
import 'package:pocketdox/src/tools/search/search.dart' show FilterData, filterQueryParam;
import 'package:pocketdox/src/tools/subscriptions/subscriptions.dart';
import 'package:pocketdox/src/tools/types/types.dart';

/// The login of a realtime client, if it has one.
Record? realtimeAuthOf(Client client) {
  final Object? auth = client.get(realtimeClientAuthKey);
  return auth is Record ? auth : null;
}

/// realtimeUpdateClientsAuth updates the auth state of all clients related to the provided authRecord.
///
/// Realtime connections has short lifetime by design, but to minimize abuse
/// if the new record has a different tokenKey (e.g. in case of password reset)
/// the auth state of the related realtime connections is also cleared
/// (aka. they remain active but unauthenticated, allowing to reauthenicate with the next subscription).
void _updateClientsAuth(App app, Record authRecord) {
  for (final Client client in app.subscriptionsBroker().clients().values) {
    final Record? auth = realtimeAuthOf(client);
    if (auth == null || auth.id != authRecord.id || auth.collection().name != authRecord.collection().name) continue;
    if (auth.tokenKey() != authRecord.tokenKey()) {
      client.unset(realtimeClientAuthKey);
    } else {
      client.set(realtimeClientAuthKey, authRecord);
    }
  }
}

/// Unsets the auth state of the clients whose auth record passes [test].
void _unsetClientsAuth(App app, bool Function(Record auth) test) {
  for (final Client client in app.subscriptionsBroker().clients().values) {
    final Record? auth = realtimeAuthOf(client);
    if (auth != null && test(auth)) client.unset(realtimeClientAuthKey);
  }
}

/// The messages about deleted records that wait for the end of the delete.
final Expando<Map<String, List<Delivery>>> _dryCaches = Expando<Map<String, List<Delivery>>>();

Map<String, List<Delivery>> _dryCacheOf(App app) =>
    _dryCaches[app.subscriptionsBroker()] ??= <String, List<Delivery>>{};

void bindRealtimeEvents(App app) {
  bool hasClients(App app) => app.subscriptionsBroker().totalClients() > 0;

  // reset the clients auth on collection secret change
  // (@todo with the future tracking of old collections data consider replacing with *AfterUpdateSuccess to account for transaction rollback)
  app.onCollectionUpdate().bind(
    Handler<CollectionEvent>(
      priority: -99,
      func: (CollectionEvent e) async {
        final Collection collection = e.collection!;
        if (!collection.isAuth()) return e.next();
        String? oldSecret;
        try {
          oldSecret = e.app.findCachedCollectionByNameOrId(collection.id).authToken.secret;
        } on Exception {
          // not in the cache
        }
        await e.next();
        if (oldSecret != null && oldSecret != collection.authToken.secret) {
          _unsetClientsAuth(e.app, (Record auth) => auth.collection().name == collection.name);
          SocketHub.of(e.app).revoke(collection.id);
        }
      },
    ),
  );

  // unset the clients auth on auth collection delete
  app.onCollectionAfterDeleteSuccess().bind(
    Handler<CollectionEvent>(
      priority: -99,
      func: (CollectionEvent e) {
        final Collection collection = e.collection!;
        if (collection.isAuth()) {
          _unsetClientsAuth(e.app, (Record auth) => auth.collection().name == collection.name);
          SocketHub.of(e.app).revoke(collection.id);
        }
        return e.next();
      },
    ),
  );

  // update the clients that has auth record association
  app.onModelAfterUpdateSuccess().bind(
    Handler<ModelEvent>(
      priority: -99,
      func: (ModelEvent e) {
        final SocketHub sockets = SocketHub.of(e.app);
        if (hasClients(e.app) || sockets.hasClients) {
          final Record? auth = _resolveRecord(e.app, e.model!, collectionTypeAuth);
          if (auth != null) {
            _updateClientsAuth(e.app, auth);
            sockets.revoke(auth.collection().id, auth.id, auth.tokenKey());
          }
        }
        return e.next();
      },
    ),
  );

  // remove the client(s) associated to the deleted auth model
  // (note: works also with custom model for backward compatibility)
  app.onModelAfterDeleteSuccess().bind(
    Handler<ModelEvent>(
      priority: -99,
      func: (ModelEvent e) {
        final Model model = e.model!;
        final SocketHub sockets = SocketHub.of(e.app);
        final Collection? collection =
            hasClients(e.app) || sockets.hasClients ? _resolveRecordCollection(e.app, model) : null;
        if (collection != null && collection.isAuth()) {
          sockets.revoke(collection.id, '${model.pk()}');
          _unsetClientsAuth(
            e.app,
            (Record auth) => auth.id == model.pk() && auth.collection().name == model.tableName(),
          );
        }
        return e.next();
      },
    ),
  );

  Handler<ModelEvent> broadcast(String action) => Handler<ModelEvent>(
    priority: -99,
    func: (ModelEvent e) {
      // (most servers have no realtime clients, then a save does not wait here)
      if (!hasClients(e.app)) return e.next();
      final Record? record = _resolveRecord(e.app, e.model!, '');
      if (record == null) return e.next();
      return _tryBroadcast(app, action, record, () async {
        RealtimeHub.of(e.app).deliver(await _messagesFor(e.app, action, record, e.app));
      }).then((_) => e.next());
    },
  );
  app.onModelAfterCreateSuccess().bind(broadcast('create'));
  app.onModelAfterUpdateSuccess().bind(broadcast('update'));

  // delete: dry cache
  app.onModelDelete().bind(
    Handler<ModelEvent>(
      priority: 99, // execute as later as possible
      func: (ModelEvent e) {
        if (!hasClients(e.app)) return e.next();
        final Record? record = _resolveRecord(e.app, e.model!, '');
        if (record == null) return e.next();
        return _tryBroadcast(app, 'delete', record, () async {
          // note: use the outside scoped app instance for the access checks so that the API rules
          // are performed out of the delete transaction ensuring that they would still work even if
          // a cascade-deleted record's API rule relies on an already deleted parent record
          final List<Delivery> messages = await _messagesFor(e.app, 'delete', record, app);
          if (messages.isNotEmpty) (_dryCacheOf(app)[_dryCacheKey(record)] ??= <Delivery>[]).addAll(messages);
        }).then((_) => e.next());
      },
    ),
  );

  // delete: broadcast
  app.onModelAfterDeleteSuccess().bind(
    Handler<ModelEvent>(
      priority: -99,
      func: (ModelEvent e) {
        final List<Delivery>? messages = _dryCacheOf(app).remove(_dryCacheKey(e.model!));
        if (messages != null) RealtimeHub.of(e.app).deliver(messages);
        return e.next();
      },
    ),
  );

  // delete: failure
  app.onModelAfterDeleteError().bind(
    Handler<ModelErrorEvent>(
      priority: -99,
      func: (ModelErrorEvent e) {
        _dryCacheOf(app).remove(_dryCacheKey(e.model!));
        return e.next();
      },
    ),
  );
}

Future<void> _tryBroadcast(App app, String action, Record record, Future<void> Function() run) async {
  try {
    await run();
  } on Exception catch (err) {
    app.logger().debug('Failed to broadcast record $action', <Object?>[
      'id',
      record.id,
      'collectionName',
      record.collection().name,
      'error',
      err,
    ]);
  }
}

String _dryCacheKey(Model model) => '${model.tableName()}/${model.pk()}';

/// resolveRecord converts *if possible* the provided model interface to a Record.
/// This is usually helpful if the provided model is a custom Record model struct.
Record? _resolveRecord(App app, Model model, String optCollectionType) {
  final Record? record = switch (model) {
    final Record r => r,
    final RecordProxy p => p.proxyRecord(),
    _ => null,
  };
  bool isWanted(Collection c) => optCollectionType == '' || c.type == optCollectionType;
  if (record != null) return isWanted(record.collection()) ? record : null;

  // skip Log model checks
  if (model is Log) return null;

  // check if it is custom Record model struct
  try {
    final Collection collection = app.findCachedCollectionByNameOrId(model.tableName());
    final Object? id = model.pk();
    if (isWanted(collection) && id is String) return app.findRecordById(collection, id);
  } on Exception {
    // not a collection
  }
  return null;
}

/// realtimeResolveRecordCollection extracts *if possible* the Collection model from the provided model interface.
/// This is usually helpful if the provided model is a custom Record model struct.
Collection? _resolveRecordCollection(App app, Model model) {
  switch (model) {
    case final Record r:
      return r.collection();
    case final RecordProxy p:
      return p.proxyRecord()?.collection();
    default:
      try {
        // check if it is custom Record model struct
        return app.findCachedCollectionByNameOrId(model.tableName());
      } on Exception {
        return null;
      }
  }
}

/// The messages about a change of [record], for all clients that may see it.
///
/// [accessApp] makes the access checks, eg. outside of the current transaction.
Future<List<Delivery>> _messagesFor(App app, String action, Record record, App accessApp) async {
  final Collection collection = record.collection();
  final Broker broker = app.subscriptionsBroker();
  final List<Delivery> result = <Delivery>[];

  // with enrich hooks every client can get something else
  final bool canShare = app.onRecordEnrich().length() == 0;
  final Map<String, Delivery?> shared = <String, Delivery?>{};
  final Stopwatch busy = Stopwatch()..start();

  final Map<String, String?> topics = <String, String?>{
    '${collection.name}/${record.id}': collection.viewRule,
    '${collection.id}/${record.id}': collection.viewRule,
    '${collection.name}/*': collection.listRule,
    '${collection.id}/*': collection.listRule,
    // @deprecated: the same as the wildcard topic but kept for backward compatibility
    collection.name: collection.listRule,
    collection.id: collection.listRule,
  };
  for (final MapEntry<String, String?> topic in topics.entries) {
    final Iterable<DefaultClient> clients = broker.clientsOf(topic.key);
    if (clients.isEmpty) continue;
    for (final DefaultClient client in clients.toList()) {
      final Record? auth = realtimeAuthOf(client);
      for (final MapEntry<String, SubscriptionOptions> sub in client.subscriptionsOf(topic.key).entries.toList()) {
        final String key = '${auth?.collection().id}/${auth?.id}/${sub.key}';
        Delivery? delivery;
        if (canShare && shared.containsKey(key)) {
          delivery = shared[key];
        } else {
          final Message? message = await _messageFor(app, accessApp, action, record, sub, auth, topic.value);
          if (message != null) result.add(delivery = Delivery(message));
          if (canShare) shared[key] = delivery;
        }
        delivery?.clients.add(client);
      }
      // let the other requests run when there are many clients
      if (busy.elapsedMilliseconds > 8) {
        await Future<void>.delayed(Duration.zero);
        busy.reset();
      }
    }
  }
  return result;
}

Future<Message?> _messageFor(
  App app,
  App accessApp,
  String action,
  Record record,
  MapEntry<String, SubscriptionOptions> sub,
  Record? auth,
  String? rule,
) async {
  final Collection collection = record.collection();
  final Map<String, String> query = sub.value.query;

  // mock request data
  final RequestInfo requestInfo = RequestInfo(
    context: requestInfoContextRealtime,
    method: 'GET',
    query: query,
    headers: sub.value.headers,
    auth: auth,
  );
  if (!_canAccessRecord(accessApp, record, requestInfo, rule)) return null;

  // create a clean record copy without expand and unknown fields because we don't know yet
  // which exact fields the client subscription requested or has permissions to access
  final Record clean = record.fresh();

  void log(String message, Object err) => app.logger().debug('[broadcastRecord] $message', <Object?>[
    'id',
    clean.id,
    'collectionName',
    collection.name,
    'sub',
    sub.key,
    'error',
    err,
  ]);

  // enable hidden fields for superuser subscribers
  if (requestInfo.hasSuperuserAuth()) clean.unhide(collection.fields.fieldNames());

  // trigger the enrich hooks
  try {
    await triggerRecordEnrichHooks(app, requestInfo, <Record>[clean], () async {
      // apply expand
      final String rawExpand = query[expandQueryParam] ?? '';
      if (rawExpand != '') {
        final Map<String, Object> errs = await app.expandRecord(
          clean,
          rawExpand.split(','),
          expandFetch(app, requestInfo),
        );
        if (errs.isNotEmpty) log('expand errors', errs);
      }

      // ignore the auth record email visibility checks
      // for auth owner, superuser or manager
      if (collection.isAuth() &&
          ((auth != null && isSameAuth(auth, clean)) ||
              _canAccessRecord(accessApp, clean, requestInfo, collection.manageRule))) {
        clean.ignoreEmailVisibility(true);
      }
    });
  } on Exception catch (err) {
    log('record enrich error', err);
    return null;
  }

  Object? data = clean;

  // check fields
  final String rawFields = query[fieldsQueryParam] ?? '';
  if (rawFields != '') {
    try {
      data = pick(clean, rawFields);
    } on Exception catch (err) {
      log('pick fields error', err);
    }
  }

  final String json = encodeJson(<String, Object?>{'action': action, 'record': data});
  return Message(name: sub.key, data: utf8.encode(json));
}

bool isSameAuth(Record a, Record? b) => b != null && a.id == b.id && a.collection().id == b.collection().id;

/// realtimeCanAccessRecord checks if the subscription client has access to the specified record model.
bool _canAccessRecord(App app, Record record, RequestInfo requestInfo, String? accessRule) {
  try {
    // check the access rule
    if (!app.canAccessRecord(record, requestInfo, accessRule)) return false;

    // check the subscription client-side filter (if any)
    final String filter = requestInfo.query[filterQueryParam] ?? '';
    if (filter == '') return true; // no further checks needed

    checkForSuperuserOnlyRuleFields(requestInfo);

    final Collection c = record.collection();
    final SelectQuery q = app
        .concurrentDB()
        .select(<String>['(1)'])
        .from(<String>[c.name])
        .andWhere(hashExp(<String, Object?>{'${c.name}.id': record.id}));
    final RecordFieldResolver resolver = RecordFieldResolver(app, c, requestInfo, requestInfo.hasSuperuserAuth());
    q.andWhere(FilterData(filter).buildExpr(resolver));
    resolver.updateQuery(q);
    return q.limit(1).rows().isNotEmpty;
  } on Exception {
    return false;
  }
}
