// Ported from: core/otp_model.go
// Ported from: core/otp_query.go
import '../tools/hook/hook.dart';
import 'base.dart';
import 'errors.dart';
import 'events.dart';
import 'record_model.dart';
import 'record_model_auth.dart';
import 'record_ref.dart';

const String collectionNameOTPs = '_otps';

/// OTP defines a Record proxy for working with the otps collection.
class OTP extends RecordRefProxy {
  OTP([super.record]);

  @override
  String get collectionName => collectionNameOTPs;

  @override
  String get modelName => 'otp';

  /// SentTo returns the "sentTo" record field value.
  ///
  /// It could be any string value (email, phone, message app id, etc.)
  /// and usually is used as part of the auth flow to update the verified
  /// user state in case for example the sentTo value matches with the user record email.
  String sentTo() => record.getString('sentTo');

  /// SetSentTo updates the "sentTo" record field value.
  void setSentTo(String val) => record.set('sentTo', val);

  /// HasExpired checks if the otp is expired, aka. whether it has been
  /// more than maxElapsed time since its creation.
  bool hasExpired(Duration maxElapsed) => DateTime.now().difference(created().time()) > maxElapsed;
}

/// NewOTP instantiates and returns a new blank *OTP model.
///
/// Example usage:
///
///	otp := core.NewOTP(app)
///	otp.SetRecordRef(user.Id)
///	otp.SetCollectionRef(user.Collection().Id)
///	otp.SetPassword(security.RandomStringWithAlphabet(6, "1234567890"))
///	app.Save(otp)
OTP newOTP(App app) => OTP(newRefRecord(app, collectionNameOTPs));

void registerOTPHooks(BaseApp app) {
  recordRefHooks(app, collectionNameOTPs, const <String>[collectionTypeAuth]);

  // run on every hour to cleanup expired otp sessions
  addCleanupJob(app, '__pbOTPCleanup__', 'OTP', () => app.deleteExpiredOTPs());

  // delete all OTPs on tokenKey change
  app.onRecordUpdateExecute().bind(
    Handler<RecordEvent>(
      func: (RecordEvent e) async {
        await e.next();
        final Record r = e.record!;
        if (!r.collection().isAuth() || r.original().isNew() || r.original().tokenKey() == r.tokenKey()) return;
        try {
          await e.app.deleteAllOTPsByRecord(r);
        } catch (err) {
          throw AppError(
            '[${r.collection().name}] failed to delete all previous OTPs for record "${r.id}": $err',
            err,
          );
        }
      },
      priority: 99,
    ),
  );
}

extension AppOTPs on BaseApp {
  /// FindAllOTPsByRecord returns all OTP models linked to the provided auth record.
  List<OTP> findAllOTPsByRecord(Record authRecord) =>
      findRefsByRecord(collectionNameOTPs, authRecord).map(OTP.new).toList();

  /// FindAllOTPsByCollection returns all OTP models linked to the provided collection.
  List<OTP> findAllOTPsByCollection(Collection collection) =>
      findRefs(collectionNameOTPs, <String, Object?>{'collectionRef': collection.id}).map(OTP.new).toList();

  /// FindOTPById returns a single OTP model by its id.
  OTP findOTPById(String id) => OTP(findRef(collectionNameOTPs, <String, Object?>{'id': id}));

  /// DeleteAllOTPsByRecord deletes all OTP models associated with the provided record.
  ///
  /// Throws a combined error with the failed deletes.
  Future<void> deleteAllOTPsByRecord(Record authRecord) => deleteRefs(findRefsByRecord(collectionNameOTPs, authRecord));

  /// DeleteExpiredOTPs deletes the expired OTPs for all auth collections.
  Future<void> deleteExpiredOTPs() =>
      deleteExpiredRefs(collectionNameOTPs, (Collection c) => c.otp.durationTime());
}
