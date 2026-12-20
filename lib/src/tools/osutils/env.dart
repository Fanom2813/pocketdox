// Dart only: Dart cannot change its own environment, so os.Setenv writes to this copy.
import 'dart:io';

/// The environment variables of the process. Changes are seen by this isolate only.
final Map<String, String> environment = <String, String>{...Platform.environment};

/// The value of the variable [name], empty when it is not set.
String getenv(String name) => name == '' ? '' : environment[name] ?? '';
