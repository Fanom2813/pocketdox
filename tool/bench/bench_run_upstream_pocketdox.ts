// Runs PocketBun's benchmark (scripts/bench_upstream_pocketbun/module.ts, not changed) against a PocketDox server.
// Copy it to scripts/ of a PocketBun checkout. The scenarios, the load and the report are the ones of PocketBun. Only what
// the scenarios do between the measurements with the app of PocketBun goes through HTTP and the database file here.
//
// POCKETDOX_BIN is the program of app.dart. The other variables are the ones of bench_run_upstream_pocketbun.ts.
import { Database } from "bun:sqlite";
import { createHmac } from "node:crypto";
import { mkdir, mkdtemp, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { setBenchIterationLimit } from "./bench_upstream_pocketbun/bench.ts";
import { Runner } from "./bench_upstream_pocketbun/module.ts";

const env = process.env;
const bin = env.POCKETDOX_BIN ?? "";
const run = env.POCKETBUN_BENCHMARK_RUN ?? "create,auth,search,custom,delete";
const warmup = Number(env.POCKETBUN_BENCHMARK_WARMUP_REQUESTS ?? "300");
const isolates = env.POCKETBUN_BENCH_SERVER_WORKERS ?? "1";
const resultFile = env.POCKETBUN_BENCHMARK_RESULT_FILE ?? "/tmp/pocketdox-benchmarks-latest.txt";
const port = Number(env.POCKETDOX_PORT ?? "18290");
const base = `http://${env.POCKETBUN_BENCH_TARGET_HOST ?? "127.0.0.1"}:${port}`;
const work = await mkdtemp(join(tmpdir(), "pocketdox-benchmarks-"));
const data = join(work, "pb_data");
const hooks = resolve(import.meta.dir, "../vendor/pocketbase-benchmarks/pb_hooks");

type Row = Record<string, any>;
let db: Database;
const sql = (text: string) => db.query<Row, []>(text.replace(/\{\{(.+?)\}\}/g, "`$1`"));

function token(record: Row, collection: string): string {
  const c = sql(`SELECT id, options FROM _collections WHERE name = '${collection}'`).get()!;
  const secret = JSON.parse(c.options).authToken.secret;
  const part = (v: object) => Buffer.from(JSON.stringify(v)).toString("base64url");
  const body = `${part({ alg: "HS256", typ: "JWT" })}.${part({
    type: "auth",
    id: record.id,
    collectionId: c.id,
    refreshable: true,
    exp: Math.floor(Date.now() / 1000) + 86_400,
  })}`;
  return `${body}.${createHmac("sha256", record.tokenKey + secret).update(body).digest("base64url")}`;
}

const record = (collection: string, order = "") => {
  const row = sql(`SELECT * FROM {{${collection}}} ${order} LIMIT 1`).get()!;
  return { ...row, Id: row.id, NewAuthToken: () => token(row, collection) };
};

async function api(method: string, path: string, body: unknown): Promise<Error | null> {
  const r = await fetch(base + path, {
    method,
    headers: { "Content-Type": "application/json", Authorization: record("_superusers").NewAuthToken() },
    body: JSON.stringify(body),
  });
  const text = await r.text();
  return r.ok ? null : new Error(`${method} ${path}: ${r.status} ${text.slice(0, 500)}`);
}

const ruleNames = ["listRule", "viewRule", "createRule", "updateRule", "deleteRule"];
const app = {
  FindCollectionByNameOrId(name: string) {
    const c = sql(`SELECT * FROM _collections WHERE name = '${name}' OR id = '${name}'`).get();
    if (!c) throw new Error(`no collection ${name}`);
    return { ...c, indexes: JSON.parse(c.indexes) };
  },
  Save: (c: Row) =>
    api("PATCH", `/api/collections/${c.id}`, {
      name: c.name,
      indexes: c.indexes,
      ...Object.fromEntries(ruleNames.map((r) => [r, c[r]])),
    }),
  db: () => ({ query: sql }),
  RecordQuery: (name: string) => ({
    OrderBy: (by: string) => ({ Limit: () => ({ One: () => record(name, `ORDER BY ${by}`) }) }),
    Limit: () => ({ One: () => record(name) }),
  }),
  CountRecords: (name: string) => sql(`SELECT COUNT(*) AS n FROM {{${name}}}`).get()!.n as number,
  RunInTransaction: (f: (tx: unknown) => Promise<Error | null>) => f(app),
  ImportCollectionsByMarshaledJSON: (json: string, deleteMissing: boolean) =>
    api("PUT", "/api/collections/import", { collections: JSON.parse(json), deleteMissing }),
  FindAllCollections: () =>
    sql("SELECT name, type FROM _collections").all().map((c) => ({ name: c.name as string, IsView: () => c.type === "view" })),
};

const made = Bun.spawnSync([bin, "superuser", "upsert", "test@example.com", "1234567890", `--dir=${data}`], { cwd: work });
if (made.exitCode !== 0) throw new Error(`superuser: ${made.stdout}${made.stderr}`);
const server = Bun.spawn(
  [
    bin, "serve", `--http=${new URL(base).host}`, `--dir=${data}`, `--hooksDir=${hooks}`, "--hooksPool=50",
    `--isolates=${isolates}`, "--queryTimeout=120", "--automigrate=false",
  ],
  { cwd: work, stdio: ["ignore", "inherit", "inherit"] },
);

let text = "";
let failed: Error | null = null;
try {
  for (let i = 0; ; i++) {
    if (server.exitCode !== null || i > 600) throw new Error("the server does not start");
    if (await fetch(`${base}/api/health`).then((r) => r.ok, () => false)) break;
    await Bun.sleep(100);
  }
  db = new Database(join(data, "data.db"));
  db.exec("PRAGMA busy_timeout = 10000");
  const tests = run.split(",");
  if (warmup > 0 && tests[0] === "create") {
    setBenchIterationLimit(warmup);
    failed = await new Runner(app as never, base, []).run(tests);
    setBenchIterationLimit(0);
    console.log(`Untimed benchmark warmup completed. ${failed ?? ""}`);
  }
  if (!failed) {
    const write = (s: string) => {
      text += s;
      process.stdout.write(s);
    };
    failed = await new Runner(app as never, base, [{ write }]).run(tests);
  }
} finally {
  server.kill();
  await server.exited;
  await rm(work, { recursive: true, force: true });
}
if (failed) throw failed;
await mkdir(dirname(resultFile), { recursive: true });
await writeFile(
  resultFile,
  `# PocketDox Upstream-Port Benchmark Result\n\n- timestamp: ${new Date().toISOString()}\n- tests: ${run}\n` +
    `- isolates: ${isolates}\n- load generator: ${env.POCKETBUN_BENCH_EXTERNAL_LOAD_URL ?? "co-located"}\n` +
    `- warmup request target/cap: ${warmup}\n\n${text}\n`,
);
