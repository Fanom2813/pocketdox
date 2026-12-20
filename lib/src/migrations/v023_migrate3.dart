// Ported from: migrations/1717233558_v0.23_migrate3.go
import '../core/base.dart';
import '../core/field.dart';
import '../core/field_relation.dart';
import '../core/record_model_superusers.dart';
import '../core/record_ref.dart';
import '../tools/dbx/dbx.dart';

// note: this migration will be deleted in future version

String collectionIdChecksum(String type, String name) => 'pbc_${crc32Checksum('$type$name')}';

String fieldIdChecksum(String type, String name) => '$type${crc32Checksum(name)}';

/// normalize system collection and field ids
Future<void> v023Migrate3(App txApp) async {
  const Set<String> names = <String>{
    collectionNameMFAs,
    collectionNameOTPs,
    collectionNameExternalAuths,
    collectionNameAuthOrigins,
    collectionNameSuperusers,
  };

  for (final Collection c in txApp.findAllCollections()) {
    if (!names.contains(c.name)) continue;

    bool needUpdate = false;

    final Map<Collection, List<Field>> references = txApp.findCollectionReferences(c, <String>[c.id]);
    final List<RecordRefProxy> refs = <RecordRefProxy>[
      ...txApp.findAllMFAsByCollection(c),
      ...txApp.findAllOTPsByCollection(c),
      ...txApp.findAllAuthOriginsByCollection(c),
    ];

    final String originalId = c.id;

    // normalize collection id
    final String checksum = collectionIdChecksum(c.type, c.name);
    if (c.id != checksum) {
      c.id = checksum;
      needUpdate = true;
    }

    // normalize system fields
    for (final Field f in c.fields) {
      if (!f.system) continue;
      final String id = fieldIdChecksum(f.type(), f.name);
      if (f.id != id) {
        f.id = id;
        needUpdate = true;
      }
    }

    if (!needUpdate) continue;

    await txApp
        .db()
        .update('_collections', c.dbExport(txApp), hashExp(<String, Object?>{'id': originalId}))
        .execute();

    // make sure that the cached collection id is also updated
    txApp.findCachedCollectionByNameOrId(c.name).id = c.id;

    // update collection references
    for (final MapEntry<Collection, List<Field>> e in references.entries) {
      for (final Field f in e.value) {
        if (f is RelationField && f.collectionId != originalId) f.collectionId = c.id;
      }
      await txApp.saveNoValidate(e.key);
    }

    // update mfas, otps and authOrigins references
    for (final RecordRefProxy item in refs) {
      item.setCollectionRef(c.id);
      await txApp.saveNoValidate(item);
    }
  }
}
