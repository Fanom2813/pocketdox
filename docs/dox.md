# PocketDox and Dox

PocketDox is a Dox project, and it can also be a part of your own Dox app.

## Where things are

```text
bin/
  server.dart                 # the entry point for `dox s` and `dox build`
  pocketdox.dart              # the same program with all commands (serve, superuser, migrate)
  embed.dart                  # puts hooks and migrations into the program
lib/
  app/
    http/controllers/         # one controller for each part of the API, *.controller.dart
      auth/                   # the logins of the auth collections
    http/middleware/          # *.middleware.dart (auth.middleware.dart has the auth ones of PocketBase)
    services/                 # *.service.dart: realtime, WebSockets, certificates, static files and what controllers share
    exception_handler.dart    # errors that Dox finds before a route runs, as PocketBase answers them
  config/
    app.dart                  # PocketConfig, the AppConfig of Dox
    serve.dart                # ServeConfig, the options of the `serve` command
  providers/
    pocket_provider.dart      # starts and stops the app in every isolate
    realtime_provider.dart    # joins the isolates for realtime, WebSockets and cron jobs (PocketConfig adds it)
  routes/
    api.dart                  # every route of the REST API
    web.dart                  # the Dashboard
    pocket_router.dart        # gives them to Dox, with the default middlewares
  src/                        # PocketBase without HTTP: records, collections, fields, search, hooks, migrations
```

The folders in `lib/src` and the file names in them are the ones of PocketBase, so a new version of it can be compared
file by file. Each file names the Go file it comes from in its first line.

Two things are not as in a usual Dox app:

- **Controllers get a `RequestEvent`**, not a `DoxRequest`. Hooks in Dart and JavaScript get the same object, and can
  change the request and the answer. It has the request of Dox in `e.request`.
- **The routes go through the router of PocketBase first** (`lib/src/tools/router`). Hooks can add routes, and add or
  remove the middlewares of each one, also while the server runs. Dox still finds the route of every request.
- **Dox runs the middlewares that only work before the route.** The router of PocketBase decides which handlers a route
  has and in which order (ids, priorities, `bind`/`unbind` on the router, a group or a route). `DoxRoutes` then gives
  the leading handlers that are a `BeforeHandler` (they answer `true` to go on, `false` when they answered themselves,
  or throw) to Dox as the middleware list of the route: a first one that does what ServeMux does before any
  middleware (redirects, the event), these, and the controller last. The controller runs the rest of the chain, from
  the first handler that waits for `e.next()` (a plain `Handler`, eg. from `routerUse` in `pb_hooks`), and the action.
  The default middlewares are all `BeforeHandler`s (`activityLogger` and `panicRecover` only mark the request, and the
  router logs it and turns an `Error` into a 500 when the route is done), so a default route runs them in Dox with no
  Future. The routes are put into the table of Dox again when `DoxRoutes.register()` runs, as before.

## What comes from Dox, and what does not

Dox does the work where the answer to the client stays the one of PocketBase.

| Part | Done by |
|---|---|
| Server, route matching, providers, error handler, test client, isolate bus | Dox |
| bcrypt, background work (`Dox().compute`), AES-GCM, JSON writing (`JsonWritable`) | Dox |
| Email | `dox_mailer` writes and sends the mails, behind the mailer classes of PocketBase (`lib/src/tools/mailer`). Ours are the plain text that is made from the HTML, and the hooks. All transports of Dox work too, see [mail.md](mail.md) |
| Cron | `dox_scheduler` reads the expressions and runs the jobs, behind the `Cron` of PocketBase (`lib/src/tools/cron`). Ours are the macros, the stricter syntax, and jobs that are added to one isolate later (`lib/src/core/cron_share.dart`). All methods of Dox tasks work too, see [scheduler.md](scheduler.md) |
| Logs | Ours is the logger of PocketBase (`lib/src/tools/logger`): levels are numbers, attributes can be grouped, and the logs go into the database. The `Logger` of Dox only writes lines. The two are joined, see [logging.md](logging.md) |
| Time zones | The `timezone` package, which `dox_scheduler` uses too. Its data needs about 25 MB in an isolate that uses a named zone |
| `$template` | `dox_view` parses and runs the templates. Ours is the translation of the usual actions of Go (`lib/src/tools/template/translate.dart`), which also makes values safe in URLs, scripts and styles, because `dox_view` only escapes HTML. See [templates.md](templates.md) |
| Zip files of backups | The `archive` package, in a worker isolate. Dox has nothing for archives |
| Certificates for HTTPS | Dox serves HTTPS and loads a new certificate without a restart, but does not get one. `lib/src/tools/acme` asks Let's Encrypt for it (`acme_client` only signs with RSA, so the account keys of PocketBase would not work). `basic_utils` makes and reads the certificates |
| S3 | The signature is from `dox_storage`, the rest is our own |
| Middleware | Dox runs the ones that only work before the route (`IDoxMiddleware`, sync when nothing waits). Ours stays the config: ids, priorities and `bind`/`unbind` of the router of PocketBase. A handler that has to wait for `e.next()` is not mapped to `IDoxNextMiddleware`: Dox runs a route with one through an async chain, so every request would make a Future. The logs are not an `IDoxTerminableMiddleware` for the same reason (`terminate` makes a Future per request and waits for the end of the answer, and the log needs the status and error before the answer is sent). CORS, rate limit and gzip stay our own, see above |

These are our own, for a reason:

- **Storage**: `dox_storage` can only write a content type and a visibility. PocketBase also keeps the original file name
  and an MD5 with each file, and its `.attrs` files in `pb_data` must stay readable.
- **Validation**: the codes, messages and JSON of the errors are part of the API. Dox answers 422 in another format.
- **Dependency injection**: the container of Dox has the `BaseApp`, but controllers are static and take the app from
  `e.app`. A hook or a transaction can give the event another app, which an injected one would miss.
- **Database**: there is no Dox ORM. The collections, and so the tables, change while the program runs.
- **Filters, login tokens, realtime and the JavaScript engine**: clients and `pb_hooks` depend on how they work.
- **The writer of the logs** (`lib/src/core/log_writer.dart`, `native/pd_logs.c`): a thread for all isolates. The database
  packages of Dox run on the isolates, and there the inserts took more time than most requests.

## In your own Dox app

```dart title="lib/config/app.dart"
import 'package:dox_core/dox_core.dart';
import 'package:my_app/routes/api.dart';
import 'package:pocketdox/pocketdox.dart' show PocketConfig, PocketProvider, defaultPlugins;

AppConfig appConfig = PocketConfig(
  host: '127.0.0.1',
  port: 3000,
  routers: <Router>[ApiRouter()], // your routes win over the ones of PocketDox
  provider: PocketProvider(
    dataDir: 'pb_data',
    setup: defaultPlugins(), // pb_hooks and pb_migrations, next to pb_data
  ),
);
```

```dart title="bin/server.dart"
import 'package:dox_core/dox_core.dart';
import 'package:my_app/config/app.dart';
import 'package:pocketdox/pocketdox.dart' show PocketServer;

Future<void> main() async {
  Dox().initialize(appConfig);
  await Dox().startServer(server: const PocketServer());
}
```

```dart title="lib/app/http/controllers/post.controller.dart"
import 'package:dox_core/dox_core.dart' show DoxRequest;
import 'package:pocketdox/pocketdox.dart';

class PostController {
  static Object index(DoxRequest req) {
    final BaseApp app = PocketProvider.app;
    return <Object?>[for (final Record r in app.findAllRecords('posts')) r.getString('title')];
  }
}
```

- `PocketProvider.app` is the app of the isolate that runs the code, with the current collections. It ignores the API
  rules, like `$app` in a hook. So check in your controller who may see the data.
- Errors of your controllers are answered in the format of PocketBase. Throw `newNotFoundError('No such post.')` or another
  `ApiError` for your own text. A missing record gives 404, a failed validation its field errors, any other error 500.
- `PocketServer` is the native server of Dox with upload limits that follow your collections.
- `PocketConfig` takes `container`, `providers`, `globalMiddleware`, `session`, `cache` and more, as `AppConfig` does.
  Set `appKey` when you use sessions or signed links, else it is a new one after each start.
- The `globalMiddleware` runs for your routes only. For the ones of PocketDox use `routerUse()` or `app.onServe()`.
- Both libraries have classes with the names `Route`, `Router` and `RouterGroup`. Import PocketDox with `show` or
  `hide` where you need the ones of Dox.
- The first start prints a link to create the first superuser.
