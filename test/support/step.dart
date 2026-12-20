// Not a port of an upstream file: Go sub-tests (t.Run) that share state with their parent test run as
// steps of one Dart test (Dart groups cannot share an async-created app), so a failure names the step.
import 'dart:async';

import 'package:test/test.dart';

Future<void> step(String name, FutureOr<void> Function() body) async {
  try {
    await body();
  } on TestFailure catch (e) {
    throw TestFailure('[$name] ${e.message}');
  }
}
