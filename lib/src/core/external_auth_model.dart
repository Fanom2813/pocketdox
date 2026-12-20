// Ported from: core/external_auth_model.go
// Ported from: core/external_auth_query.go
import '../tools/auth/auth.dart' as auth;
import '../tools/dbx/dbx.dart';
import '../tools/hook/hook.dart';
import '../tools/validation/validation.dart' as validation;
import 'base.dart';
import 'events.dart';
import 'record_model.dart';
import 'record_model_auth.dart';
import 'record_ref.dart';

const String collectionNameExternalAuths = '_externalAuths';

/// ExternalAuth defines a Record proxy for working with the externalAuths collection.
class ExternalAuth extends RecordRefProxy {
  ExternalAuth([super.record]);

  @override
  String get collectionName => collectionNameExternalAuths;

  @override
  String get modelName => 'ExternalAuth';

  /// Provider returns the "provider" record field value.
  String provider() => record.getString('provider');

  /// SetProvider updates the "provider" record field value.
  void setProvider(String provider) => record.set('provider', provider);

  /// ProviderId returns the "providerId" record field value.
  String providerId() => record.getString('providerId');

  /// SetProviderId updates the "providerId" record field value.
  void setProviderId(String providerId) => record.set('providerId', providerId);
}

/// NewExternalAuth instantiates and returns a new blank *ExternalAuth model.
///
/// Example usage:
///
///	ea := core.NewExternalAuth(app)
///	ea.SetRecordRef(user.Id)
///	ea.SetCollectionRef(user.Collection().Id)
///	ea.SetProvider("google")
///	ea.SetProviderId("...")
///	app.Save(ea)
ExternalAuth newExternalAuth(App app) => ExternalAuth(newRefRecord(app, collectionNameExternalAuths));

void registerExternalAuthHooks(BaseApp app) {
  recordRefHooks(app, collectionNameExternalAuths, const <String>[collectionTypeAuth]);

  app.onRecordValidate(const <String>[collectionNameExternalAuths]).bind(
    Handler<RecordEvent>(
      func: (RecordEvent e) async {
        try {
          await validation.validate(e.record!.getString('provider'), <validation.Rule>[
            validation.required,
            validation.In(auth.providers.keys.toList()),
          ]);
        } on Exception catch (err) {
          throw validation.ValidationErrors(<String, Object>{'provider': err});
        }
        await e.next();
      },
      priority: 99,
    ),
  );

  // delete all pre-existing external auths on verified upgrade
  app.onRecordUpdateExecute().bind(
    Handler<RecordEvent>(
      func: (RecordEvent e) async {
        final Record r = e.record!;
        final bool hasUpgradedVerified =
            r.collection().isAuth() && r.verified() && !r.original().isNew() && !r.original().verified();
        if (!hasUpgradedVerified) return e.next();

        final App originalApp = e.app;
        try {
          await originalApp.runInTransaction((App txApp) async {
            e.app = txApp;
            final List<Record> externalAuths = txApp.findRefsByRecord(collectionNameExternalAuths, r);
            if (externalAuths.isNotEmpty) {
              await txApp.deleteRefs(externalAuths);
              // force refresh tokens reset (if not already)
              r.refreshTokenKey();
            }
            await e.next();
          });
        } finally {
          e.app = originalApp;
        }
      },
      priority: 99,
    ),
  );
}

extension AppExternalAuths on BaseApp {
  /// FindAllExternalAuthsByRecord returns all ExternalAuth models
  /// linked to the provided auth record.
  List<ExternalAuth> findAllExternalAuthsByRecord(Record authRecord) =>
      findRefsByRecord(collectionNameExternalAuths, authRecord).map(ExternalAuth.new).toList();

  /// FindAllExternalAuthsByCollection returns all ExternalAuth models
  /// linked to the provided auth collection.
  List<ExternalAuth> findAllExternalAuthsByCollection(Collection collection) => findRefs(
    collectionNameExternalAuths,
    <String, Object?>{'collectionRef': collection.id},
  ).map(ExternalAuth.new).toList();

  /// FindFirstExternalAuthByExpr returns the first available (the most recent created)
  /// ExternalAuth model that satisfies the non-nil expression.
  ExternalAuth findFirstExternalAuthByExpr(Expression expr) => ExternalAuth(
    recordQuery(collectionNameExternalAuths)
        .andWhere(not(hashExp(<String, Object?>{'providerId': ''}))) // exclude empty providerIds
        .andWhere(expr)
        .orderBy(<String>['created DESC'])
        .limit(1)
        .record(getCollectionByModelOrIdentifier(this, collectionNameExternalAuths)),
  );

  /// DeleteAllExternalAuthsByRecord deletes all ExternalAuth models associated with the provided record.
  ///
  /// Throws a combined error with the failed deletes.
  Future<void> deleteAllExternalAuthsByRecord(Record authRecord) =>
      deleteRefs(findRefsByRecord(collectionNameExternalAuths, authRecord));
}
