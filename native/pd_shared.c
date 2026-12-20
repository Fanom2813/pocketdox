// Memory shared by every isolate of the process: version counters and the app key-value store.
#if !defined(_WIN32) && !defined(_GNU_SOURCE)
#define _GNU_SOURCE // clock_gettime and nanosleep with -std=c11 on Linux
#endif
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#ifdef _WIN32
#include <windows.h>
#define PD_API __declspec(dllexport)
static SRWLOCK lock = SRWLOCK_INIT;
#define LOCK() AcquireSRWLockExclusive(&lock)
#define UNLOCK() ReleaseSRWLockExclusive(&lock)
#define ATOMIC_ADD(p, v) (InterlockedExchangeAdd64((volatile LONG64 *)(p), (v)) + (v))
#else
#include <pthread.h>
#include <sys/resource.h>
#include <time.h>
#ifdef __APPLE__
#include <sys/sysctl.h>
#endif
#define PD_API __attribute__((visibility("default")))
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
#define LOCK() pthread_mutex_lock(&lock)
#define UNLOCK() pthread_mutex_unlock(&lock)
#define ATOMIC_ADD(p, v) (__atomic_add_fetch((p), (v), __ATOMIC_SEQ_CST))
#endif

#define COUNTERS 1024
static int64_t counters[COUNTERS];

// Read with a plain pointer load in Dart, so checking for a change costs about a nanosecond.
PD_API int64_t *pd_counter(int32_t slot) { return slot >= 0 && slot < COUNTERS ? &counters[slot] : NULL; }
PD_API int64_t pd_counter_add(int32_t slot, int64_t v) { return ATOMIC_ADD(&counters[slot], v); }


// A gate for each database file: the isolates of the process take turns to write. A writer that finds the gate
// closed waits here for a short time, which costs a few microseconds, where SQLite's own busy wait or a Dart timer
// would sleep for a millisecond or more while the CPU is idle. The gate belongs to no thread (an isolate can change
// thread between two events), and a transaction keeps it across awaits.
#define GATES 16
static bool gate_taken[GATES];
#ifdef _WIN32
static CONDITION_VARIABLE gate_cv = CONDITION_VARIABLE_INIT;
static uint64_t now_us(void) { return GetTickCount64() * 1000ULL; }
PD_API int32_t pd_gate_acquire(int32_t slot, int64_t wait_us) {
  slot &= GATES - 1;
  AcquireSRWLockExclusive(&lock);
  uint64_t end = now_us() + (uint64_t)wait_us;
  while (gate_taken[slot]) {
    uint64_t n = now_us();
    if (n >= end && wait_us >= 0) { ReleaseSRWLockExclusive(&lock); return 0; }
    SleepConditionVariableSRW(&gate_cv, &lock, wait_us > 0 ? 1 : 0, 0);
    if (wait_us == 0) { ReleaseSRWLockExclusive(&lock); return 0; }
  }
  gate_taken[slot] = true;
  ReleaseSRWLockExclusive(&lock);
  return 1;
}
PD_API void pd_gate_release(int32_t slot) {
  AcquireSRWLockExclusive(&lock);
  gate_taken[slot & (GATES - 1)] = false;
  ReleaseSRWLockExclusive(&lock);
  WakeAllConditionVariable(&gate_cv);
}
#else
static pthread_mutex_t gate_lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t gate_cv = PTHREAD_COND_INITIALIZER;
PD_API int32_t pd_gate_acquire(int32_t slot, int64_t wait_us) {
  slot &= GATES - 1;
  pthread_mutex_lock(&gate_lock);
  if (gate_taken[slot] && wait_us > 0) {
    struct timespec t;
    clock_gettime(CLOCK_REALTIME, &t);
    int64_t ns = (int64_t)t.tv_nsec + wait_us * 1000;
    t.tv_sec += ns / 1000000000;
    t.tv_nsec = ns % 1000000000;
    while (gate_taken[slot] && pthread_cond_timedwait(&gate_cv, &gate_lock, &t) == 0) {}
  }
  int ok = !gate_taken[slot];
  if (ok) gate_taken[slot] = true;
  pthread_mutex_unlock(&gate_lock);
  return ok;
}
PD_API void pd_gate_release(int32_t slot) {
  pthread_mutex_lock(&gate_lock);
  gate_taken[slot & (GATES - 1)] = false;
  pthread_cond_signal(&gate_cv);
  pthread_mutex_unlock(&gate_lock);
}
#endif

typedef struct Entry {
  struct Entry *next;
  uint64_t hash;
  size_t klen, vlen;
  char *key;
  uint8_t *val;
} Entry;

static Entry **table;
static size_t cap, count;

static uint64_t hash_of(const char *s, size_t n) {
  uint64_t h = 1469598103934665603ULL;
  for (size_t i = 0; i < n; i++) h = (h ^ (uint8_t)s[i]) * 1099511628211ULL;
  return h;
}

static Entry **find(const char *k, size_t n, uint64_t h) {
  Entry **e = &table[h & (cap - 1)];
  while (*e && ((*e)->hash != h || (*e)->klen != n || memcmp((*e)->key, k, n))) e = &(*e)->next;
  return e;
}

static void grow(void) {
  size_t ncap = cap ? cap * 2 : 64;
  Entry **nt = calloc(ncap, sizeof(Entry *));
  for (size_t i = 0; i < cap; i++) {
    for (Entry *e = table[i], *nx; e; e = nx) {
      nx = e->next;
      e->next = nt[e->hash & (ncap - 1)];
      nt[e->hash & (ncap - 1)] = e;
    }
  }
  free(table);
  table = nt;
  cap = ncap;
}

static uint8_t *copy(const void *p, size_t n) {
  uint8_t *c = malloc(n + 1);
  memcpy(c, p, n);
  c[n] = 0;
  return c;
}

PD_API void pd_free(void *p) { free(p); }

// Returns a copy (free it with pd_free) or NULL.
PD_API uint8_t *pd_store_get(const char *k, int64_t n, int64_t *len) {
  uint8_t *out = NULL;
  LOCK();
  if (cap) {
    Entry *e = *find(k, (size_t)n, hash_of(k, (size_t)n));
    if (e) {
      out = copy(e->val, e->vlen);
      *len = (int64_t)e->vlen;
    }
  }
  UNLOCK();
  return out;
}

// mode 0: always set. 1: only when missing. 2: only when the current value equals old.
PD_API int32_t pd_store_set(const char *k, int64_t n, const uint8_t *v, int64_t vn, int32_t mode, const uint8_t *old, int64_t on) {
  int32_t done = 0;
  uint64_t h = hash_of(k, (size_t)n);
  LOCK();
  if (count >= cap) grow();
  Entry **e = find(k, (size_t)n, h);
  if (mode == 2 && (!*e || (*e)->vlen != (size_t)on || memcmp((*e)->val, old, (size_t)on))) goto out;
  if (mode == 1 && *e) goto out;
  if (!*e) {
    *e = calloc(1, sizeof(Entry));
    (*e)->hash = h;
    (*e)->klen = (size_t)n;
    (*e)->key = (char *)copy(k, (size_t)n);
    count++;
  }
  free((*e)->val);
  (*e)->val = copy(v, (size_t)vn);
  (*e)->vlen = (size_t)vn;
  done = 1;
out:
  UNLOCK();
  return done;
}

PD_API int32_t pd_store_remove(const char *k, int64_t n) {
  int32_t done = 0;
  LOCK();
  if (cap) {
    Entry **e = find(k, (size_t)n, hash_of(k, (size_t)n));
    if (*e) {
      Entry *d = *e;
      *e = d->next;
      free(d->key);
      free(d->val);
      free(d);
      count--;
      done = 1;
    }
  }
  UNLOCK();
  return done;
}

// All keys with the prefix, each as a 4 byte length and the bytes. Free it with pd_free.
PD_API uint8_t *pd_store_keys(const char *prefix, int64_t n, int64_t *len) {
  LOCK();
  size_t total = 0;
  for (size_t i = 0; i < cap; i++)
    for (Entry *e = table[i]; e; e = e->next)
      if (e->klen >= (size_t)n && !memcmp(e->key, prefix, (size_t)n)) total += 4 + e->klen;
  uint8_t *out = malloc(total + 1), *w = out;
  for (size_t i = 0; i < cap; i++)
    for (Entry *e = table[i]; e; e = e->next)
      if (e->klen >= (size_t)n && !memcmp(e->key, prefix, (size_t)n)) {
        uint32_t l = (uint32_t)e->klen;
        memcpy(w, &l, 4);
        memcpy(w + 4, e->key, e->klen);
        w += 4 + e->klen;
      }
  UNLOCK();
  *len = (int64_t)total;
  return out;
}

// ---- time limit of SQLite queries
//
// A query blocks its isolate, so no Dart timer can stop it. One thread for the whole process looks at the running
// queries four times per second and calls sqlite3_interrupt for those over their time.
#ifdef _WIN32
#define MUTEX SRWLOCK
#define MUTEX_INIT(m) InitializeSRWLock(m)
#define MUTEX_FREE(m) ((void)(m))
#define MUTEX_LOCK(m) AcquireSRWLockExclusive(m)
#define MUTEX_UNLOCK(m) ReleaseSRWLockExclusive(m)
static int64_t now_ms(void) { return (int64_t)GetTickCount64(); }
#else
#define MUTEX pthread_mutex_t
#define MUTEX_INIT(m) pthread_mutex_init((m), NULL)
#define MUTEX_FREE(m) pthread_mutex_destroy(m)
#define MUTEX_LOCK(m) pthread_mutex_lock(m)
#define MUTEX_UNLOCK(m) pthread_mutex_unlock(m)
static int64_t now_ms(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return (int64_t)t.tv_sec * 1000 + t.tv_nsec / 1000000;
}
#endif

typedef struct Watch {
  struct Watch *next;
  MUTEX mutex; // held for the interrupt, so it never hits the query after the slow one
  void *db;
  void (*interrupt)(void *);
  int64_t deadline; // 0: no query runs
} Watch;

static Watch *watches; // guarded by LOCK, which is always taken before the mutex of a watch
static bool watching;

static void check_watches(void) {
  int64_t now = now_ms();
  LOCK();
  for (Watch *w = watches; w; w = w->next) {
    MUTEX_LOCK(&w->mutex);
    if (w->deadline && now >= w->deadline) w->interrupt(w->db);
    MUTEX_UNLOCK(&w->mutex);
  }
  UNLOCK();
}

#ifdef _WIN32
static DWORD WINAPI watch_thread(LPVOID arg) {
  (void)arg;
  for (;;) {
    Sleep(250);
    check_watches();
  }
}
static bool start_thread(void) {
  HANDLE h = CreateThread(NULL, 0, watch_thread, NULL, 0, NULL);
  if (h) CloseHandle(h);
  return h != NULL;
}
#else
static void *watch_thread(void *arg) {
  (void)arg;
  const struct timespec pause = {0, 250000000};
  for (;;) {
    nanosleep(&pause, NULL);
    check_watches();
  }
  return NULL;
}
static bool start_thread(void) {
  pthread_t t;
  if (pthread_create(&t, NULL, watch_thread, NULL)) return false;
  pthread_detach(t);
  return true;
}
#endif

// A watch for one connection, or NULL when that is not possible.
PD_API Watch *pd_watch_new(void *db, void (*interrupt)(void *)) {
  Watch *w = calloc(1, sizeof(Watch));
  if (!w) return NULL;
  MUTEX_INIT(&w->mutex);
  w->db = db;
  w->interrupt = interrupt;
  LOCK();
  if (!watching) watching = start_thread();
  bool ok = watching;
  if (ok) {
    w->next = watches;
    watches = w;
  }
  UNLOCK();
  if (ok) return w;
  MUTEX_FREE(&w->mutex);
  free(w);
  return NULL;
}

// Starts the time of a query, or ends it with 0.
PD_API void pd_watch_set(Watch *w, int64_t ms) {
  int64_t deadline = ms > 0 ? now_ms() + ms : 0;
  MUTEX_LOCK(&w->mutex);
  w->deadline = deadline;
  MUTEX_UNLOCK(&w->mutex);
}

// Call it before the connection is closed.
PD_API void pd_watch_free(Watch *w) {
  LOCK();
  for (Watch **p = &watches; *p; p = &(*p)->next)
    if (*p == w) {
      *p = w->next;
      break;
    }
  UNLOCK();
  MUTEX_FREE(&w->mutex);
  free(w);
}

// The soft limit of open files of the process, or -1 when it is not known (also on Windows).
PD_API int64_t pd_open_files(void) {
#ifdef _WIN32
  return -1;
#else
  struct rlimit rl;
  if (getrlimit(RLIMIT_NOFILE, &rl) != 0) return -1;
  return rl.rlim_cur == RLIM_INFINITY ? INT64_MAX : (int64_t)rl.rlim_cur;
#endif
}

// Raises the soft limit of open files to the hard one, like Go does at the start of every program (package os,
// rlimit.go). Without it a Linux process often has only 1024 files for all its connections, databases and files.
// It never lowers the limit and ignores a failure. Gives the soft limit after the call (see pd_open_files).
PD_API int64_t pd_raise_open_files(void) {
#ifdef _WIN32
  return -1;
#else
  struct rlimit rl;
  if (getrlimit(RLIMIT_NOFILE, &rl) != 0) return -1;
  rlim_t want = rl.rlim_max;
#ifdef __APPLE__
  // the call fails above kern.maxfilesperproc
  int mib[2] = {CTL_KERN, KERN_MAXFILESPERPROC};
  int maxPerProc = 0;
  size_t size = sizeof(maxPerProc);
  if (sysctl(mib, 2, &maxPerProc, &size, NULL, 0) == 0 && maxPerProc > 0 && (want == RLIM_INFINITY || want > (rlim_t)maxPerProc))
    want = (rlim_t)maxPerProc;
#endif
  // only up: never lower the limit
  if (rl.rlim_cur != RLIM_INFINITY && (want == RLIM_INFINITY || want > rl.rlim_cur)) {
    struct rlimit raised = rl;
    raised.rlim_cur = want;
    (void)setrlimit(RLIMIT_NOFILE, &raised);
  }
  return pd_open_files();
#endif
}
