// Ported from: core/syscall.go
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

typedef _ExecvC = Int32 Function(Pointer<Utf8>, Pointer<Pointer<Utf8>>);
typedef _ExecvDart = int Function(Pointer<Utf8>, Pointer<Pointer<Utf8>>);

/// Replaces the process with [path]. It only returns when that fails, with an exception.
Never execve(String path, List<String> args) {
  final _ExecvDart execv = DynamicLibrary.process().lookupFunction<_ExecvC, _ExecvDart>('execv');
  final List<String> all = <String>[path, ...args];
  final Pointer<Pointer<Utf8>> argv = malloc<Pointer<Utf8>>(all.length + 1);
  for (int i = 0; i < all.length; i++) {
    argv[i] = all[i].toNativeUtf8();
  }
  argv[all.length] = nullptr;
  execv(argv[0], argv);
  throw ProcessException(path, args, 'execv failed');
}
