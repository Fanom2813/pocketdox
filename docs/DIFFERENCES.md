# Differences from PocketBase

Everything else is meant to behave the same. Each point below was found by comparing the two programs.

## HTTP

- JSON answers have the type `application/json; charset=utf-8` (PocketBase: `application/json`), except when a hook,
  middleware or route of you takes part in the request.
- A body over the limit gets a 413 answer. PocketBase closes the connection.
- `GET /a/../b` is answered as `/b`. PocketBase redirects to it with 307.
- The keys of a JSON body are case-sensitive. The JSON reader of Go also takes `Email` for `email`.
- XML bodies are not read.
- A response that is flushed is not compressed by the gzip middleware.

## Realtime

- A client that closes its connection without a message in between is removed after at most 30 seconds.
  PocketBase removes it at once. A connection that breaks with a reset is removed at once in both.
- A client that reads too slowly is disconnected when 1000 messages or 16 MiB wait for it. PocketBase keeps them.
- `/api/realtime/ws` is new: the same over a WebSocket, see [websockets.md](websockets.md).

## Server

- Certificates: only the http-01 check of Let's Encrypt, so port 80 must be open (`--http`). One certificate has
  all the domains.
- A change of the settings by another process (eg. the command line) is noticed without a restart.
- There is no `update` command without a release repository (see `runPocketBase(update: ...)`).
- The encryption key of the settings must have 32 characters, as the documentation of PocketBase asks for. (The program
  itself also takes 16 and 24.)

## Command line

- `--hooksPool` has no effect, and `serve --isolates` is new.

## Scripts

New features are in [hooks.md](hooks.md), [websockets.md](websockets.md), [scheduler.md](scheduler.md),
[mail.md](mail.md) and [logging.md](logging.md). These parts of PocketBase are different:

- A changed hook file is loaded without a restart, so `onBootstrap` and `onServe` do not run again.
- `$app.reloadCachedCollections()` and `$app.reloadSettings()` inside of a transaction: the other threads reload after
  its end. PocketBase shows them the changes before the commit, and also keeps them after a rollback.
- `onBootstrap()`, `onBootstrapClear()` and `onTerminate()` of a script run once, in one thread. The settings and the JSON
  values of `$app.store()` that they change count in all threads, variables of the file and other values do not.
- Variables of a file can be used in its handlers. Every thread of the server has its own copy.
- `$app.store()`: JSON values are shared by all threads. Other values, eg. records, are only seen by the thread that
  has set them, and a list or map has to be set again after a change.
- Hooks can only be added while a file is loaded, not inside of a handler. `cronAdd()` works everywhere.
- `$app.cron().setInterval()` counts in whole minutes, or in whole seconds (at least one) below a minute.
- `$app.onServe()` does not exist. Use `routerAdd()`, `routerUse()` or `onBootstrap()`.
- `TimeoutContext` limits a query with `query.withContext(ctx)`. `$app.withContext(ctx)` gives the same app, and
  `cancel()` does not stop work that runs.
- `e.request.body` has no text for a multipart form. Use `e.bindBody()` and `e.findUploadedFiles()`.
- Of `e.request.url` only `rawQuery` and `path` can be set.
- `$template` runs on the views of Dox. The usual templates work, some functions and places do not: see [templates.md](templates.md).
- The functions of `$template.addFuncs()` can read from the database, but not wait (`$http.send()`, `$app.save()`).
- `$dbx` statements in logs have `?` for their values.
- The `Command` class has no shell completion, help templates or flag groups.
- The `drySubmit()` of `RecordUpsertForm`, which PocketBase has deprecated, does not exist.

## Dart

- The ids of logs start with their time, so that they are written faster. They look like the random ones of PocketBase.
- `app.onSettingsReload()`, `app.onBootstrap()`, `app.onBootstrapClear()` and `app.onTerminate()` run in every isolate,
  because each has its own objects. Use `e.app.isLeader` for work that
  must happen once. In a script they run once, as in PocketBase.
- `record.setPassword()` does not make the hash at once, the save makes it on another isolate. Code that reads
  `record.getString('password:hash')` before that gets the right hash, but the isolate waits for it. Scripts do not block it.
- Migrations in Go can not run. `migrate create` makes JavaScript files.
- The OAuth2 avatar download (`isInternalIP`) refuses more addresses than PocketBase on purpose: 0.0.0.0/8, 100.64.0.0/10, 192.0.0.0/24, 198.18.0.0/15, 240.0.0.0/4, 64:ff9b:1::/48, and IPv6 addresses that carry an internal IPv4 address (::ffff:0:0/96, ::/96, 64:ff9b::/96, 2002::/16).

## Backups

- Zip files of backups are a few bytes smaller: the time of a file is only in the list at the end, not also in front of its content.
- Photos, videos and other files that are compressed already are stored in the zip as they are, which is much faster.
