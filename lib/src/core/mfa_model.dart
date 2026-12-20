// Ported from: core/mfa_model.go
// Ported from: core/mfa_query.go
import '../tools/hook/hook.dart';
import 'base.dart';
import 'errors.dart';
import 'events.dart';
import 'record_model.dart';
import 'record_ref.dart';

const String mfaMethodPassword = 'password';
const String mfaMethodOAuth2 = 'oauth2';
const String mfaMethodOTP = 'otp';

const String collectionNameMFAs = '_mfas';

/// MFA defines a Record proxy for working with the mfas collection.
class MFA extends RecordRefProxy {
  MFA([super.record]);

  @override
  String get collectionName => collectionNameMFAs;

  @override
  String get modelName => 'mfa';

  /// Method returns the "method" record field value.
  String method() => record.getString('method');

  /// SetMethod updates the "method" record field value.
  void setMethod(String method) => record.set('method', method);

  /// HasExpired checks if the mfa is expired, aka. whether it has been
  /// more than maxElapsed time since its creation.
  bool hasExpired(Duration maxElapsed) => DateTime.now().difference(created().time()) > maxElapsed;
}

/// NewMFA instantiates and returns a new blank *MFA model.
///
/// Example usage:
///
///	mfa := core.NewMFA(app)
///	mfa.SetRecordRef(user.Id)
///	mfa.SetCollectionRef(user.Collection().Id)
///	mfa.SetMethod(core.MFAMethodPassword)
///	app.Save(mfa)
MFA newMFA(App app) => MFA(newRefRecord(app, collectionNameMFAs));

void registerMFAHooks(BaseApp app) {
  recordRefHooks(app, collectionNameMFAs, const <String>[collectionTypeAuth]);

  // run on every hour to cleanup expired mfa sessions
  addCleanupJob(app, '__pbMFACleanup__', 'MFA', () => app.deleteExpiredMFAs());

  // delete existing mfas on password change
  app.onRecordUpdate().bind(
    Handler<RecordEvent>(
      func: (RecordEvent e) async {
        await e.next();
        final Record r = e.record!;
        if (!r.collection().isAuth() || !hasPasswordChange(e)) return;
        try {
          await e.app.deleteAllMFAsByRecord(r);
        } catch (err) {
          throw AppError(
            '[${r.collection().name}] failed to delete all previous MFAs for record "${r.id}": $err',
            err,
          );
        }
      },
      priority: 99,
    ),
  );
}

extension AppMFAs on BaseApp {
  /// FindAllMFAsByRecord returns all MFA models linked to the provided auth record.
  List<MFA> findAllMFAsByRecord(Record authRecord) =>
      findRefsByRecord(collectionNameMFAs, authRecord).map(MFA.new).toList();

  /// FindAllMFAsByCollection returns all MFA models linked to the provided collection.
  List<MFA> findAllMFAsByCollection(Collection collection) =>
      findRefs(collectionNameMFAs, <String, Object?>{'collectionRef': collection.id}).map(MFA.new).toList();

  /// FindMFAById returns a single MFA model by its id.
  MFA findMFAById(String id) => MFA(findRef(collectionNameMFAs, <String, Object?>{'id': id}));

  /// DeleteAllMFAsByRecord deletes all MFA models associated with the provided record.
  ///
  /// Throws a combined error with the failed deletes.
  Future<void> deleteAllMFAsByRecord(Record authRecord) => deleteRefs(findRefsByRecord(collectionNameMFAs, authRecord));

  /// DeleteExpiredMFAs deletes the expired MFAs for all auth collections.
  Future<void> deleteExpiredMFAs() =>
      deleteExpiredRefs(collectionNameMFAs, (Collection c) => c.mfa.durationTime());
}
