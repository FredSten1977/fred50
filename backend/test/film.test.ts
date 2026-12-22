import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import index from "../src/index";
import { type TestApp, createApp } from "./helpers/worker";

const HOST = "5050";
const KARI = "2404";
const OLA = "1111";

let app: TestApp;
let host: string;
let kari: string;
let ola: string;
beforeEach(async () => {
  // Dagen etter festen, så opptakstider fra festen ikke regnes som fremtid.
  vi.useFakeTimers({ toFake: ["Date"] });
  vi.setSystemTime(new Date("2027-04-26T12:00:00Z"));
  app = createApp();
  app.sql.exec(`INSERT INTO guests (code, name, plus_one, created_at) VALUES ('${KARI}', 'Kari Nordmann', 1, 'x'), ('${OLA}', 'Ola Hansen', 0, 'x')`);
  host = await app.login(HOST);
  kari = await app.login(KARI);
  ola = await app.login(OLA);
});

afterEach(() => vi.useRealTimers());

const upload = async (token: string, type = "image/jpeg", headers: Record<string, string> = {}) =>
  (await app.call("POST", "/media", { token, raw: new Uint8Array([1, 2, 3]), contentType: type, headers })).json.key as string;
const film = async () => (await app.call("GET", "/host/film", { token: host })).json;
const setCreated = (table: string, id: number, at: string) => app.sql.exec(`UPDATE ${table} SET created_at = '${at}' WHERE id = ${id}`);

describe("minnefilmen", () => {
  it("er bare for verten", async () => {
    expect((await app.call("GET", "/host/film")).status).toBe(401);
    expect((await app.call("GET", "/host/film", { token: kari })).status).toBe(403);
    const res = await index.fetch(new Request("https://api.test/host/film/side", { headers: { authorization: `Bearer ${kari}` } }), app.env);
    expect(res.status).toBe(403);
  });

  it("lagrer opptakstid og lengde fra appen, og tåler at de mangler eller er tull", async () => {
    const a = await upload(kari, "video/mp4", { "x-taken-at": "2027-04-24T21:15:03+02:00", "x-duration": "12.34" });
    const b = await upload(kari, "image/jpeg", { "x-taken-at": "tull" });
    const c = await upload(kari, "image/jpeg", { "x-taken-at": "2999-01-01T00:00:00Z", "x-duration": "5" });
    const rows = app.sql.prepare("SELECT * FROM media_meta ORDER BY media_key").all() as Record<string, unknown>[];
    expect(rows).toHaveLength(1);
    expect(rows[0]).toMatchObject({ media_key: a, taken_at: "2027-04-24T19:15:03Z", duration: 12.3 });
    expect([b, c].every((k) => typeof k === "string")).toBe(true);
    // Med i minneboken også.
    const book = (await app.call("GET", "/host/minnebok", { token: host })).json;
    expect(book.tables.media_meta[0].media_key).toBe(a);
  });

  it("setter minnene år for år, så uten årstall, så resten etter når det skjedde", async () => {
    const old = await upload(ola, "image/jpeg", { "x-taken-at": "1988-06-01T12:00:00Z" });
    const partyPic = await upload(kari, "image/jpeg", { "x-taken-at": "2027-04-24T20:00:00Z" });
    const partyVid = await upload(ola, "video/mp4", { "x-taken-at": "2027-04-24T22:00:00Z", "x-duration": "9" });

    const m1 = (await app.call("POST", "/memories", { token: kari, body: { year: 1999, text: "Russetiden" } })).json.memory;
    const m2 = (await app.call("POST", "/memories", { token: ola, body: { year: 1985, text: "Første skoledag" } })).json.memory;
    await app.call("POST", "/memories", { token: ola, body: { year: null, text: "", media_key: old } }); // år fra bildet: 1988
    await app.call("POST", "/memories", { token: kari, body: { year: null, text: "Den gangen på hytta" } });
    expect(m1.id && m2.id).toBeTruthy();

    // Delt dagen etter, men tatt på festen: havner på festen.
    const p1 = (await app.call("POST", "/posts", { token: kari, body: { text: "Kvelden!", media_key: partyPic } })).json.post;
    setCreated("posts", p1.id, "2027-04-25T10:00:00Z");
    const p2 = (await app.call("POST", "/posts", { token: ola, body: { text: "", media_key: partyVid } })).json.post;
    setCreated("posts", p2.id, "2027-04-25T11:00:00Z");
    const mid = (await app.call("POST", "/posts", { token: kari, body: { text: "Midt i talene" } })).json.post;
    setCreated("posts", mid.id, "2027-04-24T21:00:00Z");
    const p3 = (await app.call("POST", "/posts", { token: ola, body: { text: "Gleder meg" } })).json.post;
    setCreated("posts", p3.id, "2027-01-10T10:00:00Z");
    await app.call("POST", "/greetings/mine", { token: kari, body: { text: "Gratulerer med dagen, Fredrik!" } });
    app.sql.exec("UPDATE greetings SET created_at = '2027-04-24T08:00:00Z'");

    const f = await film();
    expect(f.chapters.map((c: { title: string }) => c.title)).toEqual(["1985", "1988", "1999", "Uten årstall", "Januar 2027", "April 2027"]);
    const april = f.chapters[5].scenes.map((s: { source: string; text: string }) => s.source + ":" + s.text);
    expect(april).toEqual(["greetings:Gratulerer med dagen, Fredrik!", "posts:Kvelden!", "posts:Midt i talene", "posts:"]);

    const kinds = f.slides.map((s: { kind: string }) => s.kind);
    expect(kinds[0]).toBe("title");
    const vid = f.slides.find((s: { kind: string }) => s.kind === "video");
    expect(vid).toMatchObject({ media_key: partyVid, seconds: 9, who: "Ola Hansen" });
    const pic = f.slides.find((s: { media_key?: string }) => s.media_key === partyPic);
    expect(pic).toMatchObject({ kind: "image", text: "Kvelden!", who: "Kari Nordmann" });
    expect(f.media.sort()).toEqual([old, partyPic, partyVid].sort());
    expect(f.seconds).toBeGreaterThan(0);
  });

  it("gir en dag med mye eget kapittel", async () => {
    for (let n = 0; n < 5; n++) {
      const p = (await app.call("POST", "/posts", { token: kari, body: { text: `Innlegg ${n}` } })).json.post;
      setCreated("posts", p.id, `2027-04-24T1${n}:00:00Z`);
    }
    expect((await film()).chapters.map((c: { title: string }) => c.title)).toEqual(["Lørdag 24. april 2027"]);
  });

  it("viser avspilleren med media fra serveren eller fra mappen ved siden av", async () => {
    const img = await upload(kari);
    await app.call("POST", "/memories", { token: kari, body: { year: 1999, text: "</script><b>hei</b>", media_key: img } });
    const get = async (q = "") => {
      const res = await index.fetch(new Request(`https://api.test/host/film/side${q}`, { headers: { authorization: `Bearer ${host}` } }), app.env);
      return { status: res.status, text: await res.text() };
    };
    const page = await get();
    expect(page.status).toBe(200);
    expect(page.text).toContain('"https://api.test/media/"');
    expect(page.text).toContain(img);
    expect(page.text).not.toContain("</script><b>");
    expect((await get("?offline=1")).text).toContain('const base = "media/"');
  });
});
