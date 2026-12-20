// Ported from: apis/collection.go
// Ported from: apis/collection_import.go
import 'dart:async';

import 'package:pocketdox/app/services/record_helpers.dart';
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/collection_import.dart';
import 'package:pocketdox/src/core/collection_model.dart';
import 'package:pocketdox/src/core/collection_query.dart';
import 'package:pocketdox/src/core/db.dart';
import 'package:pocketdox/src/core/errors.dart';
import 'package:pocketdox/src/core/event_request.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/core/json_load.dart';
import 'package:pocketdox/src/core/view.dart';
import 'package:pocketdox/src/tools/auth/auth.dart' as auth;
import 'package:pocketdox/src/tools/dbx/dbx.dart';
import 'package:pocketdox/src/tools/router/router.dart';
import 'package:pocketdox/src/tools/search/search.dart' as search;
import 'package:pocketdox/src/tools/security/security.dart';
import 'package:pocketdox/src/tools/validation/validation.dart' as validation;

/// /api/collections
abstract final class CollectionController {
  static Future<void> index(RequestEvent e) async {
    List<Collection> collections = const <Collection>[];
    final search.Result result;
    try {
      result = search.Provider(
        search.SimpleFieldResolver(<String>['id', 'created', 'updated', 'name', 'system', 'type']),
      ).query(e.app.collectionQuery()).parseAndExec(
        e.uri.query,
        (QueryRows rows) => collections = <Collection>[
          for (int i = 0; i < rows.length; i++) Collection.fromRow(rows[i]),
        ],
      );
    } on Exception catch (err) {
      throw e.badRequestError('', err);
    }

    final CollectionsListRequestEvent event = CollectionsListRequestEvent(e)
      ..collections = collections
      ..result = result;
    await e.app
        .onCollectionsListRequest()
        .trigger(
          event,
          (CollectionsListRequestEvent e) => execAfterSuccessTx(e.app, () => e.json(200, e.result)),
        );
  }

  static Future<void> show(RequestEvent e) async {
    final CollectionRequestEvent event = CollectionRequestEvent(e)..collection = _cached(e);
    await e.app
        .onCollectionViewRequest()
        .trigger(
          event,
          (CollectionRequestEvent e) => execAfterSuccessTx(e.app, () => e.json(200, e.collection)),
        );
  }

  static Future<void> store(RequestEvent e) async {
    // populate the minimal required factory collection data (if any)
    final Collection collection;
    try {
      final JsonObject body = JsonObject(e.bindBody());
      // create scaffold
      collection = newCollection(body.string('type', ''), body.string('name', ''));
    } on Exception catch (err) {
      throw e.badRequestError('Failed to load the collection type data due to invalid formatting.', err);
    }

    // merge the scaffold with the submitted request data
    _load(e, collection);

    await _save(e, e.app.onCollectionCreateRequest(), collection, 'Failed to create collection.');
  }

  static Future<void> update(RequestEvent e) async {
    final Collection collection;
    try {
      collection = e.app.findCollectionByNameOrId(e.pathValue('collection'));
    } on Exception catch (err) {
      throw e.notFoundError('', err);
    }
    _load(e, collection);

    await _save(e, e.app.onCollectionUpdateRequest(), collection, 'Failed to update collection.');
  }

  static Future<void> destroy(RequestEvent e) async {
    final CollectionRequestEvent event = CollectionRequestEvent(e)..collection = _cached(e);
    await e.app.onCollectionDeleteRequest().trigger(event, (CollectionRequestEvent e) async {
      try {
        await e.app.delete(e.collection!);
      } on Exception catch (err) {
        String msg = 'Failed to delete collection';

        // check fo references
        final Iterable<Collection> refs = e.app
            .findCollectionReferences(e.collection!, <String>[e.collection!.id])
            .keys;
        if (refs.isNotEmpty) {
          msg += ' probably due to existing reference in ${refs.map((Collection c) => c.name).join(', ')}';
        }
        throw e.badRequestError(msg, err);
      }
      await execAfterSuccessTx(e.app, () => e.noContent(204));
    });
  }

  static Future<void> truncate(RequestEvent e) async {
    final Collection collection = _cached(e);
    if (collection.isView()) {
      throw e.badRequestError("View collections cannot be truncated since they don't store their own records.");
    }
    try {
      await e.app.truncateCollection(collection);
    } on Exception catch (err) {
      throw e.badRequestError(
        'Failed to truncate collection (most likely due to required cascade delete record references).',
        err,
      );
    }
    e.noContent(204);
  }

  static void scaffolds(RequestEvent e) {
    // could be used as part of the default indexes name
    final String randomId = randomStringWithAlphabet(10, defaultIdAlphabet);

    e.json(200, <String, Collection>{
      // clear random id
      collectionTypeAuth: newAuthCollection('', randomId)..id = '',
      collectionTypeBase: newBaseCollection('', randomId)..id = '',
      collectionTypeView: newViewCollection('', randomId)..id = '',
    });
  }

  static void oauth2Providers(RequestEvent e) {
    final List<(String, auth.Provider)> providers =
        <(String, auth.Provider)>[
          for (final MapEntry<String, auth.ProviderFactoryFunc> p in auth.providers.entries) (p.key, p.value()),
        ]..sort(((String, auth.Provider) a, (String, auth.Provider) b) {
          // sort by order and fallback to name
          final int byOrder = a.$2.order().compareTo(b.$2.order());
          return byOrder != 0 ? byOrder : a.$1.compareTo(b.$1);
        });
    e.json(200, <Map<String, Object?>>[
      for (final (String name, auth.Provider p) in providers)
        <String, Object?>{'name': name, 'displayName': p.displayName(), 'logo': p.logo()},
    ]);
  }

  static Future<void> dryRunView(RequestEvent e) async {
    // extra precaution in case reused in custom route group
    if (!e.hasSuperuserAuth()) throw e.forbiddenError();

    final String query = await queryFromBody(e);
    final DryRunViewResult result;
    try {
      result = await e.app.dryRunView(query, 10);
    } on Exception catch (err) {
      throw firstApiError(err, e.badRequestError('Invalid view query. Raw error: \n$err'));
    }
    e.json(200, result);
  }

  static Future<void> importAll(RequestEvent e) async {
    final List<Map<String, Object?>> collections;
    final bool deleteMissing;
    try {
      final JsonObject body = JsonObject(e.bindBody());
      collections = <Map<String, Object?>>[for (final JsonObject o in body.objects('collections') ?? const <JsonObject>[]) o.map];
      deleteMissing = body.boolean('deleteMissing', false);
    } on Exception catch (err) {
      throw firstApiError(err, e.badRequestError('An error occurred while loading the submitted data.', err));
    }
    try {
      await validation.validateAll(<validation.Field>[
        validation.Field('collections', collections, <validation.Rule>[validation.required]),
      ]);
    } on Exception catch (err) {
      throw firstApiError(err, e.badRequestError('An error occurred while validating the submitted data.', err));
    }

    final CollectionsImportRequestEvent event = CollectionsImportRequestEvent(e)
      ..collectionsData = collections
      ..deleteMissing = deleteMissing;
    await e.app.onCollectionsImportRequest().trigger(event, (CollectionsImportRequestEvent e) async {
      try {
        await e.app.importCollections(e.collectionsData, deleteMissing);
      } on Exception catch (err) {
        throw e.badRequestError(
          'Failed to import collections.',
          // validation failure
          errorAs<validation.ValidationErrors>(err) ??
              // generic/db failure
              validation.ValidationErrors(<String, Object>{
                'collections': validation.ValidationError(
                  'validation_collections_import_failure',
                  'Failed to import the collections configuration. Raw error:\n$err',
                ),
              }),
        );
      }
      await execAfterSuccessTx(e.app, () => e.noContent(204));
    });
  }
}

/// The collection of the path, from the cache: it must not be changed.
Collection _cached(RequestEvent e) {
  try {
    return e.app.findCachedCollectionByNameOrId(e.pathValue('collection'));
  } on Exception catch (err) {
    throw e.notFoundError('', err);
  }
}

void _load(RequestEvent e, Collection collection) {
  try {
    collection.load(e.bindBody());
  } on Exception catch (err) {
    throw e.badRequestError('Failed to load the submitted data due to invalid formatting.', err);
  }
}

/// Saves and answers with the collection of [event].
Future<void> _save(
  RequestEvent e,
  Hook<CollectionRequestEvent> hook,
  Collection collection,
  String failure,
) async {
  final CollectionRequestEvent event = CollectionRequestEvent(e)..collection = collection;
  await hook.trigger(event, (CollectionRequestEvent e) async {
    try {
      await e.app.save(e.collection!);
    } on Exception catch (err) {
      // validation failure
      final validation.ValidationErrors? errs = errorAs<validation.ValidationErrors>(err);
      if (errs != null) throw e.badRequestError(failure, errs);

      // other generic db error
      throw e.badRequestError('$failure Raw error: \n$err');
    }
    await execAfterSuccessTx(e.app, () => e.json(200, e.collection));
  });
}

/// The valid "query" of the submitted data.
Future<String> queryFromBody(RequestEvent e) async {
  final String query;
  try {
    query = JsonObject(e.bindBody()).string('query', '');
  } on Exception catch (err) {
    throw firstApiError(err, e.badRequestError('An error occurred while loading the submitted data.', err));
  }
  try {
    await validation.validateAll(<validation.Field>[
      validation.Field('query', query, <validation.Rule>[validation.required, const validation.Length(0, 5000)]),
    ]);
  } on Exception catch (err) {
    throw firstApiError(err, e.badRequestError('An error occurred while validating the submitted data.', err));
  }
  return query;
}
