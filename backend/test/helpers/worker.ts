// Kjører hele workeren mot en ekte SQLite-database i minnet (node:sqlite), med alle
// migreringene, så testene sjekker tilgangsreglene slik de virker i produksjon.
// D1 og R2 etterlignes med det lille vi bruker av dem.

import { readFileSync, readdirSync } from "node:fs";
import { join } from "node:path";
import { DatabaseSync, type StatementSync } from "node:sqlite";
import worker from "../../src/index";
import type { Env } from "../../src/util";

const MIGRATIONS = join(__dirname, "../../migrations");

type Value = string | number | null;

function toSql(v: unknown): Value {
  if (v === undefined || v === null) return null;
  if (typeof v === "boolean") return v ? 1 : 0;
  return v as Value;
}

class Stmt {
  constructor(
    private db: DatabaseSync,
    private sql: string,
    private args: Value[] = [],
  ) {}
  bind(...args: unknown[]) {
    return new Stmt(this.db, this.sql, args.map(toSql));
  }
  private prepared(): StatementSync {
    return this.db.prepare(this.sql);
  }
  private returnsRows() {
    return /^\s*(SELECT|WITH)\b/i.test(this.sql) || /\bRETURNING\b/i.test(this.sql);
  }
  async first<T>(col?: string): Promise<T | null> {
    const row = (this.prepared().all(...this.args)[0] ?? null) as Record<string, unknown> | null;
    if (row && col) return row[col] as T;
    return row as T | null;
  }
  async all<T>() {
    return { results: this.prepared().all(...this.args) as T[], success: true, meta: { changes: 0 } };
  }
  async run() {
    if (this.returnsRows()) {
      const results = this.prepared().all(...this.args);
      return { results, success: true, meta: { changes: results.length } };
    }
    const r = this.prepared().run(...this.args);
    return { results: [], success: true, meta: { changes: Number(r.changes) } };
  }
  /** Brukes av batch: SELECT/RETURNING gir rader, resten endringer. */
  exec() {
    return this.returnsRows() ? this.all() : this.run();
  }
}

class FakeD1 {
  constructor(readonly db: DatabaseSync) {}
  prepare(sql: string) {
    return new Stmt(this.db, sql);
  }
  async batch(stmts: Stmt[]) {
    this.db.exec("BEGIN");
    try {
      const out = [];
      for (const s of stmts) out.push(await s.exec());
      this.db.exec("COMMIT");
      return out;
    } catch (e) {
      this.db.exec("ROLLBACK");
      throw e;
    }
  }
}

class FakeR2 {
  objects = new Map<string, { data: ArrayBuffer; contentType?: string }>();
  async put(key: string, value: ArrayBuffer | ReadableStream | string, opts?: { httpMetadata?: { contentType?: string } }) {
    const data = await new Response(value as BodyInit).arrayBuffer();
    this.objects.set(key, { data, contentType: opts?.httpMetadata?.contentType });
    return { key, size: data.byteLength };
  }
  async get(key: string, _opts?: unknown) {
    const o = this.objects.get(key);
    return o ? { body: new Blob([o.data]).stream(), httpMetadata: { contentType: o.contentType }, size: o.data.byteLength } : null;
  }
  async head(key: string) {
    const o = this.objects.get(key);
    return o ? { size: o.data.byteLength, httpMetadata: { contentType: o.contentType }, httpEtag: '"x"' } : null;
  }
  async delete(key: string) {
    this.objects.delete(key);
  }
}

export interface TestApp {
  env: Env;
  sql: DatabaseSync;
  media: FakeR2;
  call: (method: string, path: string, opts?: { token?: string; body?: unknown; raw?: BodyInit; contentType?: string; headers?: Record<string, string> }) => Promise<{ status: number; json: any }>;
  /** Logger inn med koden og gir token. */
  login: (code: string) => Promise<string>;
}

export function createApp(extra: Partial<Env> = {}): TestApp {
  const sql = new DatabaseSync(":memory:");
  for (const f of readdirSync(MIGRATIONS).filter((f) => f.endsWith(".sql")).sort()) {
    sql.exec(readFileSync(join(MIGRATIONS, f), "utf8"));
  }
  sql.exec("PRAGMA foreign_keys = ON");
  const media = new FakeR2();
  const env = { DB: new FakeD1(sql), MEDIA: media, ...extra } as unknown as Env;
  const app: TestApp = {
    env,
    sql,
    media,
    async call(method, path, opts = {}) {
      const headers: Record<string, string> = { "cf-connecting-ip": "10.0.0.1" };
      if (opts.token) headers.authorization = `Bearer ${opts.token}`;
      Object.assign(headers, opts.headers);
      let reqBody: BodyInit | undefined;
      if (opts.raw !== undefined) {
        reqBody = opts.raw;
        headers["content-type"] = opts.contentType ?? "application/octet-stream";
      } else if (opts.body !== undefined) {
        reqBody = JSON.stringify(opts.body);
        headers["content-type"] = "application/json";
      }
      const res = await worker.fetch(new Request(`https://api.test${path}`, { method, headers, body: reqBody }), env);
      return { status: res.status, json: await res.json().catch(() => null) };
    },
    async login(code) {
      const r = await app.call("POST", "/login", { body: { code } });
      if (r.status !== 200) throw new Error(`Innlogging feilet: ${JSON.stringify(r.json)}`);
      return r.json.token;
    },
  };
  return app;
}
