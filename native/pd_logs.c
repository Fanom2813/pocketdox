// Dart only: writes the logs of all isolates to the auxiliary database, on one thread with its own connection. An
// insert has to change four indexes, which took the isolates more time than most requests (see core/log_writer.dart).
//
// The isolates give whole batches of rows. A row is: i64 time in ms, i32 level, u32 length of the message, u32 length
// of the data, message, data.
#ifndef _WIN32
#define _GNU_SOURCE
#include <pthread.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#define PD_API __attribute__((visibility("default")))

int64_t pd_gate_acquire(int32_t slot, int64_t wait_us); // pd_shared.c
void pd_gate_release(int32_t slot, int64_t token);

// SQLite is in a library of its own, Dart knows where (LogWriter has the same order).
typedef struct {
  int (*open_v2)(const char *, void **, int, const char *);
  int (*close_v2)(void *);
  int (*prepare_v2)(void *, const char *, int, void **, const char **);
  int (*bind_text)(void *, int, const char *, int, void (*)(void *));
  int (*bind_int64)(void *, int, int64_t);
  int (*step)(void *);
  int (*reset)(void *);
  int (*finalize)(void *);
  const char *(*errmsg)(void *);
} Sqlite;
enum { S_OK = 0, S_CONSTRAINT = 19, S_ROW = 100, S_DONE = 101, S_OPEN = 0x2 /* read and write */ | 0x8000 /* no mutex */ };

typedef struct Batch {
  struct Batch *next;
  uint8_t *data;
  int64_t len, rows;
} Batch;

typedef struct Logs {
  struct Logs *next;
  char *path;
  int32_t gate;
  int refs;
  Sqlite s;
  pthread_cond_t wake;
  Batch *head, *tail;
  int64_t added, done, bytes; // rows, rows, bytes that wait
  bool started, urgent, stop;
  // of the thread
  void *db, *insert;
  uint64_t rng;
} Logs;

static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static Logs *all;
static int64_t closing;

// More than this waits: the disk is too slow, so the isolates write (and wait) themselves.
#define MAX_BYTES (64 << 20)
// Rows of a short time go in one transaction, which writes each page of the indexes once.
#define GATHER_MS 50
#define GATHER_BYTES (4 << 20)

static bool exec(Logs *l, const char *sql) {
  void *st = NULL;
  if (l->s.prepare_v2(l->db, sql, -1, &st, NULL) != S_OK) return false;
  int rc;
  while ((rc = l->s.step(st)) == S_ROW) {}
  l->s.finalize(st);
  return rc == S_DONE;
}

static bool ready(Logs *l) {
  if (!l->db) {
    if (l->s.open_v2(l->path, &l->db, S_OPEN, NULL) != S_OK) return false;
    exec(l, "PRAGMA busy_timeout=30000");
    exec(l, "PRAGMA journal_mode=WAL");
    exec(l, "PRAGMA synchronous=NORMAL");
    exec(l, "PRAGMA journal_size_limit=200000000");
  }
  return l->insert || l->s.prepare_v2(l->db, "INSERT INTO _logs (id, created, level, message, data) VALUES (?, ?, ?, ?, ?)",
                                      -1, &l->insert, NULL) == S_OK;
}

static uint64_t next_random(Logs *l) { // splitmix64
  uint64_t z = (l->rng += 0x9e3779b97f4a7c15ULL);
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9ULL;
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebULL;
  return z ^ (z >> 31);
}

// 8 characters of the time and 7 random ones: SQLite adds it at the end of the index, which takes half the time of a
// random place.
static void make_id(Logs *l, int64_t ms, char *id) {
  static const char set[] = "0123456789abcdefghijklmnopqrstuvwxyz";
  for (int i = 7; i >= 0; i--, ms /= 36) id[i] = set[ms % 36];
  uint64_t r = next_random(l);
  for (int i = 8; i < 15; i++, r /= 36) id[i] = set[r % 36];
}

static int insert_rows(Logs *l, const Batch *b) {
  Sqlite *s = &l->s;
  int failed = 0;
  char id[16], created[32];
  int64_t last = -1;
  for (const uint8_t *p = b->data, *end = p + b->len; p < end;) {
    int64_t ms;
    int32_t level;
    uint32_t mlen, dlen;
    memcpy(&ms, p, 8);
    memcpy(&level, p + 8, 4);
    memcpy(&mlen, p + 12, 4);
    memcpy(&dlen, p + 16, 4);
    const char *text = (const char *)p + 20;
    p += 20 + (size_t)mlen + dlen;
    if (ms != last) {
      time_t t = (time_t)(ms / 1000);
      struct tm tm;
      gmtime_r(&t, &tm);
      snprintf(created, sizeof(created), "%04d-%02d-%02d %02d:%02d:%02d.%03dZ", (tm.tm_year + 1900) % 10000, tm.tm_mon + 1,
               tm.tm_mday, tm.tm_hour, tm.tm_min, tm.tm_sec, (int)(ms % 1000));
      last = ms;
    }
    // (the text stays until the step is done, so SQLite needs no copy)
    s->bind_text(l->insert, 2, created, 24, NULL);
    s->bind_int64(l->insert, 3, level);
    s->bind_text(l->insert, 4, text, (int)mlen, NULL);
    s->bind_text(l->insert, 5, text + mlen, (int)dlen, NULL);
    int rc = 0;
    for (int tries = 0; tries < 3; tries++) {
      make_id(l, ms, id);
      s->bind_text(l->insert, 1, id, 15, NULL);
      rc = s->step(l->insert);
      s->reset(l->insert);
      if ((rc & 0xff) != S_CONSTRAINT) break; // (the id exists)
    }
    if (rc != S_DONE) failed++;
  }
  return failed;
}

static void write_all(Logs *l, Batch *b) {
  int64_t rows = 0, token = 0, failed = 0;
  for (Batch *x = b; x; x = x->next) rows += x->rows;
  for (int i = 0; i < 30 && l->gate >= 0 && !(token = pd_gate_acquire(l->gate, 1000000)); i++) {}
  bool ok = ready(l) && exec(l, "BEGIN IMMEDIATE");
  if (ok) {
    for (Batch *x = b; x; x = x->next) failed += insert_rows(l, x);
    ok = exec(l, "COMMIT");
  }
  if (!ok || failed) {
    fprintf(stderr, "Failed to write %lld log(s): %s\n", (long long)(ok ? failed : rows), l->db ? l->s.errmsg(l->db) : "no database");
    if (!ok && l->db) exec(l, "ROLLBACK");
  }
  if (token) pd_gate_release(l->gate, token);
}

static void after(struct timespec *t, int64_t ms) {
  clock_gettime(CLOCK_REALTIME, t);
  t->tv_nsec += ms * 1000000;
  t->tv_sec += t->tv_nsec / 1000000000;
  t->tv_nsec %= 1000000000;
}

static void *run(void *arg) {
  Logs *l = arg;
  pthread_mutex_lock(&lock);
  while (true) {
    while (!l->head && !l->stop) pthread_cond_wait(&l->wake, &lock);
    if (!l->head) break;
    struct timespec until;
    after(&until, GATHER_MS);
    while (!l->urgent && !l->stop && l->bytes < GATHER_BYTES)
      if (pthread_cond_timedwait(&l->wake, &lock, &until)) break;
    Batch *b = l->head;
    l->head = l->tail = NULL;
    l->urgent = false;
    pthread_mutex_unlock(&lock);
    write_all(l, b);
    int64_t rows = 0, bytes = 0;
    while (b) {
      Batch *next = b->next;
      rows += b->rows;
      bytes += b->len;
      free(b->data);
      free(b);
      b = next;
    }
    pthread_mutex_lock(&lock);
    l->bytes -= bytes;
    l->done += rows;
  }
  pthread_mutex_unlock(&lock);
  if (l->insert) l->s.finalize(l->insert);
  if (l->db) l->s.close_v2(l->db);
  pthread_mutex_lock(&lock);
  closing--;
  pthread_mutex_unlock(&lock);
  pthread_cond_destroy(&l->wake);
  free(l->path);
  free(l);
  return NULL;
}

// The writer of the database at path, one for the whole process.
PD_API Logs *pd_logs_open(const char *path, int32_t gate, const Sqlite *s) {
  pthread_mutex_lock(&lock);
  Logs *l = all;
  while (l && strcmp(l->path, path)) l = l->next;
  if (!l) {
    l = calloc(1, sizeof(Logs));
    l->path = strdup(path);
    l->gate = gate;
    l->s = *s;
    struct timespec t;
    clock_gettime(CLOCK_REALTIME, &t);
    l->rng = (uint64_t)t.tv_nsec * 0x9e3779b97f4a7c15ULL ^ (uint64_t)t.tv_sec ^ (uint64_t)(uintptr_t)l;
    pthread_cond_init(&l->wake, NULL);
    l->next = all;
    all = l;
  }
  l->refs++;
  pthread_mutex_unlock(&lock);
  return l;
}

// Takes data (of malloc). Gives the number for pd_logs_done, or -1 when too much waits already (data is not taken).
PD_API int64_t pd_logs_add(Logs *l, uint8_t *data, int64_t len, int64_t rows) {
  int64_t n = -1;
  pthread_mutex_lock(&lock);
  if (l->bytes < MAX_BYTES && !l->started) {
    pthread_t t;
    if (pthread_create(&t, NULL, run, l) == 0) {
      pthread_detach(t);
      l->started = true;
    }
  }
  if (l->started && l->bytes < MAX_BYTES) {
    Batch *b = malloc(sizeof(Batch));
    *b = (Batch){NULL, data, len, rows};
    if (l->tail) l->tail->next = b; else l->head = b;
    l->tail = b;
    l->bytes += len;
    n = l->added += rows;
    pthread_cond_signal(&l->wake);
  }
  pthread_mutex_unlock(&lock);
  return n;
}

// Whether everything up to the number of pd_logs_add is written. If not, the thread does not gather more rows first.
PD_API int32_t pd_logs_done(Logs *l, int64_t n) {
  pthread_mutex_lock(&lock);
  bool done = l->done >= n;
  if (!done && !l->urgent) {
    l->urgent = true;
    pthread_cond_signal(&l->wake);
  }
  pthread_mutex_unlock(&lock);
  return done;
}

// The last one of the process stops the thread, once it has written everything.
PD_API void pd_logs_close(Logs *l) {
  pthread_mutex_lock(&lock);
  if (--l->refs == 0) {
    for (Logs **p = &all; *p; p = &(*p)->next)
      if (*p == l) { *p = l->next; break; }
    l->stop = true;
    if (l->started) {
      closing++;
      pthread_cond_signal(&l->wake);
    } else {
      pthread_cond_destroy(&l->wake);
      free(l->path);
      free(l);
    }
  }
  pthread_mutex_unlock(&lock);
}

// The threads that stop but still have their database open.
PD_API int64_t pd_logs_closing(void) {
  pthread_mutex_lock(&lock);
  int64_t n = closing;
  pthread_mutex_unlock(&lock);
  return n;
}
#endif
