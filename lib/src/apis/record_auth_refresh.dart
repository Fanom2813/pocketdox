// Ported from: apis/record_auth_refresh.go
import 'dart:async';

import '../core/events.dart';
import '../core/record_model.dart';
import '../core/record_tokens.dart';
import '../tools/cast.dart';
import 'middlewares.dart';
import 'record_auth.dart';
import 'record_auth_response.dart';

FutureOr<void> recordAuthRefresh(RequestEvent e) {
  final Record? record = e.auth;
  if (record == null) throw e.notFoundError('Missing auth record context.');

  final RecordAuthRefreshRequestEvent event = RecordAuthRefreshRequestEvent(e)
    ..collection = record.collection()
    ..record = record;

  return e.app.onRecordAuthRefreshRequest().trigger(event, (RecordAuthRefreshRequestEvent e) {
    String token = getAuthTokenFromRequest(e);

    // skip token renewal if the token's payload doesn't explicitly allow it (e.g. impersonate tokens)
    if (toBool(unverifiedClaims(token)[tokenClaimRefreshable])) {
      try {
        token = e.record!.newAuthToken();
      } on Exception catch (err) {
        throw e.internalServerError('Failed to refresh auth token.', err);
      }
    }

    return recordAuthResponse(e, e.record!, '', null, token: token);
  });
}
