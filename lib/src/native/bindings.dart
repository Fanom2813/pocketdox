/// Raw bindings of native/pd_js.c and native/pd_shared.c.
library;

import 'dart:ffi';

import 'package:ffi/ffi.dart';

final class JsTask extends Struct {
  @Int32()
  external int state;
  @Int32()
  external int op;
  external Pointer<Uint8> data;
  @Int64()
  external int len;
  external Pointer<Uint8> bytes;
  @Int64()
  external int bytesLen;
  @Int32()
  external int dataKind;
}

@Native<Pointer<Void> Function(Int64, Int64)>(symbol: 'pd_js_new')
external Pointer<Void> jsNew(int limitMs, int memoryMb);
@Native<Void Function(Pointer<Void>)>(symbol: 'pd_js_free')
external void jsFree(Pointer<Void> js);
@Native<
  Pointer<JsTask> Function(
    Pointer<Void>,
    Int32,
    Pointer<Uint8>,
    Int64,
    Pointer<Uint8>,
    Int64,
  )
>(symbol: 'pd_js_start')
external Pointer<JsTask> jsStart(
  Pointer<Void> js,
  int kind,
  Pointer<Uint8> a,
  int alen,
  Pointer<Uint8> b,
  int blen,
);
@Native<
  Int32 Function(Pointer<Void>, Pointer<JsTask>, Int32, Pointer<Uint8>, Int64)
>(symbol: 'pd_js_resume')
external int jsResume(
  Pointer<Void> js,
  Pointer<JsTask> task,
  int kind,
  Pointer<Uint8> data,
  int len,
);
@Native<Pointer<JsTask> Function(Pointer<Void>)>(symbol: 'pd_js_ready')
external Pointer<JsTask> jsReady(Pointer<Void> js);
@Native<Void Function(Pointer<JsTask>)>(symbol: 'pd_js_task_free')
external void jsTaskFree(Pointer<JsTask> task);
@Native<Int32 Function(Pointer<Void>)>(symbol: 'pd_js_pending', isLeaf: true)
external int jsPending(Pointer<Void> js);
@Native<Int32 Function(Pointer<Void>)>(symbol: 'pd_js_unhandled', isLeaf: true)
external int jsUnhandled(Pointer<Void> js);
@Native<Pointer<Int64> Function(Pointer<Void>, Pointer<Int64>)>(symbol: 'pd_js_released', isLeaf: true)
external Pointer<Int64> jsReleased(Pointer<Void> js, Pointer<Int64> count);
@Native<Int64 Function(Pointer<Void>)>(symbol: 'pd_js_memory')
external int jsMemory(Pointer<Void> js);
@Native<Void Function(Pointer<Void>)>(symbol: 'pd_js_gc')
external void jsGc(Pointer<Void> js);

@Native<Pointer<Int64> Function(Int32)>(symbol: 'pd_counter', isLeaf: true)
external Pointer<Int64> counterAt(int slot);
@Native<Int64 Function(Int32, Int64)>(symbol: 'pd_counter_add', isLeaf: true)
external int counterAdd(int slot, int value);

@Native<Int32 Function(Int64)>(symbol: 'pd_gate_slot', isLeaf: true)
external int gateSlot(int file);
@Native<Int64 Function(Int32, Int64)>(symbol: 'pd_gate_acquire')
external int gateAcquire(int slot, int waitMicros);
@Native<Void Function(Int32, Int64)>(symbol: 'pd_gate_release', isLeaf: true)
external void gateRelease(int slot, int token);

@Native<Void Function(Pointer<Void>)>(symbol: 'pd_free', isLeaf: true)
external void pdFree(Pointer<Void> p);
@Native<Pointer<Uint8> Function(Pointer<Utf8>, Int64, Pointer<Int64>)>(
  symbol: 'pd_store_get',
)
external Pointer<Uint8> storeGet(Pointer<Utf8> key, int len, Pointer<Int64> n);
@Native<
  Int32 Function(
    Pointer<Utf8>,
    Int64,
    Pointer<Uint8>,
    Int64,
    Int32,
    Pointer<Uint8>,
    Int64,
  )
>(symbol: 'pd_store_set')
external int storeSet(
  Pointer<Utf8> key,
  int len,
  Pointer<Uint8> value,
  int valueLen,
  int mode,
  Pointer<Uint8> old,
  int oldLen,
);
@Native<Int32 Function(Pointer<Utf8>, Int64)>(symbol: 'pd_store_remove')
external int storeRemove(Pointer<Utf8> key, int len);
@Native<Pointer<Uint8> Function(Pointer<Utf8>, Int64, Pointer<Int64>)>(
  symbol: 'pd_store_keys',
)
external Pointer<Uint8> storeKeys(
  Pointer<Utf8> prefix,
  int len,
  Pointer<Int64> n,
);

@Native<Pointer<Void> Function(Pointer<Void>, Pointer<NativeFunction<Void Function(Pointer<Void>)>>)>(
  symbol: 'pd_watch_new',
)
external Pointer<Void> watchNew(Pointer<Void> db, Pointer<NativeFunction<Void Function(Pointer<Void>)>> interrupt);
@Native<Void Function(Pointer<Void>, Int64)>(symbol: 'pd_watch_set', isLeaf: true)
external void watchSet(Pointer<Void> watch, int ms);
@Native<Void Function(Pointer<Void>)>(symbol: 'pd_watch_free')
external void watchFree(Pointer<Void> watch);

/// The soft limit of open files of the process, -1 when it is not known.
@Native<Int64 Function()>(symbol: 'pd_open_files', isLeaf: true)
external int openFiles();

/// Raises the soft limit of open files to the hard one (like Go does at start) and gives the new soft limit.
@Native<Int64 Function()>(symbol: 'pd_raise_open_files', isLeaf: true)
external int raiseOpenFiles();

/// The function of the SQLite library that package:sqlite3 bundles.
@Native<Void Function(Pointer<Void>)>(
  symbol: 'sqlite3_interrupt',
  assetId: 'package:sqlite3/src/ffi/libsqlite3.g.dart',
)
external void sqliteInterrupt(Pointer<Void> db);

@Native<Pointer<Uint8> Function()>(symbol: 'pd_ui', isLeaf: true)
external Pointer<Uint8> uiData();

// The functions of SQLite for native/pd_logs.c. Dart only takes their addresses.
@Native<Int Function(Pointer<Char>, Pointer<Pointer<Void>>, Int, Pointer<Char>)>(symbol: 'sqlite3_open_v2', assetId: 'package:sqlite3/src/ffi/libsqlite3.g.dart')
external int _sqliteOpenV2(Pointer<Char> a, Pointer<Pointer<Void>> b, int c, Pointer<Char> d);
@Native<Int Function(Pointer<Void>)>(symbol: 'sqlite3_close_v2', assetId: 'package:sqlite3/src/ffi/libsqlite3.g.dart')
external int _sqliteCloseV2(Pointer<Void> a);
@Native<Int Function(Pointer<Void>, Pointer<Char>, Int, Pointer<Pointer<Void>>, Pointer<Pointer<Char>>)>(symbol: 'sqlite3_prepare_v2', assetId: 'package:sqlite3/src/ffi/libsqlite3.g.dart')
external int _sqlitePrepareV2(Pointer<Void> a, Pointer<Char> b, int c, Pointer<Pointer<Void>> d, Pointer<Pointer<Char>> e);
@Native<Int Function(Pointer<Void>, Int, Pointer<Char>, Int, Pointer<Void>)>(symbol: 'sqlite3_bind_text', assetId: 'package:sqlite3/src/ffi/libsqlite3.g.dart')
external int _sqliteBindText(Pointer<Void> a, int b, Pointer<Char> c, int d, Pointer<Void> e);
@Native<Int Function(Pointer<Void>, Int, Int64)>(symbol: 'sqlite3_bind_int64', assetId: 'package:sqlite3/src/ffi/libsqlite3.g.dart')
external int _sqliteBindInt64(Pointer<Void> a, int b, int c);
@Native<Int Function(Pointer<Void>)>(symbol: 'sqlite3_step', assetId: 'package:sqlite3/src/ffi/libsqlite3.g.dart')
external int _sqliteStep(Pointer<Void> a);
@Native<Int Function(Pointer<Void>)>(symbol: 'sqlite3_reset', assetId: 'package:sqlite3/src/ffi/libsqlite3.g.dart')
external int _sqliteReset(Pointer<Void> a);
@Native<Int Function(Pointer<Void>)>(symbol: 'sqlite3_finalize', assetId: 'package:sqlite3/src/ffi/libsqlite3.g.dart')
external int _sqliteFinalize(Pointer<Void> a);
@Native<Pointer<Char> Function(Pointer<Void>)>(symbol: 'sqlite3_errmsg', assetId: 'package:sqlite3/src/ffi/libsqlite3.g.dart')
external Pointer<Char> _sqliteErrmsg(Pointer<Void> a);

/// In the order of `Sqlite` in native/pd_logs.c.
final List<Pointer<Void>> sqliteFunctions = <Pointer<Void>>[
  Native.addressOf<NativeFunction<Int Function(Pointer<Char>, Pointer<Pointer<Void>>, Int, Pointer<Char>)>>(_sqliteOpenV2).cast(),
  Native.addressOf<NativeFunction<Int Function(Pointer<Void>)>>(_sqliteCloseV2).cast(),
  Native.addressOf<NativeFunction<Int Function(Pointer<Void>, Pointer<Char>, Int, Pointer<Pointer<Void>>, Pointer<Pointer<Char>>)>>(_sqlitePrepareV2).cast(),
  Native.addressOf<NativeFunction<Int Function(Pointer<Void>, Int, Pointer<Char>, Int, Pointer<Void>)>>(_sqliteBindText).cast(),
  Native.addressOf<NativeFunction<Int Function(Pointer<Void>, Int, Int64)>>(_sqliteBindInt64).cast(),
  Native.addressOf<NativeFunction<Int Function(Pointer<Void>)>>(_sqliteStep).cast(),
  Native.addressOf<NativeFunction<Int Function(Pointer<Void>)>>(_sqliteReset).cast(),
  Native.addressOf<NativeFunction<Int Function(Pointer<Void>)>>(_sqliteFinalize).cast(),
  Native.addressOf<NativeFunction<Pointer<Char> Function(Pointer<Void>)>>(_sqliteErrmsg).cast(),
];

@Native<Pointer<Void> Function(Pointer<Utf8>, Int32, Pointer<Pointer<Void>>)>(symbol: 'pd_logs_open', isLeaf: true)
external Pointer<Void> logsOpen(Pointer<Utf8> path, int gate, Pointer<Pointer<Void>> sqlite);
@Native<Int64 Function(Pointer<Void>, Pointer<Uint8>, Int64, Int64)>(symbol: 'pd_logs_add', isLeaf: true)
external int logsAdd(Pointer<Void> logs, Pointer<Uint8> data, int len, int rows);
@Native<Int32 Function(Pointer<Void>, Int64)>(symbol: 'pd_logs_done', isLeaf: true)
external int logsDone(Pointer<Void> logs, int n);
@Native<Void Function(Pointer<Void>)>(symbol: 'pd_logs_close', isLeaf: true)
external void logsClose(Pointer<Void> logs);
@Native<Int64 Function()>(symbol: 'pd_logs_closing', isLeaf: true)
external int logsClosing();
