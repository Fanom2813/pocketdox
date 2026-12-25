# Hooks in PocketDox

Hooks, routes, cron jobs and migrations work as in the
[PocketBase documentation](https://pocketbase.io/docs/js-overview/). This page has only what is new or different.

## Waiting does not block

`$app.save()`, `$http.send()`, `sleep()` and `$os.cmd().run()` look like normal calls, as in PocketBase. While one of
them waits, the server answers other requests. There is no pool, so `--hooksPool` has no effect.

Handlers can be `async`. Always return or await `e.next()`.

```js
routerAdd("GET", "/both", async (e) => {
    const load = (path) => go(() => $http.send({ url: "http://127.0.0.1:8090" + path }))
    const [health, methods] = await Promise.all([
        load("/api/health"),
        load("/api/collections/users/auth-methods"),
    ])
    return e.json(200, [health.json, methods.json])
})
```

- `go(fn)` runs a function next to the current script and gives a promise of its result.
- `$http.sendAsync(config)` is `$http.send()` as a promise.
- `setTimeout`, `setInterval`, `queueMicrotask`, `URL`, `TextEncoder`, `Buffer` and `structuredClone` exist.

## Imports

`require()` and `import` both work, with relative files and with packages from `node_modules` (next to `pb_hooks`, or
in it). Packages that need Node.js itself do not work. TypeScript has to be compiled first.

```
// pb_hooks/main.pb.js
import { slug } from "./lib/slug.js"

onRecordCreate((e) => {
    e.record.set("slug", slug(e.record.getString("title")))
    return e.next()
}, "posts")
```

A module is loaded once for each thread of the server.

## Variables

Functions and variables of the file can be used inside of a handler. Every thread has its own copy of them, so keep
what all requests have to see in `$app.store()`. JSON values in it are shared by the whole server. Objects such as
records stay in their thread.

```js
const prefix = "Hi "

routerAdd("GET", "/greet/{name}", (e) => {
    $app.store().setFunc("greetings", (n) => (n ?? 0) + 1)
    return e.string(200, prefix + e.request.pathValue("name"))
})
```

## Live reload

A changed file is active after a moment, with no restart. Requests that run finish with the old code. If a file has
an error, the old hooks stay active and the error is printed. `--hooksWatch=false` turns it off.

## The time limit

A script that keeps the processor busy for more than 10 seconds is stopped, because the other requests of its thread
have to wait for it. The time that it waits does not count, and migrations have no limit. In Dart,
`registerJsvm(app, JsvmConfig(scriptTimeLimit: ...))` sets another limit.

A single query can have a shorter limit than `--queryTimeout`:

```js
routerAdd("GET", "/count", (e) => {
    const total = new DynamicModel({ n: 0 })
    $app.db().newQuery("SELECT count(*) AS n FROM users").withContext(new TimeoutContext(2)).one(total)
    return e.json(200, total)
})
```

## Compiled functions: $native

Loops over a lot of data are much faster in compiled Dart. Add the function in Dart and call it like any other:

```dart
app.native('score', (List<Object?> args) => score(args[0]! as String));
```

```
onRecordCreate((e) => {
    e.record.set("score", $native.score(e.record.getString("text")))
    return e.next()
}, "posts")
```

Arguments and results are JSON values, bytes or objects such as records. With a `Future` only the calling script
waits. Use `Isolate.run()` in Dart for work that takes longer than a few milliseconds.

## Enrich hooks of a list

All records of a list go to the `onRecordEnrich` handlers in one call when every handler can do that. This
needs handlers that end with `return e.next()` and have no `await`, `try` or comment. Other handlers do the
same, with one call for each record. Up to 64 records share the time limit of a call.
