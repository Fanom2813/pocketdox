// JavaScript engine for pb_hooks: QuickJS-ng (MIT) running every script call on its own
// coroutine stack (minicoro, public domain / MIT-0).
//
// When a script calls __host(op, arg, bytes), the coroutine is suspended and control returns to
// Dart, which answers later with pd_js_resume(). So a "blocking" PocketBase call like $http.send()
// or sleep() parks only its own script, while the isolate keeps serving other requests.
// C never calls back into Dart.
//
// Dart objects are seen by scripts as references (__ref), small objects with the number that Dart knows the
// object by. When the last use of one is gone, its number is in the list of pd_js_released().
//
// The scope (__scope) is one JavaScript value per running script, that also follows the script through its
// promises. The hooks keep the app of the event there.
#if !defined(_WIN32) && !defined(_GNU_SOURCE)
#define _GNU_SOURCE
#endif
// (QuickJS-ng v0.18.0 with one change, marked with "PocketDox:")
#include "third_party/quickjs-ng/quickjs-amalgam.c"

#define MINICORO_IMPL
#define MCO_NO_DEBUG
#include "third_party/minicoro/minicoro.h"

#ifdef _WIN32
#include <windows.h>
#define PD_API __declspec(dllexport)
#else
#include <sys/mman.h>
#include <time.h>
#define PD_API __attribute__((visibility("default")))
#endif

#define PD_STACK (1024 * 1024) // reserved address space, only touched pages use memory
#define PD_JS_STACK (PD_STACK - 96 * 1024)
#define PD_POOL_MAX 32

// PD_SCRIPT is PD_EVAL with top level await, and can be an ES module. PD_JOBS runs the waiting promise reactions.
enum { PD_EVAL = 0, PD_CALL = 1, PD_SCRIPT = 2, PD_JOBS = 3 };
enum { PD_DONE = 0, PD_FAILED = 1, PD_HOST = 2, PD_PARKED = 3 };
// PD_REPLY_VALUE is a value in the binary format, PD_REPLY_JSON the text of a JSON value.
enum { PD_REPLY_VALUE = 0, PD_REPLY_ERROR = 1, PD_REPLY_STRING = 2, PD_REPLY_BYTES = 3, PD_REPLY_ABORT = 4, PD_REPLY_JSON = 5 };

// What a task gives to Dart: a value in the binary format, or (an error only) JSON text.
enum { PD_DATA_BIN = 0, PD_DATA_JSON = 1 };

// Added to the op of a host call that has to be answered at once (see pd_module_load).
#define PD_NO_WAIT (1 << 17)

typedef struct PdTask PdTask;

// A growing buffer.
typedef struct {
  uint8_t *p;
  size_t len, cap;
} PdBuf;

// A live reference, in a hash table by its number.
typedef struct PdRef {
  int64_t id;
  void *obj;
  struct PdRef *next;
  // The plain values of a record as the host sent them (a map in the binary format). Scripts read a few of them,
  // so they are only turned into JavaScript values when a script asks, see __snapGet.
  uint8_t *snap;
  uint32_t snap_len;
} PdRef;

#ifndef PD_GC_THRESHOLD
#define PD_GC_THRESHOLD (4u << 20)
#endif
#define PD_ATOM_KEY 31
#define PD_ATOM_SLOTS 256

typedef struct {
  JSRuntime *rt;
  JSContext *ctx;
  int64_t limit_ms, deadline;
  int loading; // inside of the module loader
  PdTask *current;
  PdTask *ready_head, *ready_tail; // parked tasks whose promise settled
  void *pool[PD_POOL_MAX];
  int pooled;
  JSValue scope; // of the running script
  int64_t epoch; // see __tick
  JSClassID ref_class;
  PdRef **refs;
  size_t ref_count, ref_size;
  int64_t *released;
  size_t released_count, released_size;
  JSValue *unhandled; // rejected promises that nobody handles
  size_t unhandled_count, unhandled_size;
  PdBuf out; // what the running task gives to Dart. Dart reads it before anything else runs.
  PdBuf ops; // the calls that wait, as the items of a list
  uint32_t ops_count;
  int wire; // the encoder is running
  JSClassID marker_class;
  JSValue state_tpl;
  JSAtom a_toJSON, a_state, a_tick, a_props, a_snap, a_snapTick, a_group, a_o, a_i, a_v, a_lon, a_lat, a_m, a_s;
  JSValue b_bytes, b_proto, b_wrap, b_fn, b_group, b_decoders; // see __bind
  struct { char *name; size_t n; JSValue proto; } *types;
  size_t type_count, type_cap;
  // Atoms of the keys of decoded maps and of handler names: the records of a collection share their keys.
  struct { uint8_t len; char key[PD_ATOM_KEY]; JSAtom atom; } atoms[PD_ATOM_SLOTS];
  uint32_t polls;
} PdJs;

// The first fields are read directly by Dart (see lib/src/native/js_engine.dart).
struct PdTask {
  int32_t state;
  int32_t op;
  const uint8_t *data; // UTF-8 JSON of the host argument, the result, or the error text
  int64_t len;
  const uint8_t *bytes; // optional binary argument
  int64_t bytes_len;
  int32_t data_kind; // PD_DATA_BIN or PD_DATA_JSON
  // private
  int kind;
  char *a, *b;
  size_t alen, blen;
  const uint8_t *reply;
  size_t reply_len;
  int reply_kind;
  bool aborted, borrowed; // borrowed: b is memory of Dart
  int64_t spent_ms;
  struct JSStackFrame *frame;
  JSValue scope;
  uintptr_t stack_top;
  mco_coro *co;
  PdJs *js;
  PdTask *next_ready;
  JSContext *ctx;
};

static int64_t pd_now(void) {
#ifdef _WIN32
  return (int64_t)GetTickCount64();
#else
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return (int64_t)t.tv_sec * 1000 + t.tv_nsec / 1000000;
#endif
}

static int pd_interrupt(JSContext *ctx, void *opaque) {
  PdJs *p = opaque;
  (void)ctx;
  if (p->current && p->current->aborted) return 1;
  // (the clock is read on every 8th poll only)
  return p->limit_ms > 0 && (++p->polls & 7) == 0 && pd_now() > p->deadline;
}

// ---- stacks: reused between calls, with an unmapped guard page at the low end

static void *pd_stack_alloc(size_t size, void *user) {
  PdJs *p = user;
  if (p->pooled > 0) return p->pool[--p->pooled];
#ifdef _WIN32
  return VirtualAlloc(NULL, size, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);
#else
  void *m = mmap(NULL, size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
  return m == MAP_FAILED ? NULL : m;
#endif
}

static void pd_stack_unmap(void *ptr, size_t size) {
#ifdef _WIN32
  (void)size;
  VirtualFree(ptr, 0, MEM_RELEASE);
#else
  munmap(ptr, size);
#endif
}

static size_t pd_stack_size; // the same for every coroutine

static void pd_stack_free(void *ptr, size_t size, void *user) {
  PdJs *p = user;
  pd_stack_size = size;
  if (p->pooled < PD_POOL_MAX) p->pool[p->pooled++] = ptr;
  else pd_stack_unmap(ptr, size);
}

// ---- scope

static JSValue pd_scope_dup(JSContext *ctx) {
  PdJs *p = JS_GetContextOpaque(ctx);
  return p ? JS_DupValue(ctx, p->scope) : JS_UNDEFINED;
}

// Makes scope the current one and returns the one before.
static JSValue pd_scope_swap(JSContext *ctx, JSValue scope) {
  PdJs *p = JS_GetContextOpaque(ctx);
  JSValue old = p->scope;
  p->scope = scope;
  return old;
}

// __scope() reads the scope, __scope(v) sets it and returns the one before.
static JSValue pd_scope(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv) {
  (void)self;
  return argc ? pd_scope_swap(ctx, JS_DupValue(ctx, argv[0])) : pd_scope_dup(ctx);
}

// __tick() gives a number that changes when other code ran since the last call. __tick(1) changes it.
static JSValue pd_tick(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv) {
  PdJs *p = JS_GetContextOpaque(ctx);
  (void)self, (void)argv;
  if (argc) p->epoch++;
  return JS_NewInt64(ctx, p->epoch);
}

// ---- references

static PdRef **pd_ref_slot(PdJs *p, int64_t id) {
  PdRef **s = &p->refs[((uint64_t)id * 0x9E3779B97F4A7C15ull >> 32) & (p->ref_size - 1)];
  while (*s && (*s)->id != id) s = &(*s)->next;
  return s;
}

static void pd_ref_grow(PdJs *p) {
  PdRef **old = p->refs;
  size_t n = p->ref_size;
  p->ref_size = n ? n * 2 : 64;
  p->refs = calloc(p->ref_size, sizeof(PdRef *));
  for (size_t i = 0; i < n; i++) {
    for (PdRef *r = old[i], *next; r; r = next) {
      next = r->next;
      r->next = NULL;
      *pd_ref_slot(p, r->id) = r;
    }
  }
  free(old);
}

static void pd_ref_finalizer(JSRuntime *rt, JSValueConst v) {
  PdJs *p = JS_GetRuntimeOpaque(rt);
  PdRef *r = JS_GetOpaque(v, p->ref_class);
  if (!r) return;
  PdRef **s = pd_ref_slot(p, r->id);
  if (*s) *s = r->next;
  p->ref_count--;
  if (p->released_count == p->released_size) {
    p->released_size = p->released_size ? p->released_size * 2 : 64;
    p->released = realloc(p->released, p->released_size * sizeof(int64_t));
  }
  p->released[p->released_count++] = r->id;
  free(r->snap);
  free(r);
}

static JSValue pd_ref_obj(JSContext *ctx, PdJs *p, int64_t id, JSValueConst proto) {
  PdRef *r = *pd_ref_slot(p, id);
  if (r) return JS_DupValue(ctx, JS_MKPTR(JS_TAG_OBJECT, r->obj));
  JSValue o = JS_NewObjectProtoClass(ctx, proto, p->ref_class);
  if (JS_IsException(o)) return o;
  if (p->ref_count >= p->ref_size) pd_ref_grow(p);
  r = malloc(sizeof(PdRef));
  *r = (PdRef){id, JS_VALUE_GET_PTR(o), NULL, NULL, 0};
  *pd_ref_slot(p, id) = r;
  p->ref_count++;
  JS_SetOpaque(o, r);
  return o;
}

// __ref(id) gives the object of a reference if there is one, __ref(id, proto) makes it.
static JSValue pd_ref(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv) {
  PdJs *p = JS_GetContextOpaque(ctx);
  int64_t id;
  (void)self;
  if (JS_ToInt64(ctx, &id, argv[0])) return JS_EXCEPTION;
  if (argc < 2) {
    PdRef *r = *pd_ref_slot(p, id);
    return r ? JS_DupValue(ctx, JS_MKPTR(JS_TAG_OBJECT, r->obj)) : JS_UNDEFINED;
  }
  return pd_ref_obj(ctx, p, id, argv[1]);
}

// __refId(v) gives the number of a reference, else undefined.
static JSValue pd_ref_id(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv) {
  PdJs *p = JS_GetContextOpaque(ctx);
  (void)self, (void)argc;
  PdRef *r = JS_GetOpaque(argv[0], p->ref_class);
  return r ? JS_NewInt64(ctx, r->id) : JS_UNDEFINED;
}

// ---- text and bytes

static JSValue pd_utf8(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv) {
  size_t n;
  (void)self, (void)argc;
  const char *s = JS_ToCStringLen(ctx, &n, argv[0]);
  if (!s) return JS_EXCEPTION;
  JSValue v = JS_NewUint8ArrayCopy(ctx, (const uint8_t *)s, n);
  JS_FreeCString(ctx, s);
  return v;
}

static JSValue pd_text(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv) {
  size_t n;
  (void)self, (void)argc;
  uint8_t *b = JS_GetUint8Array(ctx, &n, argv[0]);
  return b ? JS_NewStringLen(ctx, (const char *)b, n) : JS_EXCEPTION;
}

// __compile(source, file) runs a script and gives its value. For the modules of require().
static JSValue pd_compile(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv) {
  size_t n;
  (void)self, (void)argc;
  const char *s = JS_ToCStringLen(ctx, &n, argv[0]), *f = s ? JS_ToCString(ctx, argv[1]) : NULL;
  JSValue v = f ? JS_Eval(ctx, s, n, f, JS_EVAL_TYPE_GLOBAL) : JS_EXCEPTION;
  JS_FreeCString(ctx, f);
  JS_FreeCString(ctx, s);
  return v;
}

// ---- ES modules
//
// __module('name', base, name) finds the file of an import, __module('source', file) gives its code and
// __module('meta', file, meta) fills import.meta. QuickJS asks for them in the middle of linking, when its
// module list is not complete, so no other script may run meanwhile: host calls have to answer at once.

static JSValue pd_module_call(JSContext *ctx, const char *what, const char *a, JSValueConst b) {
  PdJs *p = JS_GetContextOpaque(ctx);
  JSValue g = JS_GetGlobalObject(ctx), f = JS_GetPropertyStr(ctx, g, "__module");
  JSValue args[3] = {JS_NewString(ctx, what), JS_NewString(ctx, a), JS_DupValue(ctx, b)};
  p->loading++;
  JSValue v = JS_Call(ctx, f, JS_UNDEFINED, 3, (JSValueConst *)args);
  p->loading--;
  for (int i = 0; i < 3; i++) JS_FreeValue(ctx, args[i]);
  JS_FreeValue(ctx, f);
  JS_FreeValue(ctx, g);
  return v;
}

static char *pd_module_name(JSContext *ctx, const char *base, const char *name, void *opaque) {
  (void)opaque;
  JSValue n = JS_NewString(ctx, name), v = pd_module_call(ctx, "name", base, n);
  JS_FreeValue(ctx, n);
  const char *s = JS_IsException(v) ? NULL : JS_ToCString(ctx, v);
  char *r = s ? js_strdup(ctx, s) : NULL;
  JS_FreeCString(ctx, s);
  JS_FreeValue(ctx, v);
  return r;
}

// Compiles a module. The result is a JS_TAG_MODULE value that belongs to the context.
static JSValue pd_module_compile(JSContext *ctx, const char *src, size_t n, const char *file) {
  JSValue v = JS_Eval(ctx, src, n, file, JS_EVAL_TYPE_MODULE | JS_EVAL_FLAG_COMPILE_ONLY);
  if (JS_IsException(v)) return v;
  JSValue meta = JS_GetImportMeta(ctx, JS_VALUE_GET_PTR(v));
  JSValue r = JS_IsException(meta) ? meta : pd_module_call(ctx, "meta", file, meta);
  JS_FreeValue(ctx, meta);
  if (JS_IsException(r)) {
    JS_FreeValue(ctx, v);
    return r;
  }
  JS_FreeValue(ctx, r);
  return v;
}

static JSModuleDef *pd_module_load(JSContext *ctx, const char *file, void *opaque) {
  (void)opaque;
  size_t n;
  JSValue src = pd_module_call(ctx, "source", file, JS_UNDEFINED);
  const char *s = JS_IsException(src) ? NULL : JS_ToCStringLen(ctx, &n, src);
  JSValue v = s ? pd_module_compile(ctx, s, n, file) : JS_EXCEPTION;
  JS_FreeCString(ctx, s);
  JS_FreeValue(ctx, src);
  if (JS_IsException(v)) return NULL;
  JSModuleDef *m = JS_VALUE_GET_PTR(v);
  JS_FreeValue(ctx, v);
  return m;
}

// Code is a module when it is no valid script, and has one of the two words that only a module can have.
static bool pd_is_module(JSContext *ctx, const char *src, size_t n) {
  if (!strstr(src, "import") && !strstr(src, "export")) return false;
  JSValue v = JS_Eval(ctx, src, n, "<check>", JS_EVAL_TYPE_GLOBAL | JS_EVAL_FLAG_ASYNC | JS_EVAL_FLAG_COMPILE_ONLY);
  bool yes = JS_IsException(v);
  if (yes) JS_FreeValue(ctx, JS_GetException(ctx));
  JS_FreeValue(ctx, v);
  return yes;
}

static JSValue pd_js_is_module(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv) {
  size_t n;
  (void)self, (void)argc;
  const char *s = JS_ToCStringLen(ctx, &n, argv[0]);
  if (!s) return JS_EXCEPTION;
  bool yes = pd_is_module(ctx, s, n);
  JS_FreeCString(ctx, s);
  return JS_NewBool(ctx, yes);
}

// __import(file) gives the promise of a module, for require().
static JSValue pd_import(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv) {
  (void)self, (void)argc;
  const char *f = JS_ToCString(ctx, argv[0]);
  JSValue v = f ? JS_LoadModule(ctx, f, f, JS_UNDEFINED) : JS_EXCEPTION;
  JS_FreeCString(ctx, f);
  return v;
}

// ---- rejected promises that nobody handles

static void pd_rejection(JSContext *ctx, JSValueConst promise, JSValueConst reason, bool handled, void *opaque) {
  PdJs *p = opaque;
  (void)reason;
  if (handled) {
    for (size_t i = 0; i < p->unhandled_count; i++) {
      if (JS_VALUE_GET_PTR(p->unhandled[i]) != JS_VALUE_GET_PTR(promise)) continue;
      JS_FreeValue(ctx, p->unhandled[i]);
      p->unhandled[i] = p->unhandled[--p->unhandled_count];
      return;
    }
    return;
  }
  if (p->unhandled_count == p->unhandled_size) {
    p->unhandled_size = p->unhandled_size ? p->unhandled_size * 2 : 8;
    p->unhandled = realloc(p->unhandled, p->unhandled_size * sizeof(JSValue));
  }
  p->unhandled[p->unhandled_count++] = JS_DupValue(ctx, promise);
}

// __unhandled() takes the list of their reasons.
static JSValue pd_unhandled(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv) {
  PdJs *p = JS_GetContextOpaque(ctx);
  (void)self, (void)argc, (void)argv;
  JSValue a = JS_NewArray(ctx);
  size_t n = p->unhandled_count;
  JSValue *list = p->unhandled;
  p->unhandled = NULL;
  p->unhandled_count = p->unhandled_size = 0;
  for (size_t i = 0; i < n; i++) {
    JS_SetPropertyUint32(ctx, a, (uint32_t)i, JS_PromiseResult(ctx, list[i]));
    JS_FreeValue(ctx, list[i]);
  }
  free(list);
  return a;
}

// ---- switching

// Suspend the running script. QuickJS keeps the top frame and the stack limit in the runtime, so
// both are saved per task: other tasks run on the same runtime meanwhile.
static void pd_yield(PdTask *t) {
  PdJs *p = t->js;
  t->frame = p->rt->current_stack_frame;
  t->scope = p->scope;
  mco_yield(t->co);
  p->scope = t->scope;
  t->scope = JS_UNDEFINED;
  p->rt->current_stack_frame = t->frame;
  p->rt->stack_top = t->stack_top;
  update_stack_limit(p->rt);
}

// ---- the binary value format (see lib/src/native/js_engine.dart, which has the same tags)
//
// Little endian. A value is a tag and its payload:
//   0 null, 1 false, 2 true, 3 int64, 4 float64, 5 string (u32 length, UTF-8), 6 list (u32 count, values),
//   7 map (u32 count, then u32 key length, key, value), 8 bytes (u32 length, bytes),
//   9 reference (int64 id, u32 type length, type, u8 flags, [snapshot value if flags & 1], [properties value if flags & 2]),
//   10 function of a script (int64 id), 12 date (string payload), 13 raw JSON (string payload),
//   14 geo point (float64 lon, lat), 15 time (int64 milliseconds), 16 error (string message, string stack, value),
//   17 Dart object that a script holds (int64 id).
// Dart objects have more tags than scripts can send, and the other way round.
enum {
  PD_T_NULL = 0, PD_T_FALSE, PD_T_TRUE, PD_T_INT, PD_T_F64, PD_T_STR, PD_T_LIST, PD_T_MAP, PD_T_BYTES, PD_T_REF,
  PD_T_FUNC, PD_T_11, PD_T_DATE, PD_T_JSONRAW, PD_T_GEO, PD_T_TIME, PD_T_ERROR, PD_T_OBJ
};

static void pd_reserve(PdBuf *b, size_t n) {
  if (b->len + n <= b->cap) return;
  size_t c = b->cap ? b->cap * 2 : 4096;
  while (c < b->len + n) c *= 2;
  b->p = realloc(b->p, c);
  b->cap = c;
}
static void pd_u8(PdBuf *b, uint8_t v) { pd_reserve(b, 1); b->p[b->len++] = v; }
static void pd_u32(PdBuf *b, uint32_t v) { pd_reserve(b, 4); memcpy(b->p + b->len, &v, 4); b->len += 4; }
static void pd_i64(PdBuf *b, int64_t v) { pd_reserve(b, 8); memcpy(b->p + b->len, &v, 8); b->len += 8; }
static void pd_f64(PdBuf *b, double v) { pd_reserve(b, 8); memcpy(b->p + b->len, &v, 8); b->len += 8; }
static void pd_raw(PdBuf *b, const void *s, size_t n) { pd_reserve(b, n); memcpy(b->p + b->len, s, n); b->len += n; }

// ---- JavaScript -> binary. Like JSON.stringify: toJSON methods, no undefined in maps, null in lists.

static int pd_enc(JSContext *ctx, PdJs *p, PdBuf *b, JSValueConst v, int depth, bool raw);

// A string, with its length.
static int pd_enc_text(JSContext *ctx, PdBuf *b, JSValueConst v) {
  size_t n;
  const char *s = JS_ToCStringLen(ctx, &n, v);
  if (!s) return -1;
  pd_u32(b, (uint32_t)n);
  pd_raw(b, s, n);
  JS_FreeCString(ctx, s);
  return 0;
}

static int pd_get_i64(JSContext *ctx, JSValueConst o, JSAtom a, int64_t *out) {
  JSValue v = JS_GetProperty(ctx, o, a);
  int r = JS_IsException(v) ? -1 : JS_ToInt64(ctx, out, v);
  JS_FreeValue(ctx, v);
  return r;
}

static int pd_enc_marker(JSContext *ctx, PdJs *p, PdBuf *b, JSValueConst v, int depth) {
  int kind = (int)(intptr_t)JS_GetOpaque(v, p->marker_class);
  JSValue o = JS_GetProperty(ctx, v, p->a_o);
  int rc = 0;
  int64_t n;
  JSValue x;
  switch (kind) {
    case 'r':
    case 'f':
      rc = pd_get_i64(ctx, o, p->a_i, &n);
      if (rc == 0) { pd_u8(b, kind == 'r' ? PD_T_OBJ : PD_T_FUNC); pd_i64(b, n); }
      break;
    case 'j':
    case 'd':
      x = JS_GetProperty(ctx, o, p->a_v);
      pd_u8(b, kind == 'j' ? PD_T_JSONRAW : PD_T_DATE);
      rc = pd_enc_text(ctx, b, x);
      JS_FreeValue(ctx, x);
      break;
    case 't':
      rc = pd_get_i64(ctx, o, p->a_v, &n);
      if (rc == 0) { pd_u8(b, PD_T_TIME); pd_i64(b, n); }
      break;
    case 'g': {
      double lon = 0, lat = 0;
      x = JS_GetProperty(ctx, o, p->a_lon);
      rc = JS_ToFloat64(ctx, &lon, x);
      JS_FreeValue(ctx, x);
      x = JS_GetProperty(ctx, o, p->a_lat);
      if (rc == 0) rc = JS_ToFloat64(ctx, &lat, x);
      JS_FreeValue(ctx, x);
      if (rc == 0) { pd_u8(b, PD_T_GEO); pd_f64(b, lon); pd_f64(b, lat); }
      break;
    }
    case 'x':
      pd_u8(b, PD_T_ERROR);
      x = JS_GetProperty(ctx, o, p->a_m);
      rc = pd_enc_text(ctx, b, x);
      JS_FreeValue(ctx, x);
      if (rc == 0) {
        x = JS_GetProperty(ctx, o, p->a_s);
        rc = pd_enc_text(ctx, b, x);
        JS_FreeValue(ctx, x);
      }
      if (rc == 0) {
        x = JS_GetProperty(ctx, o, p->a_v);
        int r2 = pd_enc(ctx, p, b, x, depth + 1, false);
        if (r2 == 1) pd_u8(b, PD_T_NULL);
        rc = r2 < 0 ? -1 : 0;
        JS_FreeValue(ctx, x);
      }
      break;
    default:
      pd_u8(b, PD_T_NULL);
  }
  JS_FreeValue(ctx, o);
  return rc;
}

// 0: written, 1: nothing to write (undefined), -1: exception. raw: the toJSON of v has been called already.
static int pd_enc(JSContext *ctx, PdJs *p, PdBuf *b, JSValueConst v, int depth, bool raw) {
  int tag = JS_VALUE_GET_TAG(v);
  if (tag == JS_TAG_INT) { pd_u8(b, PD_T_INT); pd_i64(b, JS_VALUE_GET_INT(v)); return 0; }
  if (tag == JS_TAG_FLOAT64) {
    double d = JS_VALUE_GET_FLOAT64(v);
    if (d != d || d - d != 0) pd_u8(b, PD_T_NULL);
    else if (d == (double)(int64_t)d && d > -9.2e18 && d < 9.2e18) { pd_u8(b, PD_T_INT); pd_i64(b, (int64_t)d); }
    else { pd_u8(b, PD_T_F64); pd_f64(b, d); }
    return 0;
  }
  if (JS_IsString(v)) { pd_u8(b, PD_T_STR); return pd_enc_text(ctx, b, v); }
  if (JS_IsNull(v)) { pd_u8(b, PD_T_NULL); return 0; }
  if (JS_IsBool(v)) { pd_u8(b, JS_VALUE_GET_BOOL(v) ? PD_T_TRUE : PD_T_FALSE); return 0; }
  if (JS_IsBigInt(v)) {
    int64_t n;
    if (JS_ToBigInt64(ctx, &n, v)) return -1;
    pd_u8(b, PD_T_INT);
    pd_i64(b, n);
    return 0;
  }
  if (!JS_IsObject(v)) return 1;
  if (depth > 100) {
    JS_ThrowTypeError(ctx, "Converting circular structure to JSON");
    return -1;
  }
  PdRef *ref = JS_GetOpaque(v, p->ref_class);
  if (ref) { pd_u8(b, PD_T_OBJ); pd_i64(b, ref->id); return 0; }
  if (JS_GetClassID(v) == p->marker_class) return pd_enc_marker(ctx, p, b, v, depth);
  if (!raw) {
    JSValue f = JS_GetProperty(ctx, v, p->a_toJSON);
    if (JS_IsException(f)) return -1;
    if (JS_IsFunction(ctx, f)) {
      JSValue r = JS_Call(ctx, f, v, 0, NULL);
      JS_FreeValue(ctx, f);
      if (JS_IsException(r)) return -1;
      int rc = pd_enc(ctx, p, b, r, depth + 1, true);
      JS_FreeValue(ctx, r);
      return rc;
    }
    JS_FreeValue(ctx, f);
    if (JS_IsFunction(ctx, v)) return 1;
  }
  if (JS_GetTypedArrayType(v) == JS_TYPED_ARRAY_UINT8) {
    size_t n;
    uint8_t *s = JS_GetUint8Array(ctx, &n, v);
    if (!s) return -1;
    pd_u8(b, PD_T_BYTES);
    pd_u32(b, (uint32_t)n);
    pd_raw(b, s, n);
    return 0;
  }
  bool array = JS_IsArray(v);
  if (!array && JS_IsProxy(v)) {
    JSValue t = JS_DupValue(ctx, v);
    while (JS_IsProxy(t)) {
      JSValue n = JS_GetProxyTarget(ctx, t);
      JS_FreeValue(ctx, t);
      t = n;
    }
    array = JS_IsArray(t);
    JS_FreeValue(ctx, t);
  }
  if (array) {
    int64_t n;
    if (JS_GetLength(ctx, v, &n)) return -1;
    pd_u8(b, PD_T_LIST);
    pd_u32(b, (uint32_t)n);
    for (int64_t i = 0; i < n; i++) {
      JSValue x = JS_GetPropertyUint32(ctx, v, (uint32_t)i);
      if (JS_IsException(x)) return -1;
      int rc = pd_enc(ctx, p, b, x, depth + 1, false);
      JS_FreeValue(ctx, x);
      if (rc < 0) return -1;
      if (rc == 1) pd_u8(b, PD_T_NULL);
    }
    return 0;
  }
  JSPropertyEnum *tab;
  uint32_t n;
  if (JS_GetOwnPropertyNames(ctx, &tab, &n, v, JS_GPN_STRING_MASK | JS_GPN_ENUM_ONLY)) return -1;
  pd_u8(b, PD_T_MAP);
  size_t at = b->len;
  pd_u32(b, 0);
  uint32_t count = 0;
  int result = 0;
  for (uint32_t i = 0; i < n; i++) {
    JSValue x = JS_GetProperty(ctx, v, tab[i].atom);
    if (JS_IsException(x)) { result = -1; break; }
    size_t mark = b->len, kn;
    const char *k = JS_AtomToCStringLen(ctx, &kn, tab[i].atom);
    if (!k) { JS_FreeValue(ctx, x); result = -1; break; }
    pd_u32(b, (uint32_t)kn);
    pd_raw(b, k, kn);
    JS_FreeCString(ctx, k);
    int rc = pd_enc(ctx, p, b, x, depth + 1, false);
    JS_FreeValue(ctx, x);
    if (rc < 0) { result = -1; break; }
    if (rc == 1) b->len = mark; else count++;
  }
  JS_FreePropertyEnum(ctx, tab, n);
  if (result == 0) memcpy(b->p + at, &count, 4);
  return result;
}

static int pd_enc_top(JSContext *ctx, PdJs *p, PdBuf *b, JSValueConst v) {
  p->wire++;
  int rc = pd_enc(ctx, p, b, v, 0, false);
  p->wire--;
  return rc;
}

// ---- binary -> JavaScript

typedef struct {
  const uint8_t *p;
  size_t len, pos;
  uint8_t *own; // a copy of the message, see pd_own
  bool record; // the last reference was a record
} PdRd;

// The message is in memory of Dart that is valid until Dart answers again. Everything that can run other
// scripts (they can wait, and Dart answers them) has to keep a copy first.
static void pd_own(PdRd *r) {
  if (r->own) return;
  r->own = malloc(r->len + 1);
  memcpy(r->own, r->p, r->len);
  r->own[r->len] = 0;
  r->p = r->own;
}

static JSValue pd_bad(JSContext *ctx) { return JS_ThrowInternalError(ctx, "bad message of the host"); }

static bool pd_rd_u32(PdRd *r, uint32_t *v) {
  if (r->pos + 4 > r->len) return false;
  memcpy(v, r->p + r->pos, 4);
  r->pos += 4;
  return true;
}
static bool pd_rd_i64(PdRd *r, int64_t *v) {
  if (r->pos + 8 > r->len) return false;
  memcpy(v, r->p + r->pos, 8);
  r->pos += 8;
  return true;
}

static JSValue pd_dec(JSContext *ctx, PdJs *p, PdRd *r, int depth);

// A text of the message: u32 length and the bytes.
static bool pd_rd_text(PdRd *r, const char **s, uint32_t *n) {
  if (!pd_rd_u32(r, n) || r->pos + *n > r->len) return false;
  *s = (const char *)r->p + r->pos;
  r->pos += *n;
  return true;
}

static JSValue pd_call_bound(JSContext *ctx, PdRd *r, JSValueConst f, int argc, JSValueConst *argv) {
  pd_own(r);
  return JS_Call(ctx, f, JS_UNDEFINED, argc, argv);
}

// The prototype of the references of a type. The first time a script has to ask Dart for it.
static JSValue pd_type_proto(JSContext *ctx, PdJs *p, PdRd *r, const char *name, uint32_t n) {
  for (size_t i = 0; i < p->type_count; i++) {
    if (p->types[i].n == n && memcmp(p->types[i].name, name, n) == 0) return p->types[i].proto;
  }
  char *copy = malloc(n + 1);
  memcpy(copy, name, n);
  copy[n] = 0;
  JSValue nm = JS_NewStringLen(ctx, copy, n);
  JSValue pr = pd_call_bound(ctx, r, p->b_proto, 1, (JSValueConst *)&nm);
  JS_FreeValue(ctx, nm);
  if (JS_IsException(pr)) {
    free(copy);
    return pr;
  }
  if (p->type_count == p->type_cap) {
    p->type_cap = p->type_cap ? p->type_cap * 2 : 32;
    p->types = realloc(p->types, p->type_cap * sizeof(*p->types));
  }
  p->types[p->type_count].name = copy;
  p->types[p->type_count].n = n;
  p->types[p->type_count++].proto = pr;
  return pr;
}

// The state of a reference for the script (see state() in bridge.js).
static JSValue pd_state(JSContext *ctx, PdJs *p, JSValueConst o) {
  JSValue st = JS_GetProperty(ctx, o, p->a_state);
  if (JS_IsObject(st)) return st;
  JS_FreeValue(ctx, st);
  // (every state has the same five properties: the objects are made from the shape of the first one)
  if (JS_IsUndefined(p->state_tpl)) {
    p->state_tpl = JS_NewObject(ctx);
    JS_SetProperty(ctx, p->state_tpl, p->a_tick, JS_NewInt32(ctx, -1));
    JS_SetProperty(ctx, p->state_tpl, p->a_props, JS_NULL);
    JS_SetProperty(ctx, p->state_tpl, p->a_snap, JS_NULL);
    JS_SetProperty(ctx, p->state_tpl, p->a_snapTick, JS_NewInt32(ctx, -1));
    JS_SetProperty(ctx, p->state_tpl, p->a_group, JS_NULL);
  }
  JSProperty init[5];
  memset(init, 0, sizeof(init));
  init[0].u.value = JS_NewInt32(ctx, -1);
  init[1].u.value = JS_NULL;
  init[2].u.value = JS_NULL;
  init[3].u.value = JS_NewInt32(ctx, -1);
  init[4].u.value = JS_NULL;
  st = JS_NewObjectFromShape(ctx, js_dup_shape(JS_VALUE_GET_OBJ(p->state_tpl)->shape), JS_CLASS_OBJECT, init);
  if (JS_IsException(st)) return st;
  JS_DefinePropertyValue(ctx, o, p->a_state, JS_DupValue(ctx, st), JS_PROP_WRITABLE | JS_PROP_CONFIGURABLE);
  return st;
}

static JSValue pd_dec_ref(JSContext *ctx, PdJs *p, PdRd *r, int depth) {
  int64_t id;
  const char *name;
  uint32_t n;
  if (!pd_rd_i64(r, &id) || !pd_rd_text(r, &name, &n) || r->pos >= r->len) return pd_bad(ctx);
  uint8_t flags = r->p[r->pos++];
  bool wrapped = (n == 10 && !memcmp(name, "FieldsList", 10)) || (n == 13 && !memcmp(name, "RequestHeader", 13)) ||
    (n == 14 && !memcmp(name, "ResponseHeader", 14));
  JSValue o;
  bool record = n == 6 && !memcmp(name, "Record", 6);
  if (wrapped) {
    JSValue a[2] = {JS_NewInt64(ctx, id), JS_NewStringLen(ctx, name, n)};
    o = pd_call_bound(ctx, r, p->b_wrap, 2, (JSValueConst *)a);
    JS_FreeValue(ctx, a[1]);
  } else {
    JSValue proto = pd_type_proto(ctx, p, r, name, n);
    if (JS_IsException(proto)) return proto;
    o = pd_ref_obj(ctx, p, id, proto);
  }
  if (JS_IsException(o)) return o;
  if (flags) {
    JSValue st = pd_state(ctx, p, o);
    if (flags & 1) {
      // the length of the snapshot and the snapshot
      uint32_t sn;
      if (!pd_rd_u32(r, &sn) || r->pos + sn > r->len) { JS_FreeValue(ctx, st); JS_FreeValue(ctx, o); return pd_bad(ctx); }
      PdRef *ref = JS_GetOpaque(o, p->ref_class);
      if (ref) {
        if (ref->snap_len < sn) {
          free(ref->snap);
          ref->snap = malloc(sn);
        }
        memcpy(ref->snap, r->p + r->pos, sn);
        ref->snap_len = sn;
      }
      r->pos += sn;
      JS_SetProperty(ctx, st, p->a_snap, JS_NULL);
      JS_SetProperty(ctx, st, p->a_snapTick, JS_NewInt64(ctx, p->epoch));
    }
    if (flags & 2) {
      JSValue s = pd_dec(ctx, p, r, depth + 1);
      if (JS_IsException(s)) { JS_FreeValue(ctx, st); JS_FreeValue(ctx, o); return s; }
      JS_SetProperty(ctx, st, p->a_props, s);
      JS_SetProperty(ctx, st, p->a_tick, JS_NewInt64(ctx, p->epoch));
    }
    JS_FreeValue(ctx, st);
  }
  r->record = record;
  return o;
}

// The atom of a key, from a small table (the caller frees it).
static JSAtom pd_atom(JSContext *ctx, PdJs *p, const char *key, size_t n) {
  if (n == 0 || n > PD_ATOM_KEY) return JS_NewAtomLen(ctx, key, n);
  uint32_t h = 2166136261u;
  for (size_t i = 0; i < n; i++) h = (h ^ (uint8_t)key[i]) * 16777619u;
  __typeof__(p->atoms[0]) *e = &p->atoms[h & (PD_ATOM_SLOTS - 1)];
  if (e->len == n && memcmp(e->key, key, n) == 0) return JS_DupAtom(ctx, e->atom);
  JSAtom a = JS_NewAtomLen(ctx, key, n);
  if (e->len) JS_FreeAtom(ctx, e->atom);
  e->len = (uint8_t)n;
  memcpy(e->key, key, n);
  e->atom = JS_DupAtom(ctx, a);
  return a;
}

// A special kind: a function of the script makes the object of {key: value}.
static JSValue pd_dec_kind(JSContext *ctx, PdJs *p, PdRd *r, const char *kind, JSValue arg) {
  if (JS_IsException(arg)) return arg;
  JSAtom ka = pd_atom(ctx, p, kind, strlen(kind));
  JSValue f = JS_GetProperty(ctx, p->b_decoders, ka);
  JS_FreeAtom(ctx, ka);
  JSValue v = JS_IsFunction(ctx, f) ? pd_call_bound(ctx, r, f, 1, (JSValueConst *)&arg) : JS_UNDEFINED;
  JS_FreeValue(ctx, f);
  JS_FreeValue(ctx, arg);
  return v;
}

static JSValue pd_obj1(JSContext *ctx, JSAtom key, JSValue v) {
  JSValue o = JS_NewObject(ctx);
  JS_DefinePropertyValue(ctx, o, key, v, JS_PROP_C_W_E);
  return o;
}

static JSValue pd_dec(JSContext *ctx, PdJs *p, PdRd *r, int depth) {
  if (r->pos >= r->len || depth > 200) return pd_bad(ctx);
  uint8_t tag = r->p[r->pos++];
  int64_t i;
  uint32_t n;
  const char *s;
  switch (tag) {
    case PD_T_NULL: return JS_NULL;
    case PD_T_FALSE: return JS_FALSE;
    case PD_T_TRUE: return JS_TRUE;
    case PD_T_INT:
      if (!pd_rd_i64(r, &i)) return pd_bad(ctx);
      return JS_NewInt64(ctx, i);
    case PD_T_F64: {
      double d;
      if (r->pos + 8 > r->len) return pd_bad(ctx);
      memcpy(&d, r->p + r->pos, 8);
      r->pos += 8;
      return JS_NewFloat64(ctx, d);
    }
    case PD_T_STR:
      if (!pd_rd_text(r, &s, &n)) return pd_bad(ctx);
      return JS_NewStringLen(ctx, s, n);
    case PD_T_LIST: {
      if (!pd_rd_u32(r, &n)) return pd_bad(ctx);
      JSValue a = JS_NewArray(ctx);
      uint32_t records = 0;
      for (uint32_t k = 0; k < n; k++) {
        bool ref = r->pos < r->len && r->p[r->pos] == PD_T_REF;
        JSValue x = pd_dec(ctx, p, r, depth + 1);
        if (JS_IsException(x)) { JS_FreeValue(ctx, a); return x; }
        if (ref && r->record) records++;
        JS_SetPropertyUint32(ctx, a, k, x);
      }
      // the records of a list are read together, see snapshot() in api.js
      if (records > 1 && !JS_IsUndefined(p->b_group)) {
        pd_own(r);
        JSValue g = JS_Call(ctx, p->b_group, JS_UNDEFINED, 1, (JSValueConst *)&a);
        if (JS_IsException(g)) { JS_FreeValue(ctx, a); return g; }
        JS_FreeValue(ctx, g);
      }
      r->record = false;
      return a;
    }
    case PD_T_MAP: {
      if (!pd_rd_u32(r, &n)) return pd_bad(ctx);
      JSValue o = JS_NewObject(ctx);
      for (uint32_t k = 0; k < n; k++) {
        uint32_t kn;
        const char *key;
        if (!pd_rd_text(r, &key, &kn)) { JS_FreeValue(ctx, o); return pd_bad(ctx); }
        JSAtom a = pd_atom(ctx, p, key, kn);
        JSValue x = pd_dec(ctx, p, r, depth + 1);
        if (JS_IsException(x)) { JS_FreeAtom(ctx, a); JS_FreeValue(ctx, o); return x; }
        JS_DefinePropertyValue(ctx, o, a, x, JS_PROP_C_W_E);
        JS_FreeAtom(ctx, a);
      }
      r->record = false;
      return o;
    }
    case PD_T_BYTES: {
      if (!pd_rd_text(r, &s, &n)) return pd_bad(ctx);
      JSValue u = JS_NewUint8ArrayCopy(ctx, (const uint8_t *)s, n);
      if (JS_IsException(u) || JS_IsUndefined(p->b_bytes)) return u;
      JSValue v = JS_Call(ctx, p->b_bytes, JS_UNDEFINED, 1, (JSValueConst *)&u);
      JS_FreeValue(ctx, u);
      return v;
    }
    case PD_T_REF: return pd_dec_ref(ctx, p, r, depth);
    case PD_T_FUNC: {
      if (!pd_rd_i64(r, &i)) return pd_bad(ctx);
      JSValue a = JS_NewInt64(ctx, i), v = pd_call_bound(ctx, r, p->b_fn, 1, (JSValueConst *)&a);
      return v;
    }
    case PD_T_DATE:
    case PD_T_JSONRAW:
      if (!pd_rd_text(r, &s, &n)) return pd_bad(ctx);
      return pd_dec_kind(ctx, p, r, tag == PD_T_DATE ? "d" : "j", pd_obj1(ctx, p->a_v, JS_NewStringLen(ctx, s, n)));
    case PD_T_GEO: {
      double g[2];
      if (r->pos + 16 > r->len) return pd_bad(ctx);
      memcpy(g, r->p + r->pos, 16);
      r->pos += 16;
      JSValue o = JS_NewObject(ctx);
      JS_DefinePropertyValue(ctx, o, p->a_lon, JS_NewFloat64(ctx, g[0]), JS_PROP_C_W_E);
      JS_DefinePropertyValue(ctx, o, p->a_lat, JS_NewFloat64(ctx, g[1]), JS_PROP_C_W_E);
      return pd_dec_kind(ctx, p, r, "g", o);
    }
    case PD_T_TIME:
      if (!pd_rd_i64(r, &i)) return pd_bad(ctx);
      return pd_dec_kind(ctx, p, r, "t", pd_obj1(ctx, p->a_v, JS_NewInt64(ctx, i)));
  }
  return pd_bad(ctx);
}

// A whole message.
static JSValue pd_decode(JSContext *ctx, PdJs *p, const uint8_t *data, size_t len) {
  PdRd r = {data, len, 0, NULL, false};
  JSValue v = pd_dec(ctx, p, &r, 0);
  free(r.own);
  return v;
}

// ---- messages to Dart

// Takes the place of the message of a task: the text is kept in the buffer of the engine until Dart has read it.
static void pd_message_simple_error(PdTask *t, const char *msg) {
  PdBuf *b = &t->js->out;
  b->len = 0;
  pd_u8(b, PD_T_MAP);
  pd_u32(b, 1);
  pd_u32(b, 7);
  pd_raw(b, "message", 7);
  pd_u8(b, PD_T_STR);
  pd_u32(b, (uint32_t)strlen(msg));
  pd_raw(b, msg, strlen(msg));
  t->data_kind = PD_DATA_BIN;
  t->data = b->p;
  t->len = (int64_t)b->len;
}

// {message, stack, value} of what a script threw. A string (JSON text) is fine too.
static void pd_set_error(PdTask *t) {
  JSContext *ctx = t->ctx;
  PdJs *p = t->js;
  JSValue e = JS_GetException(ctx);
  JSValue g = JS_GetGlobalObject(ctx), f = JS_GetPropertyStr(ctx, g, "__error");
  JSValue r = JS_UNDEFINED;
  if (JS_IsFunction(ctx, f)) r = JS_Call(ctx, f, JS_UNDEFINED, 1, (JSValueConst *)&e);
  bool done = false;
  if (JS_IsString(r)) {
    size_t n = 0;
    const char *s = JS_ToCStringLen(ctx, &n, r);
    if (s) {
      p->out.len = 0;
      pd_raw(&p->out, s, n);
      t->data_kind = PD_DATA_JSON;
      t->data = p->out.p;
      t->len = (int64_t)n;
      JS_FreeCString(ctx, s);
      done = true;
    }
  } else if (JS_IsObject(r)) {
    p->out.len = 0;
    if (pd_enc_top(ctx, p, &p->out, r) == 0) {
      t->data_kind = PD_DATA_BIN;
      t->data = p->out.p;
      t->len = (int64_t)p->out.len;
      done = true;
    }
  }
  JS_FreeValue(ctx, JS_GetException(ctx));
  if (!done) {
    JSValue m = JS_ToString(ctx, e);
    const char *q = JS_IsException(m) ? NULL : JS_ToCString(ctx, m);
    pd_message_simple_error(t, q ? q : "script error");
    JS_FreeCString(ctx, q);
    JS_FreeValue(ctx, m);
    JS_FreeValue(ctx, JS_GetException(ctx));
  }
  JS_FreeValue(ctx, r);
  JS_FreeValue(ctx, f);
  JS_FreeValue(ctx, g);
  JS_FreeValue(ctx, e);
}

static JSValue pd_abort(JSContext *ctx) {
  JS_ThrowInternalError(ctx, "interrupted");
  JS_SetUncatchableError(ctx, ctx->rt->current_exception);
  return JS_EXCEPTION;
}

// Gives the message in p->out to Dart and waits for its answer. A script gets the value of the answer.
static JSValue pd_send(JSContext *ctx, PdJs *p, PdTask *t, int32_t op, bool wrap_bytes) {
  t->state = PD_HOST;
  t->op = op | (p->loading ? PD_NO_WAIT : 0);
  t->data_kind = PD_DATA_BIN;
  t->data = p->out.len ? p->out.p : NULL;
  t->len = (int64_t)p->out.len;
  pd_yield(t);
  const char *r = (const char *)t->reply;
  switch (t->reply_kind) {
    case PD_REPLY_VALUE:
      return t->reply_len ? pd_decode(ctx, p, t->reply, t->reply_len) : JS_UNDEFINED;
    case PD_REPLY_JSON:
      return t->reply_len ? JS_ParseJSON(ctx, r, t->reply_len, "<host>") : JS_UNDEFINED;
    case PD_REPLY_STRING:
      return JS_NewStringLen(ctx, r ? r : "", t->reply_len);
    case PD_REPLY_BYTES: {
      JSValue u = JS_NewUint8ArrayCopy(ctx, t->reply, t->reply_len);
      if (!wrap_bytes || JS_IsException(u) || JS_IsUndefined(p->b_bytes)) return u;
      JSValue v = JS_Call(ctx, p->b_bytes, JS_UNDEFINED, 1, (JSValueConst *)&u);
      JS_FreeValue(ctx, u);
      return v;
    }
    case PD_REPLY_ERROR: {
      JSValue e = pd_decode(ctx, p, t->reply, t->reply_len);
      if (JS_IsException(e)) return e;
      JSValue g = JS_GetGlobalObject(ctx), f = JS_GetPropertyStr(ctx, g, "__throw");
      JSValue v = JS_Call(ctx, f, JS_UNDEFINED, 1, (JSValueConst *)&e);
      JS_FreeValue(ctx, f);
      JS_FreeValue(ctx, g);
      JS_FreeValue(ctx, e);
      return v;
    }
    default:
      t->aborted = true;
      return pd_abort(ctx);
  }
}

// __host(op: int, arg: any, bytes?: Uint8Array | ArrayBuffer).
static JSValue pd_host(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv) {
  PdJs *p = JS_GetContextOpaque(ctx);
  // the encoder can run script code (toJSON, getters): it must not write the buffers it is reading into,
  // nor wait while the other tasks run
  if (p->wire > 0) return JS_ThrowTypeError(ctx, "a host call can not run while a value is being sent");
  PdTask *t = p->current;
  (void)self;
  if (!t) return JS_ThrowInternalError(ctx, "host call outside of a task");
  if (t->aborted) return pd_abort(ctx);
  int32_t op;
  if (JS_ToInt32(ctx, &op, argv[0])) return JS_EXCEPTION;
  p->out.len = 0;
  if (argc > 1 && pd_enc_top(ctx, p, &p->out, argv[1]) < 0) return JS_EXCEPTION;
  t->bytes = NULL;
  t->bytes_len = 0;
  if (argc > 2 && JS_IsObject(argv[2])) {
    size_t bn = 0;
    uint8_t *b = JS_GetUint8Array(ctx, &bn, argv[2]);
    if (!b) {
      JS_FreeValue(ctx, JS_GetException(ctx));
      b = JS_GetArrayBuffer(ctx, &bn, argv[2]);
    }
    if (!b) return JS_EXCEPTION;
    t->bytes = b;
    t->bytes_len = (int64_t)bn;
  }
  return pd_send(ctx, p, t, op, false);
}

// __defer(target, method, args, id) keeps a call that needs no answer. It gives the size of the calls that wait.
static JSValue pd_defer(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv) {
  PdJs *p = JS_GetContextOpaque(ctx);
  if (p->wire > 0) return JS_ThrowTypeError(ctx, "a host call can not run while a value is being sent");
  PdBuf *b = &p->ops;
  size_t mark = b->len;
  int64_t target, id;
  (void)self, (void)argc;
  if (JS_ToInt64(ctx, &target, argv[0]) || JS_ToInt64(ctx, &id, argv[3])) return JS_EXCEPTION;
  pd_u8(b, PD_T_LIST);
  pd_u32(b, 4);
  pd_u8(b, PD_T_INT);
  pd_i64(b, target);
  pd_u8(b, PD_T_STR);
  int rc = pd_enc_text(ctx, b, argv[1]);
  if (rc == 0) {
    rc = pd_enc_top(ctx, p, b, argv[2]);
    if (rc == 1) { pd_u8(b, PD_T_NULL); rc = 0; }
  }
  if (rc < 0) {
    b->len = mark;
    return JS_EXCEPTION;
  }
  pd_u8(b, PD_T_INT);
  pd_i64(b, id);
  p->ops_count++;
  return JS_NewInt64(ctx, (int64_t)b->len);
}

// The deferred calls as a list value, which empties them.
static void pd_take_ops(PdJs *p, PdBuf *out) {
  pd_u8(out, PD_T_LIST);
  pd_u32(out, p->ops_count);
  pd_raw(out, p->ops.p, p->ops.len);
  p->ops.len = 0;
  p->ops_count = 0;
}

// __prep(target, method, args) writes the message of a call: [target, method, args, deferred calls].
static JSValue pd_prep(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv) {
  PdJs *p = JS_GetContextOpaque(ctx);
  if (p->wire > 0) return JS_ThrowTypeError(ctx, "a host call can not run while a value is being sent");
  PdBuf *b = &p->out;
  int64_t target;
  (void)self, (void)argc;
  if (JS_ToInt64(ctx, &target, argv[0])) return JS_EXCEPTION;
  b->len = 0;
  pd_u8(b, PD_T_LIST);
  pd_u32(b, 4);
  pd_u8(b, PD_T_INT);
  pd_i64(b, target);
  pd_u8(b, PD_T_STR);
  int rc = pd_enc_text(ctx, b, argv[1]);
  if (rc == 0) {
    rc = pd_enc_top(ctx, p, b, argv[2]);
    if (rc == 1) { pd_u8(b, PD_T_NULL); rc = 0; }
  }
  if (rc < 0) {
    b->len = 0;
    return JS_EXCEPTION;
  }
  pd_take_ops(p, b);
  return JS_UNDEFINED;
}

// __send(op) gives the message of __prep to Dart and returns the answer.
// A dropped key of a snapshot starts with this byte, which is not in any text.
#define PD_DROPPED 0xff

// The value after [r->pos] is skipped. Snapshots have scalars and lists of texts only.
static bool pd_skip(PdRd *r) {
  if (r->pos >= r->len) return false;
  uint8_t tag = r->p[r->pos++];
  uint32_t n;
  switch (tag) {
    case PD_T_NULL: case PD_T_FALSE: case PD_T_TRUE: return true;
    case PD_T_INT: case PD_T_F64:
      r->pos += 8;
      return r->pos <= r->len;
    case PD_T_STR:
      if (!pd_rd_u32(r, &n)) return false;
      r->pos += n;
      return r->pos <= r->len;
    case PD_T_LIST:
      if (!pd_rd_u32(r, &n)) return false;
      while (n--) if (!pd_skip(r)) return false;
      return true;
    default: return false;
  }
}

// The entry of [key] in the snapshot of a record: the position of its value, and where its key text starts.
static bool pd_snap_find(PdRef *ref, const char *key, size_t kn, PdRd *r, size_t *key_at) {
  uint32_t n, kl;
  *r = (PdRd){ref->snap, ref->snap_len, 0, NULL, false};
  if (r->len < 5 || r->p[0] != PD_T_MAP) return false;
  r->pos = 1;
  if (!pd_rd_u32(r, &n)) return false;
  while (n--) {
    if (!pd_rd_u32(r, &kl) || r->pos + kl > r->len) return false;
    size_t at = r->pos;
    r->pos += kl;
    if (kl == kn && kl > 0 && memcmp(r->p + at, key, kn) == 0) {
      *key_at = at;
      return true;
    }
    if (!pd_skip(r)) return false;
  }
  return false;
}

static PdRef *pd_snap_of(PdJs *p, JSValueConst o) {
  PdRef *ref = JS_GetOpaque(o, p->ref_class);
  return ref && ref->snap ? ref : NULL;
}

// __snapGet(record, key) gives the value of a field in the snapshot of a record, or undefined.
static JSValue pd_snap_get(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv) {
  PdJs *p = JS_GetContextOpaque(ctx);
  PdRef *ref = pd_snap_of(p, argv[0]);
  size_t kn;
  const char *key;
  PdRd r;
  size_t at;
  (void)self, (void)argc;
  if (!ref) return JS_UNDEFINED;
  key = JS_ToCStringLen(ctx, &kn, argv[1]);
  if (!key) return JS_EXCEPTION;
  bool found = pd_snap_find(ref, key, kn, &r, &at);
  JS_FreeCString(ctx, key);
  if (!found) return JS_UNDEFINED;
  return pd_dec(ctx, p, &r, 1);
}

// __snapDrop(record, key): the field is not in the snapshot any more (a script has changed it).
static JSValue pd_snap_drop(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv) {
  PdJs *p = JS_GetContextOpaque(ctx);
  PdRef *ref = pd_snap_of(p, argv[0]);
  size_t kn;
  const char *key;
  PdRd r;
  size_t at;
  (void)self, (void)argc;
  if (!ref) return JS_UNDEFINED;
  key = JS_ToCStringLen(ctx, &kn, argv[1]);
  if (!key) return JS_EXCEPTION;
  while (pd_snap_find(ref, key, kn, &r, &at)) ref->snap[at] = PD_DROPPED;
  JS_FreeCString(ctx, key);
  return JS_UNDEFINED;
}

// __snapObject(record) makes the object of the snapshot of a record, or gives undefined.
static JSValue pd_snap_object(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv) {
  PdJs *p = JS_GetContextOpaque(ctx);
  PdRef *ref = pd_snap_of(p, argv[0]);
  PdRd r = {0};
  uint32_t n, kl;
  (void)self, (void)argc;
  if (!ref || ref->snap_len < 5 || ref->snap[0] != PD_T_MAP) return JS_UNDEFINED;
  r = (PdRd){ref->snap, ref->snap_len, 1, NULL, false};
  if (!pd_rd_u32(&r, &n)) return JS_UNDEFINED;
  JSValue o = JS_NewObject(ctx);
  while (n--) {
    if (!pd_rd_u32(&r, &kl) || r.pos + kl > r.len) { JS_FreeValue(ctx, o); return pd_bad(ctx); }
    const char *key = (const char *)r.p + r.pos;
    r.pos += kl;
    if ((uint8_t)key[0] == PD_DROPPED && kl > 0) {
      if (!pd_skip(&r)) { JS_FreeValue(ctx, o); return pd_bad(ctx); }
      continue;
    }
    JSAtom a = pd_atom(ctx, p, key, kl);
    JSValue x = pd_dec(ctx, p, &r, 1);
    if (JS_IsException(x)) { JS_FreeAtom(ctx, a); JS_FreeValue(ctx, o); return x; }
    JS_DefinePropertyValue(ctx, o, a, x, JS_PROP_C_W_E);
    JS_FreeAtom(ctx, a);
  }
  return o;
}


// ---- record methods in C
//
// The methods of a record that scripts call most (get, getString, getInt, getBool, getFloat, id, set and the
// builder calls that return the record) are C functions on the prototype, so no script code runs for them.
// They only handle the usual case: the values came with the record and nothing has changed them (the state of the
// record has snap == null and snapTick == the epoch). In every other case the function of the script that
// api.js has for the method runs, with the same arguments, so the behavior is the one of that function.

// The record of a value, if its snapshot is the one that came from Dart and is still valid.
static PdRef *pd_fresh(JSContext *ctx, PdJs *p, JSValueConst o) {
  PdRef *ref = JS_GetOpaque(o, p->ref_class);
  if (!ref || !ref->snap) return NULL;
  JSValue st = JS_GetProperty(ctx, o, p->a_state);
  if (!JS_IsObject(st)) {
    JS_FreeValue(ctx, st);
    return NULL;
  }
  JSValue sn = JS_GetProperty(ctx, st, p->a_snap), tk = JS_GetProperty(ctx, st, p->a_snapTick);
  int64_t t = -1;
  bool ok = JS_IsNull(sn) && JS_IsNumber(tk) && JS_ToInt64(ctx, &t, tk) == 0 && t == p->epoch;
  JS_FreeValue(ctx, sn);
  JS_FreeValue(ctx, tk);
  JS_FreeValue(ctx, st);
  return ok ? ref : NULL;
}

// Appends the call [target, method, args, 0] to the deferred ones (like pd_defer). -1: an exception.
static int pd_defer_args(JSContext *ctx, PdJs *p, int64_t target, const char *method, size_t mn, int argc, JSValueConst *argv) {
  PdBuf *b = &p->ops;
  size_t mark = b->len;
  pd_u8(b, PD_T_LIST);
  pd_u32(b, 4);
  pd_u8(b, PD_T_INT);
  pd_i64(b, target);
  pd_u8(b, PD_T_STR);
  pd_u32(b, (uint32_t)mn);
  pd_raw(b, method, mn);
  pd_u8(b, PD_T_LIST);
  pd_u32(b, (uint32_t)argc);
  p->wire++;
  for (int i = 0; i < argc; i++) {
    int rc = pd_enc(ctx, p, b, argv[i], 1, false);
    if (rc < 0) {
      p->wire--;
      b->len = mark;
      return -1;
    }
    if (rc == 1) pd_u8(b, PD_T_NULL);
  }
  p->wire--;
  pd_u8(b, PD_T_INT);
  pd_i64(b, 0);
  p->ops_count++;
  return 0;
}

// What defer() of bridge.js does to the state of the target: its properties are not valid any more, and its values
// are not either, unless the call keeps them.
static void pd_defer_state(JSContext *ctx, PdJs *p, JSValueConst o, bool keeps) {
  JSValue st = JS_GetProperty(ctx, o, p->a_state);
  if (JS_IsObject(st)) {
    JS_SetProperty(ctx, st, p->a_tick, JS_NewInt32(ctx, -1));
    if (!keeps) JS_SetProperty(ctx, st, p->a_snapTick, JS_NewInt32(ctx, -1));
  }
  JS_FreeValue(ctx, st);
}

enum { PD_M_GET, PD_M_STRING, PD_M_BOOL, PD_M_INT, PD_M_FLOAT, PD_M_ID, PD_M_SET };

// data[0]: the function of the script that does the same, data[1]: flush() of bridge.js
static JSValue pd_record_method(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv, int magic, JSValueConst *data) {
  PdJs *p = JS_GetContextOpaque(ctx);
  PdRef *ref = NULL;
  const char *key = "id";
  size_t kn = 2;
  PdRd r;
  size_t at;
  bool own_key = false;
  if (magic != PD_M_ID) {
    if (argc < 1 || !JS_IsString(argv[0])) goto fallback;
  }
  ref = pd_fresh(ctx, p, self);
  if (!ref) goto fallback;
  if (magic != PD_M_ID) {
    key = JS_ToCStringLen(ctx, &kn, argv[0]);
    if (!key) return JS_EXCEPTION;
    own_key = true;
  }
  if (magic == PD_M_SET) {
    if (p->wire > 0) {
      JS_FreeCString(ctx, key);
      return JS_ThrowTypeError(ctx, "a host call can not run while a value is being sent");
    }
    JSValue args[2] = {argv[0], argc > 1 ? argv[1] : JS_UNDEFINED};
    int64_t epoch = p->epoch;
    if (pd_defer_args(ctx, p, ref->id, "set", 3, 2, args) < 0) {
      JS_FreeCString(ctx, key);
      return JS_EXCEPTION;
    }
    pd_defer_state(ctx, p, self, false);
    bool expand = kn == 6 && memcmp(key, "expand", 6) == 0;
    // (a modifier is not part of the field: "tags+", "+tags", "tags-")
    const char *name = key;
    size_t nn = kn;
    if (nn && name[0] == '+') { name++; nn--; }
    if (nn && (name[nn - 1] == '+' || name[nn - 1] == '-')) nn--;
    if (p->ops.len > 500000) {
      JSValue v = JS_Call(ctx, data[1], JS_UNDEFINED, 0, NULL);
      if (JS_IsException(v)) {
        JS_FreeCString(ctx, key);
        return v;
      }
      JS_FreeValue(ctx, v);
    }
    if (!expand) {
      while (pd_snap_find(ref, name, nn, &r, &at)) ref->snap[at] = PD_DROPPED;
      JSValue st = JS_GetProperty(ctx, self, p->a_state);
      if (JS_IsObject(st)) JS_SetProperty(ctx, st, p->a_snapTick, JS_NewInt64(ctx, epoch));
      JS_FreeValue(ctx, st);
    }
    JS_FreeCString(ctx, key);
    return JS_UNDEFINED;
  }
  bool found = pd_snap_find(ref, key, kn, &r, &at);
  if (own_key) JS_FreeCString(ctx, key);
  if (!found || r.pos >= r.len) goto fallback;
  uint8_t tag = r.p[r.pos];
  switch (magic) {
    case PD_M_GET:
    case PD_M_ID:
      return pd_dec(ctx, p, &r, 1);
    case PD_M_STRING:
      if (tag == PD_T_STR) return pd_dec(ctx, p, &r, 1);
      break;
    case PD_M_BOOL:
      if (tag == PD_T_TRUE || tag == PD_T_FALSE) return JS_NewBool(ctx, tag == PD_T_TRUE);
      break;
    case PD_M_INT:
    case PD_M_FLOAT:
      if (tag == PD_T_INT) return pd_dec(ctx, p, &r, 1);
      if (tag == PD_T_F64) {
        double d;
        if (r.pos + 9 > r.len) break;
        memcpy(&d, r.p + r.pos + 1, 8);
        return JS_NewFloat64(ctx, magic == PD_M_INT ? trunc(d) : d);
      }
      break;
  }
fallback:
  return JS_Call(ctx, data[0], self, argc, argv);
}

// __nativeRecord(proto, [get, set, getString, getBool, getInt, getFloat, id getter, id setter, flush]) puts the C
// functions on the prototype of records, with the functions of the script as their fallback.
static JSValue pd_native_record(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv) {
  static const struct { const char *name; int magic, length; } m[] = {
    {"get", PD_M_GET, 1}, {"set", PD_M_SET, 2}, {"getString", PD_M_STRING, 1}, {"getBool", PD_M_BOOL, 1},
    {"getInt", PD_M_INT, 1}, {"getFloat", PD_M_FLOAT, 1},
  };
  JSValue fl = JS_GetPropertyUint32(ctx, argv[1], 8);
  (void)self, (void)argc;
  for (int i = 0; i < 6; i++) {
    JSValue d[2] = {JS_GetPropertyUint32(ctx, argv[1], (uint32_t)i), fl};
    JSValue f = JS_NewCFunctionData(ctx, pd_record_method, m[i].length, m[i].magic, 2, (JSValueConst *)d);
    JS_FreeValue(ctx, d[0]);
    JS_DefinePropertyValueStr(ctx, argv[0], m[i].name, f, JS_PROP_C_W_E);
  }
  JSValue d[2] = {JS_GetPropertyUint32(ctx, argv[1], 6), fl};
  JSValue getter = JS_NewCFunctionData(ctx, pd_record_method, 0, PD_M_ID, 2, (JSValueConst *)d);
  JSValue setter = JS_GetPropertyUint32(ctx, argv[1], 7);
  JSAtom id = JS_NewAtom(ctx, "id");
  JS_DefinePropertyGetSet(ctx, argv[0], id, getter, setter, JS_PROP_CONFIGURABLE | JS_PROP_ENUMERABLE);
  JS_FreeAtom(ctx, id);
  JS_FreeValue(ctx, d[0]);
  JS_FreeValue(ctx, fl);
  return JS_UNDEFINED;
}

// The function of a builder method (it keeps its call for later and gives back the record): data[0] is the name of
// the method, data[1] flush() of bridge.js. With magic 1 the call changes no value of the record.
static JSValue pd_self_method(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv, int magic, JSValueConst *data) {
  PdJs *p = JS_GetContextOpaque(ctx);
  PdRef *ref = JS_GetOpaque(self, p->ref_class);
  size_t mn;
  if (p->wire > 0) return JS_ThrowTypeError(ctx, "a host call can not run while a value is being sent");
  const char *method = JS_ToCStringLen(ctx, &mn, data[0]);
  if (!method) return JS_EXCEPTION;
  if (!ref) {
    JSValue e = JS_ThrowTypeError(ctx, "Value is not an object of the right type to call %s", method);
    JS_FreeCString(ctx, method);
    return e;
  }
  int rc = pd_defer_args(ctx, p, ref->id, method, mn, argc, argv);
  JS_FreeCString(ctx, method);
  if (rc < 0) return JS_EXCEPTION;
  pd_defer_state(ctx, p, self, magic == 1);
  if (p->ops.len > 500000) {
    JSValue v = JS_Call(ctx, data[1], JS_UNDEFINED, 0, NULL);
    if (JS_IsException(v)) return v;
    JS_FreeValue(ctx, v);
  }
  return JS_DupValue(ctx, self);
}

// __selfFn(name, keepsValues, flush) gives the function of a builder method.
static JSValue pd_self_fn(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv) {
  JSValue d[2] = {argv[0], argv[2]};
  (void)self, (void)argc;
  return JS_NewCFunctionData(ctx, pd_self_method, 0, JS_ToBool(ctx, argv[1]) ? 1 : 0, 2, (JSValueConst *)d);
}

static JSValue pd_send_fn(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv) {
  PdJs *p = JS_GetContextOpaque(ctx);
  if (p->wire > 0) return JS_ThrowTypeError(ctx, "a host call can not run while a value is being sent");
  PdTask *t = p->current;
  int32_t op;
  (void)self, (void)argc;
  if (!t) return JS_ThrowInternalError(ctx, "host call outside of a task");
  if (t->aborted) return pd_abort(ctx);
  if (JS_ToInt32(ctx, &op, argv[0])) return JS_EXCEPTION;
  t->bytes = NULL;
  t->bytes_len = 0;
  return pd_send(ctx, p, t, op, true);
}

// __flush(op) sends the deferred calls, if there are some.
static JSValue pd_flush(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv) {
  PdJs *p = JS_GetContextOpaque(ctx);
  if (p->wire > 0) return JS_ThrowTypeError(ctx, "a host call can not run while a value is being sent");
  PdTask *t = p->current;
  int32_t op;
  (void)self, (void)argc;
  if (p->ops_count == 0) return JS_UNDEFINED;
  if (!t) return JS_ThrowInternalError(ctx, "host call outside of a task");
  if (t->aborted) return pd_abort(ctx);
  if (JS_ToInt32(ctx, &op, argv[0])) return JS_EXCEPTION;
  p->out.len = 0;
  pd_take_ops(p, &p->out);
  t->bytes = NULL;
  t->bytes_len = 0;
  JSValue v = pd_send(ctx, p, t, op, false);
  if (JS_IsException(v)) return v;
  JS_FreeValue(ctx, v);
  return JS_UNDEFINED;
}

// __mark(kind, object): a value for the encoder that is not what it looks like (see marker() in bridge.js).
static JSValue pd_mark(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv) {
  PdJs *p = JS_GetContextOpaque(ctx);
  const char *k = JS_ToCString(ctx, argv[0]);
  (void)self, (void)argc;
  if (!k) return JS_EXCEPTION;
  JSValue m = JS_NewObjectClass(ctx, p->marker_class);
  if (!JS_IsException(m)) {
    JS_SetOpaque(m, (void *)(intptr_t)k[0]);
    JS_SetProperty(ctx, m, p->a_o, JS_DupValue(ctx, argv[1]));
  }
  JS_FreeCString(ctx, k);
  return m;
}

// __wire() tells a toJSON method that the value goes to Dart.
static JSValue pd_wire(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv) {
  PdJs *p = JS_GetContextOpaque(ctx);
  (void)self, (void)argc, (void)argv;
  return JS_NewBool(ctx, p->wire > 0);
}

// __bind({bytesOf, proto, wrap, fn, group, decoders, state}): what the decoder calls of bridge.js.
static JSValue pd_bind(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv) {
  PdJs *p = JS_GetContextOpaque(ctx);
  (void)self, (void)argc;
  JSValue *to[] = {&p->b_bytes, &p->b_proto, &p->b_wrap, &p->b_fn, &p->b_group, &p->b_decoders};
  const char *names[] = {"bytesOf", "proto", "wrap", "fn", "group", "decoders"};
  for (int i = 0; i < 6; i++) {
    JS_FreeValue(ctx, *to[i]);
    *to[i] = JS_GetPropertyStr(ctx, argv[0], names[i]);
  }
  JSValue s = JS_GetPropertyStr(ctx, argv[0], "state");
  if (p->a_state) JS_FreeAtom(ctx, p->a_state);
  p->a_state = JS_ValueToAtom(ctx, s);
  JS_FreeValue(ctx, s);
  return JS_UNDEFINED;
}

// Called by a settled promise (see __await): puts its parked task back in line.
static JSValue pd_wake(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv, int magic, JSValueConst *data) {
  PdJs *p = JS_GetContextOpaque(ctx);
  int64_t v;
  (void)self, (void)argc, (void)argv, (void)magic;
  JS_ToInt64(ctx, &v, data[0]);
  PdTask *t = (PdTask *)(intptr_t)v;
  t->next_ready = NULL;
  if (p->ready_tail) p->ready_tail->next_ready = t;
  else p->ready_head = t;
  p->ready_tail = t;
  return JS_UNDEFINED;
}

// __await(promise): waits for a promise from normal (sync) code.
static JSValue pd_await(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv) {
  PdJs *p = JS_GetContextOpaque(ctx);
  PdTask *t = p->current;
  (void)self, (void)argc;
  if (!JS_IsPromise(argv[0])) return JS_DupValue(ctx, argv[0]);
  if (!t) return JS_ThrowInternalError(ctx, "await outside of a task");
  if (JS_PromiseState(ctx, argv[0]) == JS_PROMISE_PENDING) {
    if (p->loading) return JS_ThrowTypeError(ctx, "a CommonJS module can not wait while it is imported");
    JSValue id = JS_NewInt64(ctx, (int64_t)(intptr_t)t);
    JSValue w = JS_NewCFunctionData(ctx, pd_wake, 0, 0, 1, (JSValueConst *)&id);
    JSValue then = JS_GetPropertyStr(ctx, argv[0], "then");
    JSValueConst args[2] = {w, w};
    JSValue r = JS_Call(ctx, then, argv[0], 2, args);
    JS_FreeValue(ctx, then);
    JS_FreeValue(ctx, w);
    if (JS_IsException(r)) return r;
    JS_FreeValue(ctx, r);
    t->state = PD_PARKED;
    t->data = NULL;
    t->len = 0;
    pd_yield(t);
    if (t->reply_kind == PD_REPLY_ABORT) {
      t->aborted = true;
      return pd_abort(ctx);
    }
  }
  js_promise_set_handled(ctx, argv[0]);
  JSValue v = JS_PromiseResult(ctx, argv[0]);
  if (JS_PromiseState(ctx, argv[0]) == JS_PROMISE_REJECTED) return JS_Throw(ctx, v);
  return v;
}

static void pd_main(mco_coro *co) {
  PdTask *t = mco_get_user_data(co);
  PdJs *p = t->js;
  JSContext *ctx = t->ctx;
  JS_SetMaxStackSize(p->rt, PD_JS_STACK);
  JS_UpdateStackTop(p->rt);
  t->stack_top = p->rt->stack_top;
  p->scope = JS_UNDEFINED;
  if (t->kind == PD_JOBS) {
    // The promise reactions. They may wait too: each job is unlinked before it runs, and meanwhile another
    // task can run the next ones.
    JSContext *c;
    int r;
    while (!t->aborted && (r = JS_ExecutePendingJob(p->rt, &c)) != 0) {
      if (r < 0) JS_FreeValue(ctx, JS_GetException(ctx));
    }
    t->data = NULL;
    t->len = 0;
    t->state = PD_DONE;
    return;
  }
  JSValue v;
  if (t->kind == PD_SCRIPT && pd_is_module(ctx, t->a, t->alen)) {
    v = pd_module_compile(ctx, t->a, t->alen, t->b);
    if (!JS_IsException(v)) v = JS_EvalFunction(ctx, v);
  } else if (t->kind != PD_CALL) {
    v = JS_Eval(ctx, t->a, t->alen, t->b, JS_EVAL_TYPE_GLOBAL | (t->kind == PD_SCRIPT ? JS_EVAL_FLAG_ASYNC : 0));
  } else {
    JSValue g = JS_GetGlobalObject(ctx);
    JSAtom na = pd_atom(ctx, p, t->a, t->alen);
    JSValue f = JS_GetProperty(ctx, g, na);
    JS_FreeAtom(ctx, na);
    JSValue a = t->blen ? pd_decode(ctx, p, (const uint8_t *)t->b, t->blen) : JS_UNDEFINED;
    v = JS_IsException(a) ? a : JS_Call(ctx, f, JS_UNDEFINED, 1, (JSValueConst *)&a);
    JS_FreeValue(ctx, a);
    JS_FreeValue(ctx, f);
    JS_FreeValue(ctx, g);
  }
  if (!JS_IsException(v) && JS_IsPromise(v)) {
    JSValue r = pd_await(ctx, JS_UNDEFINED, 1, (JSValueConst *)&v);
    JS_FreeValue(ctx, v);
    v = r;
  }
  int failed = JS_IsException(v);
  if (!failed) {
    t->data = NULL;
    t->len = 0;
    t->data_kind = PD_DATA_BIN;
    if (t->kind == PD_CALL && !JS_IsUndefined(v)) {
      p->out.len = 0;
      int rc = pd_enc_top(ctx, p, &p->out, v);
      failed = rc < 0;
      if (rc == 0) {
        t->data = p->out.p;
        t->len = (int64_t)p->out.len;
      }
    }
  }
  if (failed) pd_set_error(t);
  JS_FreeValue(ctx, v);
  JS_FreeValue(ctx, pd_scope_swap(ctx, JS_UNDEFINED));
  t->state = failed ? PD_FAILED : PD_DONE;
}

static int pd_run(PdJs *p, PdTask *t) {
  PdTask *prev = p->current;
  struct JSStackFrame *frame = p->rt->current_stack_frame;
  JSValue scope = p->scope;
  p->rt->current_stack_frame = t->frame;
  p->current = t;
  // The time limit counts the time a script runs, not the time it waits.
  int64_t start = pd_now();
  p->deadline = start + p->limit_ms - t->spent_ms;
  if (t->stack_top) {
    p->rt->stack_top = t->stack_top;
    update_stack_limit(p->rt);
  }
  mco_result r = mco_resume(t->co);
  t->spent_ms += pd_now() - start;
  p->current = prev;
  p->scope = scope;
  p->rt->current_stack_frame = frame;
  if (r != MCO_SUCCESS) {
    pd_message_simple_error(t, "coroutine failed");
    t->state = PD_FAILED;
  }
  return t->state;
}

PD_API PdJs *pd_js_new(int64_t limit_ms, int64_t memory_mb) {
  PdJs *p = calloc(1, sizeof(PdJs));
  p->rt = JS_NewRuntime();
  p->limit_ms = limit_ms;
  if (memory_mb > 0) JS_SetMemoryLimit(p->rt, (size_t)memory_mb << 20);
  JS_SetInterruptHandler(p->rt, pd_interrupt, p);
  JS_SetGCThreshold(p->rt, PD_GC_THRESHOLD);
  JS_SetRuntimeOpaque(p->rt, p);
  JS_SetHostPromiseRejectionTracker(p->rt, pd_rejection, p);
  static const JSClassDef ref_def = {"HostRef", .finalizer = pd_ref_finalizer};
  JS_NewClassID(p->rt, &p->ref_class);
  JS_NewClass(p->rt, p->ref_class, &ref_def);
  pd_ref_grow(p);
  p->scope = JS_UNDEFINED;
  p->state_tpl = JS_UNDEFINED;
  JS_SetModuleLoaderFunc(p->rt, pd_module_name, pd_module_load, p);
  static const JSClassDef marker_def = {"Marker"};
  JS_NewClassID(p->rt, &p->marker_class);
  JS_NewClass(p->rt, p->marker_class, &marker_def);
  p->b_bytes = p->b_proto = p->b_wrap = p->b_fn = p->b_group = p->b_decoders = JS_UNDEFINED;
  p->ctx = JS_NewContext(p->rt);
  JS_SetContextOpaque(p->ctx, p);
  JSContext *c = p->ctx;
  p->a_toJSON = JS_NewAtom(c, "toJSON");
  p->a_tick = JS_NewAtom(c, "tick");
  p->a_props = JS_NewAtom(c, "props");
  p->a_snap = JS_NewAtom(c, "snap");
  p->a_snapTick = JS_NewAtom(c, "snapTick");
  p->a_group = JS_NewAtom(c, "group");
  p->a_o = JS_NewAtom(c, "o");
  p->a_i = JS_NewAtom(c, "i");
  p->a_v = JS_NewAtom(c, "v");
  p->a_lon = JS_NewAtom(c, "lon");
  p->a_lat = JS_NewAtom(c, "lat");
  p->a_m = JS_NewAtom(c, "m");
  p->a_s = JS_NewAtom(c, "s");
  JSValue g = JS_GetGlobalObject(p->ctx);
  JS_SetPropertyStr(p->ctx, g, "__host", JS_NewCFunction(p->ctx, pd_host, "__host", 3));
  JS_SetPropertyStr(p->ctx, g, "__defer", JS_NewCFunction(p->ctx, pd_defer, "__defer", 4));
  JS_SetPropertyStr(p->ctx, g, "__prep", JS_NewCFunction(p->ctx, pd_prep, "__prep", 3));
  JS_SetPropertyStr(p->ctx, g, "__send", JS_NewCFunction(p->ctx, pd_send_fn, "__send", 1));
  JS_SetPropertyStr(p->ctx, g, "__flush", JS_NewCFunction(p->ctx, pd_flush, "__flush", 1));
  JS_SetPropertyStr(p->ctx, g, "__snapGet", JS_NewCFunction(p->ctx, pd_snap_get, "__snapGet", 2));
  JS_SetPropertyStr(p->ctx, g, "__snapDrop", JS_NewCFunction(p->ctx, pd_snap_drop, "__snapDrop", 2));
  JS_SetPropertyStr(p->ctx, g, "__snapObject", JS_NewCFunction(p->ctx, pd_snap_object, "__snapObject", 1));
  JS_SetPropertyStr(p->ctx, g, "__nativeRecord", JS_NewCFunction(p->ctx, pd_native_record, "__nativeRecord", 2));
  JS_SetPropertyStr(p->ctx, g, "__selfFn", JS_NewCFunction(p->ctx, pd_self_fn, "__selfFn", 3));
  JS_SetPropertyStr(p->ctx, g, "__mark", JS_NewCFunction(p->ctx, pd_mark, "__mark", 2));
  JS_SetPropertyStr(p->ctx, g, "__wire", JS_NewCFunction(p->ctx, pd_wire, "__wire", 0));
  JS_SetPropertyStr(p->ctx, g, "__bind", JS_NewCFunction(p->ctx, pd_bind, "__bind", 1));
  JS_SetPropertyStr(p->ctx, g, "__await", JS_NewCFunction(p->ctx, pd_await, "__await", 1));
  JS_SetPropertyStr(p->ctx, g, "__scope", JS_NewCFunction(p->ctx, pd_scope, "__scope", 0));
  JS_SetPropertyStr(p->ctx, g, "__tick", JS_NewCFunction(p->ctx, pd_tick, "__tick", 0));
  JS_SetPropertyStr(p->ctx, g, "__ref", JS_NewCFunction(p->ctx, pd_ref, "__ref", 1));
  JS_SetPropertyStr(p->ctx, g, "__refId", JS_NewCFunction(p->ctx, pd_ref_id, "__refId", 1));
  JS_SetPropertyStr(p->ctx, g, "__utf8", JS_NewCFunction(p->ctx, pd_utf8, "__utf8", 1));
  JS_SetPropertyStr(p->ctx, g, "__text", JS_NewCFunction(p->ctx, pd_text, "__text", 1));
  JS_SetPropertyStr(p->ctx, g, "__compile", JS_NewCFunction(p->ctx, pd_compile, "__compile", 2));
  JS_SetPropertyStr(p->ctx, g, "__isModule", JS_NewCFunction(p->ctx, pd_js_is_module, "__isModule", 1));
  JS_SetPropertyStr(p->ctx, g, "__import", JS_NewCFunction(p->ctx, pd_import, "__import", 1));
  JS_SetPropertyStr(p->ctx, g, "__unhandled", JS_NewCFunction(p->ctx, pd_unhandled, "__unhandled", 0));
  JS_FreeValue(p->ctx, g);
  return p;
}

// Every task must be finished (or aborted) first.
PD_API void pd_js_free(PdJs *p) {
  JS_SetHostPromiseRejectionTracker(p->rt, NULL, NULL);
  for (size_t i = 0; i < p->unhandled_count; i++) JS_FreeValue(p->ctx, p->unhandled[i]);
  free(p->unhandled);
  JSValue *bound[] = {&p->b_bytes, &p->b_proto, &p->b_wrap, &p->b_fn, &p->b_group, &p->b_decoders};
  for (int i = 0; i < 6; i++) JS_FreeValue(p->ctx, *bound[i]);
  for (size_t i = 0; i < p->type_count; i++) {
    JS_FreeValue(p->ctx, p->types[i].proto);
    free(p->types[i].name);
  }
  free(p->types);
  JSAtom atoms[] = {p->a_toJSON, p->a_state, p->a_tick, p->a_props, p->a_snap, p->a_snapTick, p->a_group, p->a_o, p->a_i, p->a_v, p->a_lon, p->a_lat, p->a_m, p->a_s};
  for (size_t i = 0; i < sizeof(atoms) / sizeof(atoms[0]); i++) if (atoms[i]) JS_FreeAtom(p->ctx, atoms[i]);
  for (int i = 0; i < PD_ATOM_SLOTS; i++) if (p->atoms[i].len) JS_FreeAtom(p->ctx, p->atoms[i].atom);
  free(p->out.p);
  free(p->ops.p);
  JS_FreeValue(p->ctx, p->state_tpl);
  JS_FreeContext(p->ctx);
  JS_FreeRuntime(p->rt);
  free(p->refs);
  free(p->released);
  while (p->pooled > 0) pd_stack_unmap(p->pool[--p->pooled], pd_stack_size);
  free(p);
}

static char *pd_copy(const char *s, size_t n) {
  char *c = malloc(n + 1);
  memcpy(c, s, n);
  c[n] = 0;
  return c;
}

// kind PD_EVAL and PD_SCRIPT: a = source, b = file name. kind PD_CALL: a = global function, b = JSON argument.
PD_API PdTask *pd_js_start(PdJs *p, int32_t kind, const char *a, int64_t alen, const char *b, int64_t blen) {
  PdTask *t = calloc(1, sizeof(PdTask));
  t->js = p;
  t->ctx = p->ctx;
  t->kind = kind;
  t->scope = JS_UNDEFINED;
  p->epoch++;
  t->a = pd_copy(a, (size_t)alen);
  t->alen = (size_t)alen;
  // (the arguments of a call are decoded before the script runs, and the decoder keeps its own copy if it has to wait)
  t->borrowed = kind == PD_CALL;
  t->b = t->borrowed ? (char *)b : pd_copy(b, (size_t)blen);
  t->blen = (size_t)blen;
  mco_desc d = mco_desc_init(pd_main, PD_STACK);
  d.alloc_cb = pd_stack_alloc;
  d.dealloc_cb = pd_stack_free;
  d.allocator_data = p;
  d.user_data = t;
  if (mco_create(&t->co, &d) != MCO_SUCCESS) {
    pd_message_simple_error(t, "out of memory");
    t->state = PD_FAILED;
    return t;
  }
  pd_run(p, t);
  return t;
}

PD_API int32_t pd_js_resume(PdJs *p, PdTask *t, int32_t kind, const uint8_t *data, int64_t len) {
  t->reply = data;
  t->reply_len = (size_t)len;
  t->reply_kind = kind;
  return pd_run(p, t);
}

// The next parked task that can continue, or NULL.
PD_API PdTask *pd_js_ready(PdJs *p) {
  PdTask *t = p->ready_head;
  if (t) {
    p->ready_head = t->next_ready;
    if (!p->ready_head) p->ready_tail = NULL;
    p->epoch++;
  }
  return t;
}

// Whether promise reactions wait for a PD_JOBS task.
PD_API int32_t pd_js_pending(PdJs *p) { return JS_IsJobPending(p->rt); }

PD_API int32_t pd_js_unhandled(PdJs *p) { return (int32_t)p->unhandled_count; }

// Takes the numbers of the references that no script uses any more. The list is valid until the next call.
PD_API const int64_t *pd_js_released(PdJs *p, int64_t *count) {
  size_t n = 0;
  for (size_t i = 0; i < p->released_count; i++) {
    // (the number can be in use again)
    if (!*pd_ref_slot(p, p->released[i])) p->released[n++] = p->released[i];
  }
  p->released_count = 0;
  *count = (int64_t)n;
  return p->released;
}

PD_API void pd_js_task_free(PdTask *t) {
  if (t->co) mco_destroy(t->co);
  free(t->a);
  if (!t->borrowed) free(t->b);
  free(t);
}

PD_API int64_t pd_js_memory(PdJs *p) {
  JSMemoryUsage u;
  JS_ComputeMemoryUsage(p->rt, &u);
  return u.malloc_size;
}

PD_API void pd_js_gc(PdJs *p) { JS_RunGC(p->rt); }
