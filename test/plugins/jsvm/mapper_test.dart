// Ported from: plugins/jsvm/mapper_test.go
//
// Dart has no reflection, so the names of the scripts are written in the tables of binds*.dart and no mapper runs.
// The mapper is here to check these names.
import 'package:pocketdox/src/plugins/jsvm/binds.dart';
import 'package:pocketdox/src/plugins/jsvm/binds_events.dart';
import 'package:pocketdox/src/plugins/jsvm/host.dart';
import 'package:test/test.dart';

/// The name of a Go field or method in scripts (Go: convertGoToJSName).
String fieldName(String name) {
  if (name == 'OAuth2') return 'oauth2';
  final int upper = RegExp(r'^[_A-Z0-9]*').stringMatch(name)!.length;
  // all uppercase eg. "JSON" -> "json"
  if (name.length == upper) return name.toLowerCase();
  // eg. "JSONField" -> "jsonField"
  if (upper > 1) return name.substring(0, upper - 1).toLowerCase() + name.substring(upper - 1);
  // eg. "GetField" -> "getField"
  return upper == 1 ? name[0].toLowerCase() + name.substring(1) : name;
}

void main() {
  test('FieldMapper', () {
    for (final (String name, String expected) in <(String, String)>[
      ('', ''),
      ('test', 'test'),
      ('Test', 'test'),
      ('miXeD', 'miXeD'),
      ('MiXeD', 'miXeD'),
      ('ResolveRequestAsJSON', 'resolveRequestAsJSON'),
      ('Variable_with_underscore', 'variable_with_underscore'),
      ('ALLCAPS', 'allcaps'),
      ('ALL_CAPS_WITH_UNDERSCORE', 'all_caps_with_underscore'),
      ('OIDCMap', 'oidcMap'),
      ('MD5', 'md5'),
      ('OAuth2', 'oauth2'),
    ]) {
      expect(fieldName(name), expected, reason: name);
    }
  });

  test('the names of the tables', () {
    final Iterable<String> names = <String>[
      ...hookBinders.keys,
      for (final HostType<Object> t in hostTypes) ...<String>[
        for (final Object? p in t.describe()['props']! as List<Object?>) '$p'.replaceFirst('~', ''),
        for (final Object? m in t.describe()['methods']! as List<Object?>) (m! as List<Object?>)[0]! as String,
      ],
    ].where((String n) => !n.startsWith('__'));
    expect(names, isNotEmpty);
    for (final String n in names) {
      expect(n, fieldName(n[0].toUpperCase() + n.substring(1)), reason: n);
    }
  });
}
