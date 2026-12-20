# Scheduled tasks

PocketDox has the cron jobs of PocketBase and the [scheduler of Dox](https://dartondox.dev/latest/digging-deeper/scheduler/).
Both are in `app.cron()`, run in the first isolate of the server, and are in the Admin UI (Settings > Crons) and
`/api/crons`.

```js
// pb_hooks/tasks.pb.js

// as in PocketBase
cronAdd("cleanup", "0 2 * * *", () => { /* ... */ })

// with the methods of Dox
$app.cron().call("report", () => { /* ... */ })
    .weekdays().dailyAt("08:00").timezone("Europe/Sofia")
    .withoutOverlapping()
    .timeout(60)
    .onFailure((e) => console.log("no report:", e.message))

$app.cron().exec("pg_dump", ["mydb"], "dump").daily().sendOutputTo("dump.sql")
```

```dart
runPocketBase(args, setup: (BaseApp app) async {
  app.cron().mustAdd('cleanup', '0 2 * * *', cleanup);

  app.cron().call('report', sendReport)
      .weekdays().dailyAt('08:00').timezone('Europe/Sofia')
      .withoutOverlapping()
      .timeout(const Duration(minutes: 1));

  schedule(app.cron()); // a `void schedule(Schedule s)` of a Dox app works as it is
});
```

All methods of a Dox task work: frequencies (also seconds), days, `between`, `when`, `skip`, `environments`, `timeout`,
hooks, pings and the output of programs. The page of Dox explains them.

## What is different

| | `cronAdd()`, `add()` | `call()`, `exec()`, `command()` |
| --- | --- | --- |
| Expression | the syntax of PocketBase | also `MON`, `JAN`, 7 for Sunday |
| A day of the month and a day of the week | both have to match | one is enough |
| An hour that comes twice (end of summer time) | runs twice | runs once |
| The same name again | replaces the job | an error in Dart, replaces the task in a script |
| `setTimezone()` | counts for all jobs | counts for tasks that are added after it, `timezone()` wins. `Local` stays UTC |
| `setInterval()` | counts | has no effect |
| In a handler, while the server runs | `cronAdd()` works | a script can only use them at the top level of a file |

Other than in a plain Dox app:

- Every task runs in the background, so a long one does not stop the others. Use `withoutOverlapping()` when two runs of
  one task must not meet.
- A task is `onEveryServer()` at first, because a PocketBase database belongs to one server. For `onOneServer()` with many
  servers set a shared store first, in Dart: `app.cron().lockStore = Dox().cache.store('redis')`.
- `dox schedule:work` and the other `dox schedule` commands do not know these tasks.
- The error of a failed program is logged without its arguments. But without a name of its own, the name of an `exec()` or
  `command()` task is the whole command line, which is in the logs and the list of jobs. Give it a name when an argument
  is a secret.
- In scripts, `timeout()` and `withoutOverlapping()` take seconds.
- "Run now" of the Admin UI runs the task with its hooks, without its filters and locks.

The first use of a zone like `Europe/Sofia` loads the data of all zones, about 25 MB of memory in that isolate.
