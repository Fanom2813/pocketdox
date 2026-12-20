// Dart only: typed reads of a submitted form. Go fills the form structs by reflection.
import 'package:dox_core/dox_core.dart' show BodyKind;

import '../core/errors.dart';
import '../core/event_request.dart';
import '../core/json_load.dart';
import '../tools/cast.dart';

class FormData {
  /// With [strict] a value of another type is an error, like in a JSON body. The values of other bodies
  /// are text in which numbers and bools are already converted ("123" is 123), so they are turned back.
  FormData(this._body, {this.strict = false});

  /// The body of the request of [e].
  factory FormData.of(RequestEvent e) =>
      FormData(e.bindBody(), strict: e.request.requestBody.kind == BodyKind.json);

  final Map<String, Object?> _body;
  final bool strict;

  String string(String key) {
    final Object? v = _body[key];
    if (v is String) return v;
    if (strict || v == null || v is Map) return JsonObject(_body).string(key, '');
    // the first one of a repeated key
    return toStringValue(v is List<Object?> ? v.firstOrNull : v);
  }

  int integer(String key) {
    final Object? v = _body[key];
    if (strict || v is! String) return JsonObject(_body).integer(key, 0);
    return v == '' ? 0 : int.tryParse(v) ?? (throw AppError('cannot read "$key": invalid number'));
  }

  Map<String, Object?> map(String key) => JsonObject(_body).object(key)?.map ?? <String, Object?>{};
}
