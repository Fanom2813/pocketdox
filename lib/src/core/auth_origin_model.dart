// Ported from: core/auth_origin_model.go
// Ported from: core/auth_origin_query.go
import '../tools/hook/hook.dart';
import 'base.dart';
import 'events.dart';
import 'record_model.dart';
import 'record_ref.dart';

const String collectionNameAuthOrigins = '_authOrigins';

/// AuthOrigin defines a Record proxy for working with the authOrigins collection.
class AuthOrigin extends RecordRefProxy {
  AuthOrigin([super.record]);

  @override
  String get collectionName => collectionNameAuthOrigins;

  @override
  String get modelName => 'AuthOrigin';

  /// Fingerprint returns the "fingerprint" record field value.
  String fingerprint() => record.getString('fingerprint');

  /// SetFingerprint updates the "fingerprint" record field value.
  void setFingerprint(String fingerprint) => record.set('fingerprint', fingerprint);
}

/// NewAuthOrigin instantiates and returns a new blank *AuthOrigin model.
///
/// Example usage:
///
///	origin := core.NewOrigin(app)
///	origin.SetRecordRef(user.Id)
///	origin.SetCollectionRef(user.Collection().Id)
///	origin.SetFingerprint("...")
///	app.Save(origin)
AuthOrigin newAuthOrigin(App app) => AuthOrigin(newRefRecord(app, collectionNameAuthOrigins));

void registerAuthOriginHooks(BaseApp app) {
  recordRefHooks(app, collectionNameAuthOrigins, const <String>[collectionTypeAuth]);

  // delete existing auth origins on password change
  app.onRecordUpdate().bind(
    Handler<RecordEvent>(
      func: (RecordEvent e) async {
        await e.next();
        final Record r = e.record!;
        if (!r.collection().isAuth() || !hasPasswordChange(e)) return;
        try {
          await e.app.deleteAllAuthOriginsByRecord(r);
        } catch (err) {
          e.app.logger().warn('Failed to delete all previous auth origin fingerprints', <Object?>[
            'error',
            err,
            'recordId',
            r.id,
            'collectionId',
            r.collection().id,
          ]);
        }
      },
      priority: 99,
    ),
  );
}

extension AppAuthOrigins on BaseApp {
  /// FindAllAuthOriginsByRecord returns all AuthOrigin models linked to the provided auth record (in DESC order).
  List<AuthOrigin> findAllAuthOriginsByRecord(Record authRecord) =>
      findRefsByRecord(collectionNameAuthOrigins, authRecord).map(AuthOrigin.new).toList();

  /// FindAllAuthOriginsByCollection returns all AuthOrigin models linked to the provided collection (in DESC order).
  List<AuthOrigin> findAllAuthOriginsByCollection(Collection collection) => findRefs(
    collectionNameAuthOrigins,
    <String, Object?>{'collectionRef': collection.id},
  ).map(AuthOrigin.new).toList();

  /// FindAuthOriginById returns a single AuthOrigin model by its id.
  AuthOrigin findAuthOriginById(String id) =>
      AuthOrigin(findRef(collectionNameAuthOrigins, <String, Object?>{'id': id}));

  /// FindAuthOriginByRecordAndFingerprint returns a single AuthOrigin model
  /// by its authRecord relation and fingerprint.
  AuthOrigin findAuthOriginByRecordAndFingerprint(Record authRecord, String fingerprint) => AuthOrigin(
    findRef(collectionNameAuthOrigins, <String, Object?>{...refsOf(authRecord), 'fingerprint': fingerprint}),
  );

  /// DeleteAllAuthOriginsByRecord deletes all AuthOrigin models associated with the provided record.
  ///
  /// Throws a combined error with the failed deletes.
  Future<void> deleteAllAuthOriginsByRecord(Record authRecord) =>
      deleteRefs(findRefsByRecord(collectionNameAuthOrigins, authRecord));
}
