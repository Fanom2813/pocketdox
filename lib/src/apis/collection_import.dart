// Ported from: apis/collection_import.go
import '../core/collection_import.dart';
import '../core/errors.dart';
import '../core/event_request.dart';
import '../core/events.dart';
import '../core/json_load.dart';
import '../tools/validation/validation.dart' as validation;
import 'record_helpers.dart';

Future<void> collectionsImport(RequestEvent e) async {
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
