// Dart only: the child process of test/native/open_files_test.dart. It prints the soft limit of open files before
// and after raiseOpenFiles().
import 'package:pocketdox/src/native/bindings.dart';

void main() {
  final int before = openFiles();
  final int after = raiseOpenFiles();
  print('$before $after');
}
