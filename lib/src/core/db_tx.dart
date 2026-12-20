// Ported from: core/db_tx.go
import 'dart:async';

import '../tools/dbx/dbx.dart';
import 'base.dart';
import 'errors.dart';

extension AppTx on BaseApp {
  /// RunInTransaction wraps fn into a transaction for the regular app database.
  ///
  /// It is safe to nest runInTransaction calls as long as you use the callback's txApp.
  Future<T> runInTransaction<T>(FutureOr<T> Function(App txApp) fn) => _runInTransaction(fn, false);

  /// AuxRunInTransaction wraps fn into a transaction for the auxiliary app database.
  ///
  /// It is safe to nest runInTransaction calls as long as you use the callback's txApp.
  Future<T> auxRunInTransaction<T>(FutureOr<T> Function(App txApp) fn) => _runInTransaction(fn, true);

  Future<T> _runInTransaction<T>(FutureOr<T> Function(App txApp) fn, bool isForAuxDB) async {
    final DbExecutor? current = isForAuxDB ? auxTx : mainTx;
    // run as part of the already existing transaction
    if (current != null) return fn(this);

    TxAppInfo? info;
    late final T result;
    Object? txErr;
    StackTrace? txStack;
    try {
      result = await writeDb(aux: isForAuxDB).transaction((DbExecutor tx) {
        info = TxAppInfo(this, isForAuxDB);
        return fn(BaseApp.forTransaction(this, tx, info!));
      });
    } catch (e, st) {
      txErr = e;
      txStack = st;
    }

    // execute all after event calls on transaction complete
    final Object? afterErr = await info?.runAfterFuncs(txErr);
    final Object? err = joinErrors(<Object?>[txErr, afterErr]);
    if (err != null) Error.throwWithStackTrace(err, txStack ?? StackTrace.current);
    return result;
  }
}

/// TxAppInfo represents an active transaction context associated to an existing app instance.
class TxAppInfo {
  TxAppInfo(this.parent, this.isForAuxDB);

  final BaseApp parent;
  final bool isForAuxDB;
  final List<FutureOr<void> Function(Object? txErr)> _afterFuncs = <FutureOr<void> Function(Object? txErr)>[];

  /// OnComplete registers the provided callback that will be invoked
  /// once the related transaction ends (either completes successfully or rollbacked with an error).
  ///
  /// The callback receives the transaction error (if any) as its argument.
  /// Any additional errors thrown by the onComplete callbacks will be
  /// joined together with txErr when returning the final transaction result.
  void onComplete(FutureOr<void> Function(Object? txErr) fn) => _afterFuncs.add(fn);

  /// Gives the joined errors of the callbacks, or null.
  ///
  /// note: can be called only once because txAppInfo is cleared
  Future<Object?> runAfterFuncs(Object? txErr) async {
    final List<Object> errs = <Object>[];
    for (final FutureOr<void> Function(Object? txErr) call in _afterFuncs) {
      try {
        final FutureOr<void> r = call(txErr);
        if (r is Future<void>) await r;
      } catch (e) {
        errs.add(e);
      }
    }
    _afterFuncs.clear();
    if (errs.isEmpty) return null;
    final Object joined = joinErrors(errs)!;
    return AppError('transaction afterFunc errors: $joined', joined);
  }
}
