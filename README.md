# PocketDox

> [!WARNING]
> **Under construction.** PocketDox is unfinished and may change without notice.
> Use a copy of your data for testing. Avoid production deployments for now.

[PocketBase](https://pocketbase.io) v0.43.3, ported to Dart on the [Dox](https://dartondox.dev) framework.

- The same REST API, realtime protocol, Admin UI, command line and database, so clients and existing `pb_data`
  folders keep working.
- Business logic in JavaScript: `pb_hooks` and `pb_migrations` as in PocketBase. Changes are active without a build
  or a restart.
- Work that must be fast in compiled Dart, which scripts can call.
- Scripts can use `async`/`await`, `import` and current JavaScript. A script that waits holds nobody else up.
- WebSocket routes.

PocketDox is an independent project and not part of PocketBase. What behaves differently is in
[docs/DIFFERENCES.md](docs/DIFFERENCES.md), and what is ported is in [docs/PORTING.md](docs/PORTING.md).

## Build and start

You need the Dart SDK 3.13 or newer and a C compiler (Xcode command line tools, clang, or Visual Studio). It has been
built and run on macOS (x64) and Linux (x64). Windows is not tested yet.

```sh
dart pub get
dart build cli -t bin/pocketdox.dart -o build
./build/bundle/bin/pocketdox serve
```

Copy the whole `bundle` folder to install it: the program needs the files in `lib`. On the first start it prints a
link to create the first superuser. `pocketdox --help` lists the commands, which are the ones of PocketBase. Only
`serve --isolates` is new: the number of threads that answer requests (default: one for each CPU the process may use, from 2 to 8).

By default `pb_data`, `pb_hooks`, `pb_migrations` and `pb_public` are next to the program.

## Hooks in JavaScript

```js
// pb_hooks/main.pb.js
routerAdd("GET", "/hello/{name}", (e) => e.json(200, { message: "Hello " + e.request.pathValue("name") }))

onRecordCreate((e) => {
    e.record.set("title", e.record.getString("title").trim())
    return e.next()
}, "posts")
```

The [PocketBase documentation](https://pocketbase.io/docs/js-overview/) applies. [docs/hooks.md](docs/hooks.md) has
what is new, and [docs/websockets.md](docs/websockets.md) has the WebSocket routes.
[docs/scheduler.md](docs/scheduler.md) has the scheduled tasks of Dox, next to `cronAdd()`.
[docs/mail.md](docs/mail.md) sends mails with Resend, SES, Mailgun and others.
[docs/templates.md](docs/templates.md) has the HTML templates.
[docs/logging.md](docs/logging.md) joins the logs of PocketBase and Dox, eg. for JSON lines in the terminal.

## Your own Dart code

```dart
import 'package:pocketdox/pocketdox.dart';

// It runs once in every isolate of the server, so it must be a top-level or static function.
Future<void> setup(BaseApp app) async {
  app.onServe().bindFunc((ServeEvent se) {
    se.router.get('/fast/{name}', (RequestEvent e) => e.json(200, <String, Object?>{'hi': e.pathValue('name')}));
    return se.next();
  });

  // for the scripts: $native.score("some text")
  app.native('score', (List<Object?> args) => (args[0]! as String).length);
}

void main(List<String> args) => runPocketBase(args, setup: setup);
```

PocketDox is not on pub.dev. Add it to your `pubspec.yaml` as a path or git dependency. A longer example is in
[example/main.dart](example/main.dart).

## In a Dox app

PocketDox can also be a part of your own Dox app, next to your controllers and routes: see [docs/dox.md](docs/dox.md).
It also explains where everything is in this project. `dox s` starts it, and `dox build` builds it.

## Hooks inside of the program

```sh
dart run pocketdox:embed     # writes lib/embedded.g.dart from pb_hooks and pb_migrations
```

```dart
void main(List<String> args) => runPocketBase(args, embedded: embeddedScripts);
```

After the build the program needs no `pb_hooks` and `pb_migrations` folders. A folder on the disk still replaces the
embedded one as a whole, so a fix needs no build. Run the command again when the scripts change. Files that are not
text are left out.

## Speed and memory

<!-- BENCHMARK RESULTS GO HERE -->
Measurements against PocketBase and PocketBun are in progress.

## Credits and licences

- [PocketBase](https://pocketbase.io) by Gani Georgiev (MIT): the original. This is a port of its code and has its
  Admin UI unchanged. See [LICENSE-POCKETBASE.md](LICENSE-POCKETBASE.md).
- [PocketBun](https://github.com/pekeler/pocketbun) by Christian Pekeler (MIT): the TypeScript port that helped with
  many translations. See [LICENSE-POCKETBUN.md](LICENSE-POCKETBUN.md). The WebSocket API comes from the
  [Fanom2813 fork](https://github.com/Fanom2813/pocketbun).
- [QuickJS-ng](https://github.com/quickjs-ng/quickjs) (MIT): the JavaScript engine, with a few small changes that are
  marked "PocketDox:". The licence is in `native/third_party/quickjs-ng`.
- [minicoro](https://github.com/edubart/minicoro) by Eduardo Bart (public domain or MIT No Attribution): the stacks of
  the scripts. The licence is in `native/third_party/minicoro`.
- Parts of the Go standard library (BSD) and of the Echo middlewares by LabStack (MIT) are ported too. Their notices
  are in the files.
