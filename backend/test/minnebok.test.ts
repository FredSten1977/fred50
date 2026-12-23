import { beforeEach, describe, expect, it } from "vitest";
import index from "../src/index";
import { type TestApp, createApp } from "./helpers/worker";

const HOST = "5050";
const KARI = "2404";
const OLA = "1111";

let app: TestApp;
let host: string;
let kari: string;
let ola: string;
let kariId: number;
beforeEach(async () => {
  app = createApp();
  app.sql.exec(`INSERT INTO guests (code, name, plus_one, created_at) VALUES ('${KARI}', 'Kari Nordmann', 1, 'x'), ('${OLA}', 'Ola Hansen', 0, 'x')`);
  host = await app.login(HOST);
  kari = await app.login(KARI);
  ola = await app.login(OLA);
  kariId = (await app.call("GET", "/me", { token: kari })).json.guest.id;
});

const upload = async (token: string, type = "image/jpeg") =>
  (await app.call("POST", "/media", { token, raw: new Uint8Array([1, 2, 3]), contentType: type })).json.key as string;
const book = async () => (await app.call("GET", "/host/minnebok", { token: host })).json;
/** Henter HTML-siden (app.call leser bare JSON). */
async function worker(a: TestApp, path: string, token: string) {
  const res = await index.fetch(new Request(`https://api.test${path}`, { headers: { authorization: `Bearer ${token}` } }), a.env);
  return { status: res.status, text: await res.text() };
}
const page = (offline = false) => worker(app, `/host/minnebok/side${offline ? "?offline=1" : ""}`, host);

describe("minneboken", () => {
  it("er bare for verten", async () => {
    expect((await app.call("GET", "/host/minnebok")).status).toBe(401);
    expect((await app.call("GET", "/host/minnebok", { token: kari })).status).toBe(403);
    expect((await worker(app, "/host/minnebok/side", kari)).status).toBe(403);
  });

  it("samler alt gjestene har fylt inn, uten innloggingskodene", async () => {
    const img = await upload(kari);
    const post = (await app.call("POST", "/posts", { token: kari, body: { text: "Gleder meg!", media_key: img } })).json.post;
    await app.call("POST", `/posts/${post.id}/comments`, { token: ola, body: { text: "Samme her" } });
    await app.call("POST", "/memories", { token: ola, body: { year: 1999, text: "Russetiden" } });
    await app.call("POST", "/greetings/mine", { token: kari, body: { text: "Gratulerer!" } });
    const b = await book();
    expect(b.tables.posts[0]).toMatchObject({ text: "Gleder meg!", media_key: img });
    expect(b.tables.post_comments[0].text).toBe("Samme her");
    expect(b.tables.memories[0]).toMatchObject({ year: 1999, text: "Russetiden" });
    expect(b.tables.greetings[0].text).toBe("Gratulerer!");
    expect(b.tables.speeches).toEqual([]); // finnes ikke på main, men stopper ingenting
    expect(b.media).toEqual([img]);
    expect(JSON.stringify(b)).not.toContain(KARI);

    const html = await page();
    expect(html.status).toBe(200);
    expect(html.text).toContain("Gleder meg!");
    expect(html.text).toContain("Russetiden");
    expect(html.text).toContain(`https://api.test/media/${img}`);
    expect((await page(true)).text).toContain(`src="media/${img}"`);
  });

  it("tar vare på det som slettes, og filene blir liggende", async () => {
    const img = await upload(kari);
    const video = await upload(kari, "video/mp4");
    const post = (await app.call("POST", "/posts", { token: kari, body: { text: "Slettes snart", media_key: img } })).json.post;
    const c = (await app.call("POST", `/posts/${post.id}/comments`, { token: ola, body: { text: "Kommentar" } })).json.comment;
    expect((await app.call("DELETE", `/comments/${c.id}`, { token: ola })).status).toBe(200);
    expect((await app.call("DELETE", `/posts/${post.id}`, { token: host })).status).toBe(200);
    const mem = (await app.call("POST", "/memories", { token: kari, body: { text: "Hemmelig minne", media_key: video } })).json.memory;
    await app.call("DELETE", `/memories/${mem.id}`, { token: kari });

    // Gjestene ser ingenting av det.
    expect((await app.call("GET", "/posts", { token: ola })).json.posts).toEqual([]);
    expect(app.media.objects.has(img)).toBe(true);
    expect(app.media.objects.has(video)).toBe(true);

    const archive = (await book()).tables.memory_archive;
    expect(archive.map((a: { source: string; event: string }) => `${a.source}:${a.event}`)).toEqual([
      "post_comments:deleted",
      "posts:deleted",
      "memories:deleted",
    ]);
    expect(archive[1].data).toMatchObject({ text: "Slettes snart", media_key: img });
    const html = (await page()).text;
    expect(html).toContain("Slettet eller endret underveis");
    expect(html).toContain("Hemmelig minne");
    expect(html).toContain(video);
  });

  it("tar vare på forrige versjon av en hilsen og bilder som tas ut", async () => {
    const a = await upload(kari);
    const b = await upload(kari);
    await app.call("POST", "/greetings/mine", { token: kari, body: { text: "Første utkast", media_keys: [a, b] } });
    await app.call("POST", "/greetings/mine", { token: kari, body: { text: "Endelig hilsen", media_keys: [b] } });
    await app.call("POST", "/greetings/mine", { token: kari, body: { text: "Endelig hilsen", media_keys: [b] } });
    const archive = (await book()).tables.memory_archive;
    expect(archive).toHaveLength(2);
    expect(archive[0]).toMatchObject({ source: "greetings", event: "replaced", data: { text: "Første utkast" } });
    expect(archive[1]).toMatchObject({ source: "greeting_media", event: "removed", data: { media_key: a, guest_id: kariId } });
    expect(app.media.objects.has(a)).toBe(true);

    // Trekkes hilsenen, kommer også bildene med i arkivet.
    await app.call("DELETE", "/greetings/mine", { token: kari });
    const last = (await book()).tables.memory_archive.find((x: { source: string; event: string }) => x.source === "greetings" && x.event === "deleted");
    expect(last.data).toMatchObject({ text: "Endelig hilsen", media: [{ media_key: b, media_type: "image" }] });
    expect(app.media.objects.has(b)).toBe(true);
  });

  it("tar vare på alt fra en gjest verten fjerner", async () => {
    const img = await upload(kari);
    await app.call("POST", "/me/photo", { token: kari, body: { media_key: img } });
    await app.call("POST", "/memories", { token: kari, body: { year: 2001, text: "Kari husker" } });
    await app.call("POST", "/messages", { token: kari, body: { text: "Hei Fredrik" } });
    expect((await app.call("DELETE", `/guests/${kariId}`, { token: host })).status).toBe(200);

    const b = await book();
    expect(b.tables.guests.map((g: { name: string }) => g.name)).not.toContain("Kari Nordmann");
    const sources = b.tables.memory_archive.map((a: { source: string }) => a.source);
    expect(sources).toEqual(expect.arrayContaining(["guests", "memories", "messages"]));
    const guest = b.tables.memory_archive.find((a: { source: string }) => a.source === "guests");
    expect(guest.data).toMatchObject({ name: "Kari Nordmann", photo_key: img });
    expect(guest.data.code).toBeUndefined();
    expect(b.media).toContain(img);
    expect(app.media.objects.has(img)).toBe(true);

    const html = (await page()).text;
    expect(html).toContain("Kari husker");
    expect(html).toContain("Fjernede gjester: Kari Nordmann");
  });

  it("escaper det gjestene skriver", async () => {
    await app.call("POST", "/posts", { token: kari, body: { text: "<script>alert(1)</script>" } });
    const html = (await page()).text;
    expect(html).not.toContain("<script>alert(1)");
    expect(html).toContain("&lt;script&gt;");
  });
});
