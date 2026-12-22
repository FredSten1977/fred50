import { beforeEach, describe, expect, it, vi } from "vitest";
import { type TestApp, createApp } from "./helpers/worker";

const push = vi.hoisted(() => vi.fn(async () => {}));
vi.mock("../src/push", async (orig) => ({ ...(await orig<typeof import("../src/push")>()), sendPush: push }));

const HOST = "5050";
const TOASTMASTER = "3816"; // Christian, satt i migrering 0002
const KARI = "2404";
const OLA = "1111";

let app: TestApp;
let host: string, tm: string, kari: string, ola: string;
beforeEach(async () => {
  push.mockClear();
  app = createApp();
  app.sql.exec(`INSERT INTO guests (code, name, plus_one, created_at) VALUES ('${KARI}', 'Kari Nordmann', 1, 'x'), ('${OLA}', 'Ola Hansen', 0, 'x')`);
  [host, tm, kari, ola] = await Promise.all([HOST, TOASTMASTER, KARI, OLA].map((c) => app.login(c)));
});

const signUp = (token: string, extra: Record<string, unknown> = {}) =>
  app.call("POST", "/speeches", { token, body: { relation: "Barndomsvenn", av_needs: false, part: "main", note: "Trenger mikrofon", ...extra } });
const get = async (token: string) => (await app.call("GET", "/speeches", { token })).json;
const pushTo = (title: string) => push.mock.calls.filter((c: any[]) => c[2].title === title).map((c: any[]) => c[1]);

describe("påmelding", () => {
  it("gjesten melder seg på, toastmaster og verten får varsel, toastmaster ser alt", async () => {
    const r = await signUp(kari, { co_speakers: "og Ola" });
    expect(r.status).toBe(200);
    expect(r.json.mine[0]).toMatchObject({ status: "pending", minutes: 3, co_speakers: "og Ola" });
    expect(r.json.program).toEqual([]);
    const christian = app.sql.prepare("SELECT id FROM guests WHERE code = ?").get(TOASTMASTER) as { id: number };
    const fredrik = app.sql.prepare("SELECT id FROM guests WHERE code = ?").get(HOST) as { id: number };
    expect(pushTo("Ny tale")).toEqual([[christian.id, fredrik.id]]);
    expect((push.mock.calls as any[])[0][2].body).not.toContain("mikrofon");
    const t = await get(tm);
    expect(t.role).toBe("toastmaster");
    expect(t.can_manage).toBe(true);
    expect(t.pending[0]).toMatchObject({ speaker_name: "Kari Nordmann", note: "Trenger mikrofon", relation: "Barndomsvenn" });
  });

  it("validerer og tillater bare én aktiv påmelding", async () => {
    expect((await signUp(kari, { minutes: 7 })).status).toBe(400);
    expect((await signUp(kari, { part: "natt" })).status).toBe(400);
    expect((await signUp(kari, { relation: "" })).status).toBe(400);
    expect((await signUp(kari)).status).toBe(200);
    expect((await signUp(kari)).status).toBe(409);
  });

  it("en tale som trekkes, havner i minnearkivet (migrering 0024)", async () => {
    const id = (await signUp(kari, { co_speakers: "og Ola" })).json.mine[0].id;
    await app.call("DELETE", `/speeches/${id}`, { token: kari });
    const rows = app.sql.prepare("SELECT source, source_id, event, data FROM memory_archive").all() as { source: string; source_id: number; event: string; data: string }[];
    expect(rows).toHaveLength(1);
    expect(rows[0]).toMatchObject({ source: "speeches", source_id: id, event: "deleted" });
    expect(JSON.parse(rows[0].data)).toMatchObject({ co_speakers: "og Ola", relation: "Barndomsvenn", note: "Trenger mikrofon", status: "pending" });
  });

  it("gjesten kan trekke sin egen, ikke andres", async () => {
    const id = (await signUp(kari)).json.mine[0].id;
    expect((await app.call("DELETE", `/speeches/${id}`, { token: ola })).status).toBe(403);
    expect((await app.call("DELETE", `/speeches/${id}`, { token: kari })).json.mine).toEqual([]);
  });
});

describe("lyd/video", () => {
  it("gjesten må svare på lyd/video, ikke lengde", async () => {
    expect((await signUp(kari, { av_needs: undefined })).status).toBe(400);
    expect((await signUp(kari, { av_needs: "ja" })).status).toBe(400);
    expect((await signUp(kari, { av_needs: true })).status).toBe(400); // må si hva
    const r = await signUp(kari, { av_needs: true, av_details: "Viser en video fra 1990" });
    expect(r.status).toBe(200);
    expect(r.json.mine[0]).toMatchObject({ av_needs: true, av_details: "Viser en video fra 1990" });
    expect((push.mock.calls as any[])[0][2].body).toContain("trenger lyd/video: Viser en video fra 1990");
  });

  it("toastmaster og verten ser lyd/video", async () => {
    await signUp(kari, { av_needs: true, av_details: "Musikk" });
    await signUp(ola);
    for (const token of [tm, host]) {
      const p = (await get(token)).pending;
      expect(p.find((s: any) => s.speaker_name === "Kari Nordmann")).toMatchObject({ av_needs: true, av_details: "Musikk" });
      expect(p.find((s: any) => s.speaker_name === "Ola Hansen")).toMatchObject({ av_needs: false, av_details: "" });
    }
  });

  it("eldre app-bygg som sender minutter, fungerer fortsatt", async () => {
    const r = await signUp(kari, { av_needs: undefined, minutes: 5 });
    expect(r.status).toBe(200);
    expect(r.json.mine[0]).toMatchObject({ minutes: 5, av_needs: null });
  });
});

describe("overraskelse", () => {
  it("verten ser navn og antall, men ikke notater; gjester ser ikke kjøreplanen", async () => {
    const id = (await signUp(kari)).json.mine[0].id;
    await signUp(ola);
    await app.call("POST", `/speeches/${id}/decision`, { token: tm, body: { approve: true } });
    const h = await get(host);
    expect(h.can_manage).toBe(false);
    expect(h.pending).toHaveLength(1);
    expect(h.pending[0].speaker_name).toBe("Ola Hansen");
    expect(h.pending[0].note).toBeUndefined();
    expect(h.pending[0].relation).toBeUndefined();
    expect(h.pending_count).toBe(1);
    expect(h.program).toHaveLength(1);
    expect(h.program[0].speaker_name).toBe("Kari Nordmann");
    expect(h.program[0].note).toBeUndefined();
    expect(h.program[0].relation).toBeUndefined();
    const o = await get(ola);
    expect(o.program).toEqual([]);
    expect(o.total_minutes).toBeNull();
    expect((await app.call("POST", `/speeches/${id}/decision`, { token: host, body: { approve: false } })).status).toBe(403);
    expect((await app.call("POST", "/speeches/next", { token: kari })).status).toBe(403);
  });

  it("uten toastmaster styrer verten selv", async () => {
    app.sql.exec("UPDATE guests SET is_toastmaster = 0");
    await signUp(kari);
    const h = await get(host);
    expect(h.can_manage).toBe(true);
    expect(h.pending[0].note).toBe("Trenger mikrofon");
  });

  it("verten velger toastmaster", async () => {
    const olaId = (app.sql.prepare("SELECT id FROM guests WHERE code = ?").get(OLA) as { id: number }).id;
    expect((await app.call("POST", `/guests/${olaId}/toastmaster`, { token: kari, body: { on: true } })).status).toBe(403);
    await app.call("POST", `/guests/${olaId}/toastmaster`, { token: host, body: { on: true } });
    expect((await get(ola)).can_manage).toBe(true);
    expect((await app.call("GET", "/me", { token: ola })).json.guest.is_toastmaster).toBe(true);
  });
});

describe("kjøreplan og festkvelden", () => {
  async function approveAll() {
    const ids: number[] = [];
    for (const [t, part] of [
      [kari, "dessert"],
      [ola, "starter"],
      [host, "main"],
    ] as const) {
      const id = (await signUp(t, { part })).json.mine[0].id;
      await app.call("POST", `/speeches/${id}/decision`, { token: tm, body: { approve: true } });
      ids.push(id);
    }
    return ids;
  }

  it("godkjente sorteres etter del av kvelden og kan flyttes", async () => {
    const [k, o, h] = await approveAll();
    expect((await get(tm)).program.map((s: any) => s.id)).toEqual([o, h, k]);
    const r = await app.call("POST", "/speeches/order", { token: tm, body: { ids: [k, o] } });
    expect(r.json.program.map((s: any) => s.id)).toEqual([k, o, h]);
    expect(r.json.total_minutes).toBe(9);
    const e = await app.call("POST", `/speeches/${h}/edit`, { token: tm, body: { minutes: 6 } });
    expect(e.json.total_minutes).toBe(12);
  });

  it("avslag med hilsen går til gjesten", async () => {
    const id = (await signUp(kari)).json.mine[0].id;
    await app.call("POST", `/speeches/${id}/decision`, { token: tm, body: { approve: false, reply: "Ta den i vielsen heller!" } });
    expect((await get(kari)).mine[0]).toMatchObject({ status: "declined", reply: "Ta den i vielsen heller!" });
    expect(pushTo("Om talen din")).toHaveLength(1);
    expect((await signUp(kari)).status).toBe(200); // kan prøve igjen
  });

  it("start neste: alle ser hvem som taler, bare neste taler får vite at det er dem", async () => {
    const [k, o, h] = await approveAll(); // rekkefølge: Ola, Fredrik, Kari
    const kariId = (app.sql.prepare("SELECT id FROM guests WHERE code = ?").get(KARI) as { id: number }).id;
    const hostId = (app.sql.prepare("SELECT id FROM guests WHERE code = ?").get(HOST) as { id: number }).id;
    push.mockClear();

    let s = (await app.call("POST", "/speeches/next", { token: tm })).json;
    expect(s.live.current).toMatchObject({ id: o, speaker_name: "Ola Hansen" });
    expect(s.live.next.id).toBe(h);
    expect(pushTo("Talene starter!")).toEqual([null]);
    expect(pushTo("Du er neste!")).toEqual([[hostId]]);

    const kv = await get(kari);
    expect(kv.live.current.speaker_name).toBe("Ola Hansen");
    expect(kv.live.next).toBeNull();
    expect(kv.live.next_is_me).toBe(false);
    expect((await get(host)).live.next_is_me).toBe(true);

    push.mockClear();
    s = (await app.call("POST", "/speeches/next", { token: tm })).json;
    expect(s.live.current.id).toBe(h);
    expect(pushTo("Talene starter!")).toEqual([]);
    expect(pushTo("Du er neste!")).toEqual([[kariId]]);

    await app.call("POST", "/speeches/next", { token: tm });
    s = (await app.call("POST", "/speeches/next", { token: tm })).json;
    expect(s.live).toMatchObject({ current: null, finished: true, remaining: 0 });
    expect((await app.call("DELETE", `/speeches/${k}`, { token: kari })).status).toBe(200);

    s = (await app.call("POST", "/speeches/reset", { token: tm })).json;
    expect(s.live).toMatchObject({ started: false, remaining: 2 });
  });

  it("pågående tale kan ikke trekkes, og stopp avslutter den", async () => {
    await approveAll();
    const s = (await app.call("POST", "/speeches/next", { token: tm })).json;
    const id = s.live.current.id;
    expect((await app.call("DELETE", `/speeches/${id}`, { token: ola })).status).toBe(409);
    const stopped = (await app.call("POST", "/speeches/stop", { token: tm })).json;
    expect(stopped.live).toMatchObject({ current: null, started: true, remaining: 2 });
  });
});
