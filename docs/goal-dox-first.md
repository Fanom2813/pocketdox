# Goal: replace our own code in PocketDox with Dox wherever Dox already does the job

## The project
PocketDox, in /Users/omar/Documents/GitHub/AcrotechIt/pocketdox, is PocketBase v0.43.3 ported to Dart on the
Dox framework. Read AGENTS.md first and follow it exactly. docs/dox.md has a table, "What comes from Dox, and
what does not"; keep it up to date.

You have three goals, and they count equally:
1. **PocketBase works the same as before.** Every method, hook, route, status code, JSON body, error message,
   `$app`/JSVM binding, `pb_hooks` and `pb_migrations` file, and the Admin UI must keep working unchanged.
   The Go source in `.reference/pocketbase` decides every question about behaviour.
2. **Less code of our own.** Wherever a Dox package (dox_core, dox_http_native, dox_storage, dox_mailer,
   dox_scheduler, dox_view, dox_cache, dox_queue, dox_validation, ...) or a library we already use does the
   job, delete our version and keep only a thin layer that gives PocketBase's names and behaviour.
3. **Dox features reach developers.** When Dox does more than PocketBase (for example storage disks for
   Azure or memory, or signed URLs), make it usable from a developer's Dart code, without changing anything
   PocketBase does.

## Where to look
- Dox docs: `.reference/dox/llms-full.txt`. `grep -n '^Source:' .reference/dox/llms-full.txt` lists the
  pages. Read the page of a feature before you use it.
- Dox package sources: `~/.pub-cache/hosted/pub.dev/dox_*`. Check the real API there, because the docs can
  be behind.
- PocketBase's Go source: `.reference/pocketbase`. The finished TypeScript port, for comparison:
  `.reference/pocketbun`. Both are read only.

## Already decided: do not redo or undo
These parts already use Dox: the HTTP server (Dox's NativeServerAdapter), route matching, reading request
bodies, providers, the error handler, the test client, the isolate bus, bcrypt, `Dox().compute`, JSON
writing, mail (dox_mailer), cron (dox_scheduler), templates (dox_view), zip files (the archive package),
and certificates (basic_utils).

These parts were checked and stay our own, because Dox's version can't give PocketBase's behaviour:
- **CORS:** PocketBase's CORS is a hook with an id that developers can remove, and it accepts origin patterns
  and a function. Dox's `CORSConfig` can do neither.
- **Rate limit:** the rules come from the admin settings, change while the server runs, and have labels per
  route and per user type. Dox's `RateLimit` is fixed per route.
- **Gzip:** Dox compresses all responses of a server or none. PocketBase's `Gzip()` is switched on per route.
- **Static files and serve_content:** these also serve the Admin UI built into the program, with ranges and
  cache headers. Dox's `Route.staticFiles` serves only a folder.
- **S3 transport:** Dox's S3 driver has no custom metadata, no size or date in listings, and no partial
  reads. Its client keeps whole bodies in memory and uploads parts one at a time; ours sends up to 5 at once.
  Ours already uses Dox's SigV4 signer.
- **The JS engine (QuickJS):** Dox has no JS engine.
- **jwt_keys.dart:** the libraries lack Ed25519, so keep it.

You may revisit one of these only if you find a Dox API that was missed. If you do, explain it in your
report before changing anything.

## How to work
1. **Make a list first.** For every folder under lib/src/tools, lib/src/core, lib/app and lib/src/native,
   note:
   - its size in lines
   - which Dox feature or existing library covers it, with the doc page or source file
   - your verdict: "replace", "thin layer over Dox", or "keep: <the PocketBase behaviour Dox can't give>"

   Put the list in docs/dox.md. Candidates still worth a look include:
   - mimetype.dart (1,486 lines): the `mime` package is already a dependency of dox_storage
   - random_by_regex.dart
   - validation
   - the http_client
   - inflector
   - store / list helpers
   - anything that has a Dart built-in

2. **One area at a time,** largest saving first. For each area:
   - Write a thin layer over Dox that keeps PocketBase's names (Go names in Dart style).
   - Delete the code it replaces.
   - Run that area's tests through `tool/run dart test <file>`.
   - Run `tool/run dart analyze <changed folder>`.
   - Keep each `// Ported from:` header line; nothing may disappear silently. If a behaviour can't match
     exactly, write it in the file header and in docs/DIFFERENCES.md.

3. **Tests:**
   - Every test that passes now must still pass. Never weaken or delete a test ported from Go to make a
     change pass.
   - When a test checks exact bytes of our old code (for example the exact headers of a request) and not
     PocketBase's behaviour, stop and report it. Do not rewrite it yourself.
   - Add tests for new paths open to developers.
   - At the end, run the test folders you touched, one at a time, plus test/apis/isolates_test.dart and
     test/plugins/jsvm. Never run the whole suite at once.

4. **Speed must not get worse.** Don't swap code on a hot path (request handling, record reads and
   writes, filters, the JS bridge) for something slower. If you are unsure, say so in your report instead of
   swapping.

## What you may not do (from AGENTS.md)
- No commits and no pushes. No new dependencies without asking the lead first: list the ones you'd want in
  your report.
- Run every Dart command through `tool/run`, one at a time. The computer is slow.
- No servers on ports below 18200. Stop what you start, and only that.
- Never edit `.reference` or `docs/PORTING.md` (regenerate it with `tool/run dart tool/porting.dart`).
- Regenerate `js.g.dart` with `tool/run dart tool/gen_jsvm.dart` if you change files in jsvm/js.
- Keep the licence notices of PocketBase, PocketBun, QuickJS-ng and minicoro.

## Your final report
- A table of the areas: lines before, lines after, what now comes from Dox, and what stays ours and why.
- Total lines removed.
- Every behaviour difference you added, and where it is written down.
- The test files you ran, with their results.
- New Dox features now open to developers, with a short example for each.
- Open questions for the lead.
