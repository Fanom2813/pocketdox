// Ported from: apis/record_auth_impersonate.go
import '../core/base.dart';
import '../core/event_request.dart';
import '../core/record_model.dart';
import '../core/record_tokens.dart';
import '../forms/form_data.dart';
import '../tools/validation/validation.dart' as validation;
import 'record_auth.dart';
import 'record_auth_response.dart';

// note: for now allow superusers but it may change in the future to allow access
// also to users with "Manage API" rule access depending on the use cases that will arise
Future<void> recordAuthImpersonate(RequestEvent e) async {
  if (!e.hasSuperuserAuth()) throw e.forbiddenError();

  final Collection collection = findAuthCollection(e);

  final Record record;
  try {
    record = e.app.findRecordById(collection, e.pathValue('id'));
  } on Exception catch (err) {
    throw e.notFoundError('', err);
  }

  // the optional custom token duration in seconds
  final int duration;
  try {
    duration = FormData.of(e).integer('duration');
  } on Exception catch (err) {
    throw e.badRequestError('An error occurred while loading the submitted data.', err);
  }
  try {
    validation.validateAll(<validation.Field>[
      validation.Field('duration', duration, const <validation.Rule>[validation.Min(0)]),
    ]);
  } on Exception catch (err) {
    throw e.badRequestError('An error occurred while validating the submitted data.', err);
  }

  final String token;
  try {
    token = record.newStaticAuthToken(Duration(seconds: duration));
  } on Exception catch (err) {
    throw e.internalServerError('Failed to generate static auth token', err);
  }

  await recordAuthResponse(e, record, '', null, token: token);
}
