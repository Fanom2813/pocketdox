// Ported from: apis/record_auth_refresh.go
import 'dart:async';

import 'package:pocketdox/app/http/middleware/auth.middleware.dart';
import 'package:pocketdox/app/services/record_auth.service.dart';
import 'package:pocketdox/app/services/record_auth_response.service.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/core/record_tokens.dart';
import 'package:pocketdox/src/tools/cast.dart';

/// POST /api/collections/{collection}/auth-refresh
abstract final class AuthRefreshController {
  static FutureOr<void> store(RequestEvent e) {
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
}
