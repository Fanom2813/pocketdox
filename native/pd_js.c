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
enum { PD_REPLY_JSON = 0, PD_REPLY_ERROR = 1, PD_REPLY_STRING = 2, PD_REPLY_BYTES = 3, PD_REPLY_ABORT = 4 };

enum { PD_DATA_JSON = 0, PD_DATA_STRING = 1 };

// Added to the op of a host call that has to be answered at once (see pd_module_load).
#define PD_NO_WAIT (1 << 17)

typedef struct PdTask PdTask;

// A live reference, in a hash table by its number.
typedef struct PdRef {
  int64_t id;
  void *obj;
  struct PdRef *next;
} PdRef;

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
} PdJs;

// The first fields are read directly by Dart (see lib/src/native/js_engine.dart).
struct PdTask {
  int32_t state;
  int32_t op;
  const uint8_t *data; // UTF-8 JSON of the host argument, the result, or the error text
  int64_t len;
  const uint8_t *bytes; // optional binary argument
  int64_t bytes_len;
  int32_t data_kind; // data is a string, not JSON
  // private
  int kind;
  char *a, *b;
  size_t alen, blen;
  char *own; // owned copy behind data
  const uint8_t *reply;
  size_t reply_len;
  int reply_kind;
  bool aborted;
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
  return (p->current && p->current->aborted) || (p->limit_ms > 0 && pd_now() > p->deadline);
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
  free(r);
}

// __ref(id) gives the object of a reference if there is one, __ref(id, proto) makes it.
static JSValue pd_ref(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv) {
  PdJs *p = JS_GetContextOpaque(ctx);
  int64_t id;
  (void)self;
  if (JS_ToInt64(ctx, &id, argv[0])) return JS_EXCEPTION;
  PdRef *r = *pd_ref_slot(p, id);
  if (r) return JS_DupValue(ctx, JS_MKPTR(JS_TAG_OBJECT, r->obj));
  if (argc < 2) return JS_UNDEFINED;
  JSValue o = JS_NewObjectProtoClass(ctx, argv[1], p->ref_class);
  if (JS_IsException(o)) return o;
  if (p->ref_count >= p->ref_size) pd_ref_grow(p);
  r = malloc(sizeof(PdRef));
  *r = (PdRef){id, JS_VALUE_GET_PTR(o), NULL};
  *pd_ref_slot(p, id) = r;
  p->ref_count++;
  JS_SetOpaque(o, r);
  return o;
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

static void pd_set_result(PdTask *t, const char *s, size_t n) {
  free(t->own);
  t->own = malloc(n + 1);
  memcpy(t->own, s, n);
  t->own[n] = 0;
  t->data = (const uint8_t *)t->own;
  t->len = (int64_t)n;
}

// {"message": ..., "stack": ..., "value": <the thrown value when it is a plain object>}
static void pd_set_error(PdTask *t) {
  JSContext *ctx = t->ctx;
  JSValue e = JS_GetException(ctx);
  JSValue g = JS_GetGlobalObject(ctx), f = JS_GetPropertyStr(ctx, g, "__error");
  JSValue r = JS_UNDEFINED;
  if (JS_IsFunction(ctx, f)) r = JS_Call(ctx, f, JS_UNDEFINED, 1, (JSValueConst *)&e);
  size_t n = 0;
  const char *s = JS_IsString(r) ? JS_ToCStringLen(ctx, &n, r) : NULL;
  if (s) {
    pd_set_result(t, s, n);
    JS_FreeCString(ctx, s);
  } else {
    JS_FreeValue(ctx, JS_GetException(ctx));
    JSValue m = JS_ToString(ctx, e), j = JS_IsException(m) ? JS_UNDEFINED : JS_JSONStringify(ctx, m, JS_UNDEFINED, JS_UNDEFINED);
    const char *q = JS_IsString(j) ? JS_ToCStringLen(ctx, &n, j) : NULL;
    char *out = malloc(n + 32);
    int k = snprintf(out, n + 32, "{\"message\":%s}", q ? q : "\"script error\"");
    pd_set_result(t, out, (size_t)k);
    free(out);
    JS_FreeCString(ctx, q);
    JS_FreeValue(ctx, j);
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

// __host(op: int, arg: any, bytes?: Uint8Array | ArrayBuffer). A string arg is sent as it is, the rest as JSON.
static JSValue pd_host(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv) {
  PdJs *p = JS_GetContextOpaque(ctx);
  PdTask *t = p->current;
  (void)self;
  if (!t) return JS_ThrowInternalError(ctx, "host call outside of a task");
  if (t->aborted) return pd_abort(ctx);
  int32_t op;
  if (JS_ToInt32(ctx, &op, argv[0])) return JS_EXCEPTION;
  t->data_kind = argc > 1 && JS_IsString(argv[1]) ? PD_DATA_STRING : PD_DATA_JSON;
  JSValue js = t->data_kind == PD_DATA_STRING ? JS_DupValue(ctx, argv[1])
    : argc > 1 && !JS_IsUndefined(argv[1]) ? JS_JSONStringify(ctx, argv[1], JS_UNDEFINED, JS_UNDEFINED) : JS_UNDEFINED;
  if (JS_IsException(js)) return js;
  size_t n = 0;
  const char *s = JS_IsUndefined(js) ? NULL : JS_ToCStringLen(ctx, &n, js);
  t->bytes = NULL;
  t->bytes_len = 0;
  if (argc > 2 && JS_IsObject(argv[2])) {
    size_t bn = 0;
    uint8_t *b = JS_GetUint8Array(ctx, &bn, argv[2]);
    if (!b) {
      JS_FreeValue(ctx, JS_GetException(ctx));
      b = JS_GetArrayBuffer(ctx, &bn, argv[2]);
    }
    if (!b) {
      JS_FreeCString(ctx, s);
      JS_FreeValue(ctx, js);
      return JS_EXCEPTION;
    }
    t->bytes = b;
    t->bytes_len = (int64_t)bn;
  }
  t->state = PD_HOST;
  t->op = op | (p->loading ? PD_NO_WAIT : 0);
  t->data = (const uint8_t *)s;
  t->len = (int64_t)n;
  pd_yield(t);
  JS_FreeCString(ctx, s);
  JS_FreeValue(ctx, js);
  const char *r = (const char *)t->reply;
  switch (t->reply_kind) {
    case PD_REPLY_JSON:
      return t->reply_len ? JS_ParseJSON(ctx, r, t->reply_len, "<host>") : JS_UNDEFINED;
    case PD_REPLY_STRING:
      return JS_NewStringLen(ctx, r ? r : "", t->reply_len);
    case PD_REPLY_BYTES:
      return JS_NewUint8ArrayCopy(ctx, t->reply, t->reply_len);
    case PD_REPLY_ERROR: {
      JSValue e = JS_ParseJSON(ctx, r, t->reply_len, "<host>");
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
    JSValue g = JS_GetGlobalObject(ctx), f = JS_GetPropertyStr(ctx, g, t->a);
    JSValue a = t->blen ? JS_ParseJSON(ctx, t->b, t->blen, "<args>") : JS_UNDEFINED;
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
    t->data_kind = JS_IsString(v) ? PD_DATA_STRING : PD_DATA_JSON;
    JSValue j = t->kind != PD_CALL || JS_IsUndefined(v) ? JS_UNDEFINED
      : JS_IsString(v) ? JS_DupValue(ctx, v) : JS_JSONStringify(ctx, v, JS_UNDEFINED, JS_UNDEFINED);
    failed = JS_IsException(j);
    if (!failed && JS_IsString(j)) {
      size_t n = 0;
      const char *s = JS_ToCStringLen(ctx, &n, j);
      pd_set_result(t, s, n);
      JS_FreeCString(ctx, s);
    } else if (!failed) {
      t->data = NULL;
      t->len = 0;
    }
    JS_FreeValue(ctx, j);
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
    pd_set_result(t, "{\"message\":\"coroutine failed\"}", 30);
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
  JS_SetRuntimeOpaque(p->rt, p);
  JS_SetHostPromiseRejectionTracker(p->rt, pd_rejection, p);
  static const JSClassDef ref_def = {"HostRef", .finalizer = pd_ref_finalizer};
  JS_NewClassID(p->rt, &p->ref_class);
  JS_NewClass(p->rt, p->ref_class, &ref_def);
  pd_ref_grow(p);
  p->scope = JS_UNDEFINED;
  JS_SetModuleLoaderFunc(p->rt, pd_module_name, pd_module_load, p);
  p->ctx = JS_NewContext(p->rt);
  JS_SetContextOpaque(p->ctx, p);
  JSValue g = JS_GetGlobalObject(p->ctx);
  JS_SetPropertyStr(p->ctx, g, "__host", JS_NewCFunction(p->ctx, pd_host, "__host", 3));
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
  t->b = pd_copy(b, (size_t)blen);
  t->blen = (size_t)blen;
  mco_desc d = mco_desc_init(pd_main, PD_STACK);
  d.alloc_cb = pd_stack_alloc;
  d.dealloc_cb = pd_stack_free;
  d.allocator_data = p;
  d.user_data = t;
  if (mco_create(&t->co, &d) != MCO_SUCCESS) {
    pd_set_result(t, "{\"message\":\"out of memory\"}", 27);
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
  free(t->b);
  free(t->own);
  free(t);
}

PD_API int64_t pd_js_memory(PdJs *p) {
  JSMemoryUsage u;
  JS_ComputeMemoryUsage(p->rt, &u);
  return u.malloc_size;
}

PD_API void pd_js_gc(PdJs *p) { JS_RunGC(p->rt); }
