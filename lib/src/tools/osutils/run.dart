// Ported from: tools/osutils/run.go
import 'dart:io';

import 'package:path/path.dart' as p;

/// Loosely checks if the current program was started from source, with
/// `dart run` (Go checks for "go run"). A built program has its own executable.
bool isProbablyGoRun() {
  final String name = p.basenameWithoutExtension(Platform.resolvedExecutable);
  return name == 'dart' || name == 'dartvm';
}
