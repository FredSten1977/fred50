import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { openLegevakt } from "../src/legevakt";
import { resetReconcileThrottle } from "../src/playlists";
import { type TestApp, createApp } from "./helpers/worker";

const HOST = "5050";
const KARI = "2404";
const OLA = "1111";

/** Testgjester (kodene i migreringen er ekte gjester). */
function seedGuests(app: TestApp) {
  app.sql.exec(`INSERT INTO guests (code, name, plus_one, created_at) VALUES ('${KARI}', 'Kari Nordmann', 1, 'x'), ('${OLA}', 'Ola Hansen', 0, 'x')`);
}
const TRACK_ID = "4uLU6hMCjMI75M1A2tKUQC";

function spotifyTrack(id = TRACK_ID) {
  return {
    id,
    name: "Never Gonna Give You Up",
    duration_ms: 213000,
    artists: [{ name: "Rick Astley" }],
    album: { name: "Whenever You Need Somebody", images: [{ url: "https://i.scdn.co/big", width: 640 }, { url: "https://i.scdn.co/mid", width: 300 }] },
    external_urls: { spotify: `https://open.spotify.com/track/${id}` },
  };
}

let app: TestApp;
beforeEach(() => {
  resetReconcileThrottle();
  app = createApp({ SPOTIFY_CLIENT_ID: "id", SPOTIFY_CLIENT_SECRET: "secret" });
  seedGuests(app);
  vi.stubGlobal(
    "fetch",
    vi.fn(async (url: string) => {
      if (url.startsWith("https://accounts.spotify.com")) return Response.json({ access_token: "t", expires_in: 3600 });
      if (url.includes("/v1/search")) return Response.json({ tracks: { items: [spotifyTrack()] } });
      if (url.includes("/v1/tracks/")) return Response.json(spotifyTrack(url.split("/v1/tracks/")[1].split("?")[0]));
      throw new Error(`Uventet fetch ${url}`);
    }),
  );
});
afterEach(() => vi.unstubAllGlobals());

describe("innlogging", () => {
  it("logger inn med firesifret kode", async () => {
    const r = await app.call("POST", "/login", { body: { code: KARI } });
    expect(r.status).toBe(200);
    expect(r.json.guest).toMatchObject({ name: "Kari Nordmann", is_host: false, plus_one: true });
    const me = await app.call("GET", "/me", { token: r.json.token });
    expect(me.json.guest.name).toBe("Kari Nordmann");
  });
  it("avviser feil kode og krever innlogging", async () => {
    expect((await app.call("POST", "/login", { body: { code: "0000" } })).status).toBe(401);
    expect((await app.call("POST", "/login", { body: { code: "12" } })).status).toBe(400);
    expect((await app.call("GET", "/posts")).status).toBe(401);
  });
});

describe("svar", () => {
  it("avmelding krever melding og havner hos verten", async () => {
    const kari = await app.login(KARI);
    expect((await app.call("POST", "/rsvp", { token: kari, body: { status: "declined" } })).status).toBe(400);
    const ok = await app.call("POST", "/rsvp", { token: kari, body: { status: "declined", message: "Er i Bergen, beklager!" } });
    expect(ok.json.guest.rsvp).toBe("declined");
    const host = await app.login(HOST);
    const inbox = await app.call("GET", "/messages", { token: host });
    expect(inbox.json.messages[0]).toMatchObject({ kind: "decline", text: "Er i Bergen, beklager!", guest_name: "Kari Nordmann" });
  });

  it("«kanskje» er ikke lenger et gyldig svar", async () => {
    const kari = await app.login(KARI);
    expect((await app.call("POST", "/rsvp", { token: kari, body: { status: "maybe" } })).status).toBe(400);
    const ok = await app.call("POST", "/rsvp", { token: kari, body: { status: "coming" } });
    expect(ok.json.guest.rsvp).toBe("coming");
  });
});

describe("meldinger til verten", () => {
  it("gjester ser bare sine egne, verten ser alle", async () => {
    const kari = await app.login(KARI);
    const ola = await app.login(OLA);
    await app.call("POST", "/messages", { token: kari, body: { text: "Kan jeg ta med gitaren?" } });
    await app.call("POST", "/messages", { token: ola, body: { text: "Hei!" } });
    expect((await app.call("GET", "/messages", { token: ola })).json.messages).toHaveLength(1);
    expect((await app.call("GET", "/messages", { token: await app.login(HOST) })).json.messages).toHaveLength(2);
  });

  it("verten svarer, og bare gjesten som skrev ser svaret", async () => {
    const kari = await app.login(KARI);
    const ola = await app.login(OLA);
    const host = await app.login(HOST);
    const m = (await app.call("POST", "/messages", { token: kari, body: { text: "Kan jeg ta med gitaren?" } })).json.message;

    expect((await app.call("POST", `/messages/${m.id}/reply`, { token: ola, body: { text: "Ja" } })).status).toBe(403);
    expect((await app.call("POST", `/messages/${m.id}/reply`, { token: host, body: { text: " " } })).status).toBe(400);
    expect((await app.call("POST", "/messages/9999/reply", { token: host, body: { text: "Ja" } })).status).toBe(404);

    const r = await app.call("POST", `/messages/${m.id}/reply`, { token: host, body: { text: "Ja, ta den med!" } });
    expect(r.status).toBe(200);
    expect(r.json.message).toMatchObject({ reply: "Ja, ta den med!", reply_read: 0, is_read: 1 });

    const mine = (await app.call("GET", "/messages", { token: kari })).json.messages;
    expect(mine[0]).toMatchObject({ text: "Kan jeg ta med gitaren?", reply: "Ja, ta den med!", reply_read: 0 });
    expect((await app.call("GET", "/messages", { token: ola })).json.messages).toHaveLength(0);

    // Gjesten har sett svaret.
    expect((await app.call("POST", "/messages/replies/seen", { token: kari })).status).toBe(200);
    expect((await app.call("GET", "/messages", { token: kari })).json.messages[0].reply_read).toBe(1);

    // Et nytt svar erstatter det gamle og er ulest igjen.
    await app.call("POST", `/messages/${m.id}/reply`, { token: host, body: { text: "Husk kapoen" } });
    expect((await app.call("GET", "/messages", { token: kari })).json.messages[0]).toMatchObject({ reply: "Husk kapoen", reply_read: 0 });
  });

  it("svaret sendes som push til gjesten", async () => {
    const { generateKeyPairSync } = await import("node:crypto");
    const pem = generateKeyPairSync("ec", { namedCurve: "P-256" }).privateKey.export({ type: "pkcs8", format: "pem" }).toString();
    app = createApp({ APNS_KEY: pem, APNS_KEY_ID: "K", APNS_TEAM_ID: "T", APNS_TOPIC: "no.test" });
    seedGuests(app);
    const sent: { url: string; body: string }[] = [];
    vi.stubGlobal("fetch", vi.fn(async (url: string, init: RequestInit) => (sent.push({ url, body: String(init.body) }), new Response(""))));
    const kari = await app.login(KARI);
    const host = await app.login(HOST);
    await app.call("POST", "/devices", { token: kari, body: { token: "ab".repeat(32), environment: "production" } });
    const m = (await app.call("POST", "/messages", { token: kari, body: { text: "Hei" } })).json.message;
    sent.length = 0;
    await app.call("POST", `/messages/${m.id}/reply`, { token: host, body: { text: "Hei selv!" } });
    expect(sent).toHaveLength(1);
    expect(sent[0].url).toBe(`https://api.push.apple.com/3/device/${"ab".repeat(32)}`);
    expect(JSON.parse(sent[0].body)).toMatchObject({ aps: { alert: { title: "Svar fra Fredrik", body: "Hei selv!" } }, tab: "messages" });
  });
});

describe("hilsener til Fredrik", () => {
  it("gjesten ser bare sin egen hilsen og kan skrive den om", async () => {
    const kari = await app.login(KARI);
    const ola = await app.login(OLA);
    expect((await app.call("GET", "/greetings/mine", { token: kari })).json.greeting).toBeNull();
    await app.call("POST", "/greetings/mine", { token: kari, body: { text: "Kjære Fredrik ..." } });
    const r = await app.call("POST", "/greetings/mine", { token: kari, body: { text: "Kjære Fredrik, gratulerer!" } });
    expect(r.status).toBe(200);
    expect((await app.call("GET", "/greetings/mine", { token: kari })).json.greeting.text).toBe("Kjære Fredrik, gratulerer!");
    expect((await app.call("GET", "/greetings/mine", { token: ola })).json.greeting).toBeNull();
    expect((await app.call("POST", "/greetings/mine", { token: ola, body: { text: "  " } })).status).toBe(400);
  });
  it("bare verten kan lese hilsenboken", async () => {
    const kari = await app.login(KARI);
    const ola = await app.login(OLA);
    await app.call("POST", "/greetings/mine", { token: kari, body: { text: "Fra Kari" } });
    await app.call("POST", "/greetings/mine", { token: ola, body: { text: "Fra Ola" } });
    expect((await app.call("GET", "/greetings", { token: kari })).status).toBe(403);
    expect((await app.call("GET", "/greetings")).status).toBe(401);
    const book = await app.call("GET", "/greetings", { token: await app.login(HOST) });
    expect(book.json.greetings.map((g: { guest_name: string; text: string }) => [g.guest_name, g.text])).toEqual([
      ["Kari Nordmann", "Fra Kari"],
      ["Ola Hansen", "Fra Ola"],
    ]);
  });
  it("hilsenen kan ha bilder og video, og verten ser dem i boken", async () => {
    const kari = await app.login(KARI);
    const up = (type: string) => app.call("POST", "/media", { token: kari, raw: new Uint8Array([1, 2, 3]), contentType: type });
    const bilde = (await up("image/jpeg")).json.key;
    const video = (await up("video/mp4")).json.key;
    // Bare bilder/video uten tekst er lov.
    const r = await app.call("POST", "/greetings/mine", { token: kari, body: { text: "", media_keys: [video, bilde] } });
    expect(r.status).toBe(200);
    expect(r.json.greeting.media).toEqual([
      { key: video, type: "video", url: `/media/${video}` },
      { key: bilde, type: "image", url: `/media/${bilde}` },
    ]);
    // Eldre app uten media_keys beholder vedleggene.
    await app.call("POST", "/greetings/mine", { token: kari, body: { text: "Kjære Fredrik" } });
    expect((await app.call("GET", "/greetings/mine", { token: kari })).json.greeting.media).toHaveLength(2);
    const book = await app.call("GET", "/greetings", { token: await app.login(HOST) });
    expect(book.json.greetings[0]).toMatchObject({ guest_name: "Kari Nordmann", text: "Kjære Fredrik" });
    expect(book.json.greetings[0].media.map((m: { type: string }) => m.type)).toEqual(["video", "image"]);
    // Fjernes et vedlegg, tas filen vare på i vertens minnebok (minnearkivet).
    await app.call("POST", "/greetings/mine", { token: kari, body: { text: "Kjære Fredrik", media_keys: [bilde] } });
    expect(app.media.objects.has(video)).toBe(true);
    expect(app.media.objects.has(bilde)).toBe(true);
    // Trekkes hilsenen, beholdes også resten for minneboken.
    await app.call("DELETE", "/greetings/mine", { token: kari });
    expect(app.media.objects.has(bilde)).toBe(true);
  });
  it("avviser ugyldige vedlegg og sletter ikke andres filer", async () => {
    const kari = await app.login(KARI);
    const ola = await app.login(OLA);
    expect((await app.call("POST", "/greetings/mine", { token: kari, body: { text: "", media_keys: [] } })).status).toBe(400);
    expect((await app.call("POST", "/greetings/mine", { token: kari, body: { text: "Hei", media_keys: ["../hemmelig"] } })).status).toBe(400);
    expect((await app.call("POST", "/greetings/mine", { token: kari, body: { text: "Hei", media_keys: [`${"a".repeat(32)}.jpg`] } })).status).toBe(400);
    expect((await app.call("POST", "/greetings/mine", { token: kari, body: { text: "Hei", media_keys: "x" } })).status).toBe(400);
    const keys = [];
    for (let i = 0; i < 11; i++) keys.push((await app.call("POST", "/media", { token: kari, raw: new Uint8Array([i]), contentType: "image/png" })).json.key);
    expect((await app.call("POST", "/greetings/mine", { token: kari, body: { text: "Hei", media_keys: keys } })).status).toBe(400);
    expect((await app.call("POST", "/greetings/mine", { token: kari, body: { text: "Hei", media_keys: [keys[0], keys[0]] } })).status).toBe(400);
    // Ola legger ut et bilde i Wall. Kari legger ved samme fil og trekker hilsenen: bildet i Wall blir.
    const olas = (await app.call("POST", "/media", { token: ola, raw: new Uint8Array([9]), contentType: "image/jpeg" })).json.key;
    await app.call("POST", "/posts", { token: ola, body: { text: "Fra Ola", media_key: olas } });
    await app.call("POST", "/greetings/mine", { token: kari, body: { text: "Hei", media_keys: [olas] } });
    await app.call("DELETE", "/greetings/mine", { token: kari });
    expect(app.media.objects.has(olas)).toBe(true);
  });
  it("en gjest kan trekke hilsenen sin", async () => {
    const kari = await app.login(KARI);
    await app.call("POST", "/greetings/mine", { token: kari, body: { text: "Fra Kari" } });
    await app.call("DELETE", "/greetings/mine", { token: kari });
    expect((await app.call("GET", "/greetings", { token: await app.login(HOST) })).json.greetings).toHaveLength(0);
  });
});

describe("låtforslag", () => {
  it("søker i Spotify", async () => {
    const kari = await app.login(KARI);
    const r = await app.call("GET", "/spotify/search?q=rick", { token: kari });
    expect(r.json.tracks[0]).toMatchObject({ spotify_id: TRACK_ID, title: "Never Gonna Give You Up", artist: "Rick Astley", image_url: "https://i.scdn.co/mid" });
  });

  it("forslag går til verten og godkjennes inn i en liste", async () => {
    const kari = await app.login(KARI);
    const host = await app.login(HOST);
    const s = await app.call("POST", "/songs", { token: kari, body: { spotify_id: TRACK_ID } });
    expect(s.status).toBe(200);
    expect(s.json.song.status).toBe("pending");

    // Ola ser ikke forslaget før det er godkjent, verten gjør det.
    const ola = await app.login(OLA);
    expect((await app.call("GET", "/songs", { token: ola })).json.lists.early).toHaveLength(0);
    const hostView = await app.call("GET", "/songs", { token: host });
    expect(hostView.json.pending).toHaveLength(1);

    expect((await app.call("POST", `/songs/${s.json.song.id}/decision`, { token: kari, body: { list: "early" } })).status).toBe(403);
    expect((await app.call("POST", `/songs/${s.json.song.id}/decision`, { token: host, body: { list: "album" } })).status).toBe(400);
    await app.call("POST", `/songs/${s.json.song.id}/decision`, { token: host, body: { list: "early" } });

    const lists = (await app.call("GET", "/songs", { token: ola })).json.lists;
    expect(lists.early.map((x: any) => x.title)).toEqual(["Never Gonna Give You Up"]);
    expect((await app.call("GET", "/songs", { token: host })).json.pending).toHaveLength(0);
  });

  it("samme låt kan ikke foreslås to ganger, og ugyldig ID avvises", async () => {
    const kari = await app.login(KARI);
    const ola = await app.login(OLA);
    await app.call("POST", "/songs", { token: kari, body: { spotify_id: TRACK_ID } });
    expect((await app.call("POST", "/songs", { token: ola, body: { spotify_id: TRACK_ID } })).status).toBe(409);
    expect((await app.call("POST", "/songs", { token: ola, body: { spotify_id: "album:123" } })).status).toBe(400);
  });
});

describe("Spotify-spillelister", () => {
  const calls: { method: string; url: string; body: any }[] = [];
  beforeEach(() => {
    calls.length = 0;
    vi.stubGlobal(
      "fetch",
      vi.fn(async (url: string, init?: RequestInit) => {
        const method = init?.method ?? "GET";
        const body = typeof init?.body === "string" && init.body.startsWith("{") ? JSON.parse(init.body) : init?.body;
        calls.push({ method, url, body });
        if (url.startsWith("https://accounts.spotify.com/api/token")) {
          return Response.json({ access_token: "user-token", refresh_token: "refresh", expires_in: 3600 });
        }
        if (url.endsWith("/v1/me")) return Response.json({ id: "fred", display_name: "Fred" });
        if (url.includes("/v1/tracks/")) return Response.json(spotifyTrack(url.split("/v1/tracks/")[1].split("?")[0]));
        if (url.includes("/items")) return Response.json({ snapshot_id: "s" });
        if (url.includes("/v1/playlists/")) return Response.json({ name: "Fred50", public: true, collaborative: false, owner: { id: "fred" } });
        throw new Error(`Uventet fetch ${url}`);
      }),
    );
  });

  async function connect(host: string) {
    const c = await app.call("POST", "/spotify/connect", { token: host });
    expect(c.status).toBe(200);
    const auth = new URL(c.json.url);
    expect(auth.searchParams.get("scope")).toContain("playlist-modify-public");
    expect(auth.searchParams.get("redirect_uri")).toBe("https://api.test/spotify/callback");
    const state = auth.searchParams.get("state")!;
    const res = await app.call("GET", `/spotify/callback?code=abc&state=${state}`);
    expect(res.status).toBe(200);
    return state;
  }

  it("bare verten kan koble til og synke, og refresh token gis aldri ut", async () => {
    const kari = await app.login(KARI);
    expect((await app.call("POST", "/spotify/connect", { token: kari })).status).toBe(403);
    expect((await app.call("POST", "/spotify/sync", { token: kari })).status).toBe(403);
    expect((await app.call("GET", "/spotify/status", { token: kari })).status).toBe(403);
    // Callback uten gyldig state (f.eks. en gjest som prøver å koble til sin egen konto) avvises.
    expect((await app.call("GET", "/spotify/callback?code=abc&state=feil")).status).toBe(400);
    expect(app.sql.prepare("SELECT COUNT(*) AS n FROM spotify_auth").get()).toMatchObject({ n: 0 });

    const host = await app.login(HOST);
    const state = await connect(host);
    expect(app.sql.prepare("SELECT spotify_user FROM spotify_auth").get()).toMatchObject({ spotify_user: "fred" });
    // Samme state kan ikke brukes to ganger.
    expect((await app.call("GET", `/spotify/callback?code=abc&state=${state}`)).status).toBe(400);
    expect(JSON.stringify((await app.call("GET", "/songs", { token: kari })).json)).not.toContain("refresh");
  });

  it("godkjent låt legges i riktig liste, flyttes og tas ut ved avvisning", async () => {
    const kari = await app.login(KARI);
    const host = await app.login(HOST);
    await connect(host);
    const s = await app.call("POST", "/songs", { token: kari, body: { spotify_id: TRACK_ID } });
    const id = s.json.song.id;
    const uri = `spotify:track:${TRACK_ID}`;

    const d = await app.call("POST", `/songs/${id}/decision`, { token: host, body: { list: "late" } });
    expect(d.json.spotify).toMatchObject({ ok: true, added: 1 });
    expect(calls.filter((c) => c.url.includes("/items"))).toEqual([
      { method: "POST", url: "https://api.spotify.com/v1/playlists/5Ejcjv1g4rhinejXI1grNs/items", body: { uris: [uri] } },
    ]);
    expect(calls.at(-1)!.url).toContain("/items");

    // Samme valg på nytt gir ikke duplikat.
    calls.length = 0;
    await app.call("POST", `/songs/${id}/decision`, { token: host, body: { list: "late" } });
    expect(calls.filter((c) => c.url.includes("/items"))).toHaveLength(0);

    // Flytt til DJ set.
    await app.call("POST", `/songs/${id}/decision`, { token: host, body: { list: "dj" } });
    expect(calls.filter((c) => c.url.includes("/items")).map((c) => [c.method, c.url.split("/playlists/")[1]])).toEqual([
      ["DELETE", "5Ejcjv1g4rhinejXI1grNs/items"],
      ["POST", "7bseuB2jDFZwudh2sJ1g0r/items"],
    ]);

    // Avvis: tas ut av listen.
    calls.length = 0;
    await app.call("POST", `/songs/${id}/decision`, { token: host, body: { list: null } });
    expect(calls.filter((c) => c.url.includes("/items"))).toEqual([
      { method: "DELETE", url: "https://api.spotify.com/v1/playlists/7bseuB2jDFZwudh2sJ1g0r/items", body: { items: [{ uri }] } },
    ]);
  });

  it("låter godkjent før tilkobling legges inn når Spotify kobles til", async () => {
    const kari = await app.login(KARI);
    const host = await app.login(HOST);
    const s = await app.call("POST", "/songs", { token: kari, body: { spotify_id: TRACK_ID } });
    const d = await app.call("POST", `/songs/${s.json.song.id}/decision`, { token: host, body: { list: "early" } });
    expect(d.status).toBe(200);
    expect(d.json.spotify).toMatchObject({ ok: false, error: "Spotify er ikke koblet til ennå" });
    expect((await app.call("GET", "/spotify/status", { token: host })).json).toMatchObject({ connected: false, waiting: 1 });

    await connect(host);
    expect(calls.some((c) => c.method === "POST" && c.url.endsWith("/playlists/6XAdE8Ar93M129mgEzJfVp/items"))).toBe(true);
    const status = (await app.call("GET", "/spotify/status", { token: host })).json;
    expect(status).toMatchObject({ connected: true, spotify_user: "fred", waiting: 0 });
    expect(status.playlists[0]).toMatchObject({ list: "early", collaborative: false, owned: true });
  });
});

describe("sletting direkte i Spotify", () => {
  const EARLY = "6XAdE8Ar93M129mgEzJfVp";
  const DJ = "7bseuB2jDFZwudh2sJ1g0r";
  const OTHER = "1301WleyT98MSxVHPZCA6M";
  // Hva som ligger i hver Spotify-liste. null = listen kan ikke leses.
  let lists: Record<string, string[] | null>;
  beforeEach(() => {
    lists = {};
    vi.stubGlobal(
      "fetch",
      vi.fn(async (url: string, init?: RequestInit) => {
        const method = init?.method ?? "GET";
        if (url.startsWith("https://accounts.spotify.com/api/token")) {
          return Response.json({ access_token: "user-token", refresh_token: "refresh", expires_in: 3600 });
        }
        if (url.endsWith("/v1/me")) return Response.json({ id: "fred" });
        if (url.includes("/v1/tracks/")) return Response.json(spotifyTrack(url.split("/v1/tracks/")[1].split("?")[0]));
        const m = url.match(/\/v1\/playlists\/(\w+)\/items/);
        if (m) {
          const id = m[1];
          const uris = (init?.body ? JSON.parse(String(init.body)) : {}) as { uris?: string[]; items?: { uri: string }[] };
          if (method === "POST") lists[id] = [...(lists[id] ?? []), ...uris.uris!.map((u) => u.split(":")[2])];
          if (method === "DELETE") lists[id] = (lists[id] ?? []).filter((t) => !uris.items!.some((i) => i.uri.endsWith(t)));
          if (method === "GET") {
            if (lists[id] === null) return new Response("nope", { status: 500 });
            return Response.json({ items: (lists[id] ?? []).map((t) => ({ item: { id: t } })), next: null });
          }
          return Response.json({ snapshot_id: "s" });
        }
        throw new Error(`Uventet fetch ${method} ${url}`);
      }),
    );
  });

  async function setup() {
    const kari = await app.login(KARI);
    const host = await app.login(HOST);
    const c = await app.call("POST", "/spotify/connect", { token: host });
    const state = new URL(c.json.url).searchParams.get("state");
    await app.call("GET", `/spotify/callback?code=abc&state=${state}`);
    const ids: number[] = [];
    for (const t of [TRACK_ID, OTHER]) {
      const s = await app.call("POST", "/songs", { token: kari, body: { spotify_id: t } });
      await app.call("POST", `/songs/${s.json.song.id}/decision`, { token: host, body: { list: "early" } });
      ids.push(s.json.song.id);
    }
    expect(lists[EARLY]).toEqual([TRACK_ID, OTHER]);
    return { kari, host, ids };
  }

  it("en låt slettet i Spotify forsvinner fra listen i appen", async () => {
    const { kari } = await setup();
    lists[EARLY] = [OTHER];
    resetReconcileThrottle();
    const songs = (await app.call("GET", "/songs", { token: kari })).json;
    expect(songs.lists.early.map((s: any) => s.spotify_id)).toEqual([OTHER]);
    expect(app.sql.prepare("SELECT status, playlist_synced FROM songs WHERE spotify_id = ?").get(TRACK_ID)).toMatchObject({ status: "removed", playlist_synced: null });
    // Låten legges ikke inn igjen, og kan ikke foreslås på nytt.
    expect(lists[EARLY]).toEqual([OTHER]);
    expect((await app.call("POST", "/songs", { token: kari, body: { spotify_id: TRACK_ID } })).status).toBe(409);
  });

  it("en låt flyttet til en annen Fred50-liste i Spotify flyttes også i appen", async () => {
    const { kari } = await setup();
    lists[EARLY] = [OTHER];
    lists[DJ] = [TRACK_ID];
    resetReconcileThrottle();
    const songs = (await app.call("GET", "/songs", { token: kari })).json;
    expect(songs.lists.dj.map((s: any) => s.spotify_id)).toEqual([TRACK_ID]);
    expect(songs.lists.early.map((s: any) => s.spotify_id)).toEqual([OTHER]);
    expect(lists[DJ]).toEqual([TRACK_ID]);
  });

  it("sletter ingenting når en liste ikke kan leses", async () => {
    const { kari, host } = await setup();
    lists[EARLY] = [];
    lists[DJ] = null;
    resetReconcileThrottle();
    const songs = (await app.call("GET", "/songs", { token: kari })).json;
    expect(songs.lists.early).toHaveLength(2);
    const sync = (await app.call("POST", "/spotify/sync", { token: host })).json;
    expect(sync.fromSpotify).toMatchObject({ ok: false, removed: 0 });
  });

  it("verten kan hente endringene med en gang via /spotify/sync", async () => {
    const { host } = await setup();
    lists[EARLY] = [];
    const sync = (await app.call("POST", "/spotify/sync", { token: host })).json;
    expect(sync.fromSpotify).toMatchObject({ ok: true, removed: 2 });
    expect(sync).toMatchObject({ ok: true, added: 0 });
  });
});

describe("wall og minner", () => {
  it("poster bilde på wallen og liker det", async () => {
    const kari = await app.login(KARI);
    const up = await app.call("POST", "/media", { token: kari, raw: new Uint8Array([1, 2, 3]), contentType: "image/jpeg" });
    expect(up.json.kind).toBe("image");
    const p = await app.call("POST", "/posts", { token: kari, body: { media_key: up.json.key } });
    expect(p.json.post.media_type).toBe("image");
    const ola = await app.login(OLA);
    const like = await app.call("POST", `/posts/${p.json.post.id}/like`, { token: ola });
    expect(like.json).toEqual({ liked: true, likes: 1 });
    const posts = (await app.call("GET", "/posts", { token: ola })).json.posts;
    expect(posts[0]).toMatchObject({ author: "Kari Nordmann", likes: 1, liked: true, media_url: `/media/${up.json.key}` });
  });

  it("gjester kommenterer hverandres innlegg", async () => {
    const kari = await app.login(KARI);
    const ola = await app.login(OLA);
    const host = await app.login(HOST);
    const p = (await app.call("POST", "/posts", { token: kari, body: { text: "Gleder meg!" } })).json.post;
    expect(p.comments).toEqual([]);
    expect((await app.call("POST", `/posts/${p.id}/comments`, { token: ola, body: { text: "  " } })).status).toBe(400);
    expect((await app.call("POST", "/posts/999/comments", { token: ola, body: { text: "Hei" } })).status).toBe(404);
    const c = await app.call("POST", `/posts/${p.id}/comments`, { token: ola, body: { text: "Samme her!" } });
    expect(c.json.comment).toMatchObject({ text: "Samme her!", author: "Ola Hansen", mine: true, can_delete: true });
    await app.call("POST", `/posts/${p.id}/comments`, { token: kari, body: { text: "Ses!" } });

    const asKari = (await app.call("GET", "/posts", { token: kari })).json.posts[0];
    expect(asKari.comments.map((x: { text: string }) => x.text)).toEqual(["Samme her!", "Ses!"]);
    expect(asKari.comments[0]).toMatchObject({ mine: false, can_delete: false });
    const asHost = (await app.call("GET", "/posts", { token: host })).json.posts[0];
    expect(asHost.comments[0]).toMatchObject({ mine: false, can_delete: true });

    // Gjester sletter bare sine egne, verten alle.
    const olaId = c.json.comment.id;
    expect((await app.call("DELETE", `/comments/${olaId}`, { token: kari })).status).toBe(403);
    expect((await app.call("DELETE", `/comments/${olaId}`, { token: ola })).status).toBe(200);
    const kariId = asKari.comments[1].id;
    expect((await app.call("DELETE", `/comments/${kariId}`, { token: host })).status).toBe(200);
    expect((await app.call("GET", "/posts", { token: kari })).json.posts[0].comments).toEqual([]);
  });

  it("kommentarene forsvinner når innlegget slettes", async () => {
    const kari = await app.login(KARI);
    const ola = await app.login(OLA);
    const p = (await app.call("POST", "/posts", { token: kari, body: { text: "Hei" } })).json.post;
    await app.call("POST", `/posts/${p.id}/comments`, { token: ola, body: { text: "Hei selv" } });
    expect((await app.call("DELETE", `/posts/${p.id}`, { token: kari })).status).toBe(200);
    expect(app.sql.prepare("SELECT COUNT(*) AS n FROM post_comments").get()).toEqual({ n: 0 });
  });

  it("eieren av innlegget får push om nye kommentarer, men ikke om sine egne", async () => {
    const { generateKeyPairSync } = await import("node:crypto");
    const pem = generateKeyPairSync("ec", { namedCurve: "P-256" }).privateKey.export({ type: "pkcs8", format: "pem" }).toString();
    app = createApp({ APNS_KEY: pem, APNS_KEY_ID: "K", APNS_TEAM_ID: "T", APNS_TOPIC: "no.test" });
    seedGuests(app);
    const sent: { url: string; body: string }[] = [];
    vi.stubGlobal("fetch", vi.fn(async (url: string, init: RequestInit) => (sent.push({ url, body: String(init.body) }), new Response(""))));
    const kari = await app.login(KARI);
    const ola = await app.login(OLA);
    await app.call("POST", "/devices", { token: kari, body: { token: "cd".repeat(32), environment: "production" } });
    const p = (await app.call("POST", "/posts", { token: kari, body: { text: "Hei" } })).json.post;
    await app.call("POST", `/posts/${p.id}/comments`, { token: kari, body: { text: "Egen kommentar" } });
    expect(sent).toHaveLength(0);
    await app.call("POST", `/posts/${p.id}/comments`, { token: ola, body: { text: "Fin post!" } });
    expect(sent).toHaveLength(1);
    expect(JSON.parse(sent[0].body)).toMatchObject({ aps: { alert: { title: "Ola kommenterte innlegget ditt", body: "Fin post!" } }, tab: "wall", post_id: p.id });
  });

  it("video godtas, andre filtyper ikke", async () => {
    const kari = await app.login(KARI);
    expect((await app.call("POST", "/media", { token: kari, raw: new Uint8Array([1]), contentType: "video/quicktime" })).json.kind).toBe("video");
    expect((await app.call("POST", "/media", { token: kari, raw: new Uint8Array([1]), contentType: "application/pdf" })).status).toBe(415);
  });

  it("minne med år gjesten velger", async () => {
    const kari = await app.login(KARI);
    expect((await app.call("POST", "/memories", { token: kari, body: { year: 1960, text: "x" } })).status).toBe(400);
    const m = await app.call("POST", "/memories", { token: kari, body: { year: 1994, text: "Russetiden" } });
    expect(m.json.memory).toMatchObject({ year: 1994, text: "Russetiden", author: "Kari Nordmann" });
    const ola = await app.login(OLA);
    expect((await app.call("DELETE", `/memories/${m.json.memory.id}`, { token: ola })).status).toBe(403);
  });

  it("lagrer minner uten årstall og legger dem sist", async () => {
    const kari = await app.login(KARI);
    const u = await app.call("POST", "/memories", { token: kari, body: { year: null, text: "Husker ikke året" } });
    expect(u.status).toBe(200);
    expect(u.json.memory).toMatchObject({ year: null, text: "Husker ikke året" });
    const v = await app.call("POST", "/memories", { token: kari, body: { text: "Uten år-felt" } });
    expect(v.json.memory.year).toBeNull();
    await app.call("POST", "/memories", { token: kari, body: { year: 2001, text: "Med år" } });
    const list = (await app.call("GET", "/memories", { token: kari })).json.memories as { year: number | null }[];
    const firstNull = list.findIndex((m) => m.year === null);
    expect(firstNull).toBeGreaterThan(-1);
    expect(list.slice(firstNull).every((m) => m.year === null)).toBe(true);
  });
});

describe("verten", () => {
  it("lager gjester med egen kode og sender beskjed", async () => {
    const host = await app.login(HOST);
    const g = await app.call("POST", "/guests", { token: host, body: { name: "Veronica", plus_one: false } });
    expect(g.json.guest.code).toMatch(/^\d{4}$/);
    expect((await app.call("POST", "/login", { body: { code: g.json.guest.code } })).json.guest.name).toBe("Veronica");
    const kari = await app.login(KARI);
    expect((await app.call("POST", "/guests", { token: kari, body: { name: "X" } })).status).toBe(403);
    await app.call("POST", "/broadcasts", { token: host, body: { body: "Husk å ta med godt humør!" } });
    expect((await app.call("GET", "/broadcasts", { token: kari })).json.broadcasts[0].body).toBe("Husk å ta med godt humør!");
  });
});

describe("endre navn på gjest", () => {
  it("verten kan rette navnet, og gjesten logger inn med samme kode som før", async () => {
    const host = await app.login(HOST);
    const guests = (await app.call("GET", "/guests", { token: host })).json.guests as { id: number; name: string; code: string }[];
    const kari = guests.find((g) => g.name === "Kari Nordmann")!;

    const saved = await app.call("POST", `/guests/${kari.id}/name`, { token: host, body: { name: "  Kari Nordmann Berg  " } });
    expect(saved.status).toBe(200);
    expect(saved.json.guest).toMatchObject({ name: "Kari Nordmann Berg", code: kari.code });

    const token = await app.login(KARI);
    expect((await app.call("GET", "/me", { token })).json.guest.name).toBe("Kari Nordmann Berg");
    const list = (await app.call("GET", "/guestlist", { token })).json.guests.map((g: { name: string }) => g.name);
    expect(list).toContain("Kari Nordmann Berg");
    expect(list).not.toContain("Kari Nordmann");
  });

  it("bare verten kan endre navn, og navnet kan ikke være tomt eller for langt", async () => {
    const host = await app.login(HOST);
    const kari = await app.login(KARI);
    expect((await app.call("POST", "/guests/1/name", { token: kari, body: { name: "Hacker" } })).status).toBe(403);
    expect((await app.call("POST", "/guests/1/name", { body: { name: "Hacker" } })).status).toBe(401);
    expect((await app.call("POST", "/guests/1/name", { token: host, body: { name: "   " } })).status).toBe(400);
    expect((await app.call("POST", "/guests/1/name", { token: host, body: { name: "x".repeat(81) } })).status).toBe(400);
    expect((await app.call("POST", "/guests/9999/name", { token: host, body: { name: "Hei" } })).status).toBe(404);
  });
});

describe("gjestelisten", () => {
  it("alle gjester ser listen med vertens beskrivelser, uten koder og uten de som har meldt seg av", async () => {
    const host = await app.login(HOST);
    const kari = await app.login(KARI);
    const ola = await app.login(OLA);
    const guests = (await app.call("GET", "/guests", { token: host })).json.guests as { id: number; name: string }[];
    const kariId = guests.find((g) => g.name === "Kari Nordmann")!.id;

    const saved = await app.call("POST", `/guests/${kariId}/bio`, { token: host, body: { bio: "  Kari og Fredrik gikk i klasse sammen. Hun lager verdens beste kake.  " } });
    expect(saved.status).toBe(200);
    expect(saved.json.guest.bio).toBe("Kari og Fredrik gikk i klasse sammen. Hun lager verdens beste kake.");

    await app.call("POST", "/rsvp", { token: ola, body: { status: "declined", message: "Beklager!" } });

    const list = await app.call("GET", "/guestlist", { token: kari });
    expect(list.status).toBe(200);
    const names = list.json.guests.map((g: { name: string }) => g.name);
    expect(names).toContain("Kari Nordmann");
    expect(names).not.toContain("Ola Hansen");
    expect(list.json.guests[0].is_host).toBe(true);
    const k = list.json.guests.find((g: { name: string }) => g.name === "Kari Nordmann");
    expect(k).toMatchObject({ bio: "Kari og Fredrik gikk i klasse sammen. Hun lager verdens beste kake.", plus_one: true });
    expect(list.json.guests.every((g: Record<string, unknown>) => !("code" in g))).toBe(true);
  });

  it("bare verten kan skrive beskrivelser, og de har en maksgrense", async () => {
    const host = await app.login(HOST);
    const kari = await app.login(KARI);
    expect((await app.call("GET", "/guestlist")).status).toBe(401);
    expect((await app.call("POST", "/guests/1/bio", { token: kari, body: { bio: "Hei" } })).status).toBe(403);
    expect((await app.call("POST", "/guests/1/bio", { token: host, body: { bio: "x".repeat(501) } })).status).toBe(400);
    expect((await app.call("POST", "/guests/9999/bio", { token: host, body: { bio: "Hei" } })).status).toBe(404);
    // Tom tekst fjerner beskrivelsen.
    const cleared = await app.call("POST", "/guests/1/bio", { token: host, body: { bio: "" } });
    expect(cleared.json.guest.bio).toBe("");
  });
});

describe("profilbilde", () => {
  const upload = (token: string, contentType = "image/jpeg") =>
    app.call("POST", "/media", { token, raw: new Uint8Array([1, 2, 3]), contentType });

  it("gjesten setter sitt eget profilbilde, og det vises i gjestelisten, Wall og Minner", async () => {
    const kari = await app.login(KARI);
    const ola = await app.login(OLA);
    const up = await upload(kari);
    const r = await app.call("POST", "/me/photo", { token: kari, body: { media_key: up.json.key } });
    expect(r.status).toBe(200);
    expect(r.json.guest.photo_url).toBe(`/media/${up.json.key}`);
    expect((await app.call("GET", "/me", { token: kari })).json.guest.photo_url).toBe(`/media/${up.json.key}`);

    const list = await app.call("GET", "/guestlist", { token: ola });
    const k = list.json.guests.find((g: { name: string }) => g.name === "Kari Nordmann");
    const o = list.json.guests.find((g: { name: string }) => g.name === "Ola Hansen");
    expect(k.photo_url).toBe(`/media/${up.json.key}`);
    expect(o.photo_url).toBeNull();

    const p = await app.call("POST", "/posts", { token: kari, body: { text: "Hei" } });
    expect(p.json.post.author_photo_url).toBe(`/media/${up.json.key}`);
    await app.call("POST", `/posts/${p.json.post.id}/comments`, { token: kari, body: { text: "Meg igjen" } });
    const posts = (await app.call("GET", "/posts", { token: ola })).json.posts;
    expect(posts[0].author_photo_url).toBe(`/media/${up.json.key}`);
    expect(posts[0].comments[0].author_photo_url).toBe(`/media/${up.json.key}`);

    await app.call("POST", "/memories", { token: kari, body: { text: "Russetiden", year: 1995 } });
    const mem = (await app.call("GET", "/memories", { token: ola })).json.memories;
    expect(mem[0].author_photo_url).toBe(`/media/${up.json.key}`);
  });

  it("nytt bilde erstatter det gamle, og det gamle tas vare på i minnearkivet", async () => {
    const kari = await app.login(KARI);
    const first = await upload(kari);
    await app.call("POST", "/me/photo", { token: kari, body: { media_key: first.json.key } });
    const second = await upload(kari);
    const r = await app.call("POST", "/me/photo", { token: kari, body: { media_key: second.json.key } });
    expect(r.json.guest.photo_url).toBe(`/media/${second.json.key}`);
    expect(app.media.objects.has(first.json.key)).toBe(true);
    expect(app.media.objects.has(second.json.key)).toBe(true);

    const del = await app.call("DELETE", "/me/photo", { token: kari });
    expect(del.json.guest.photo_url).toBeNull();
    expect(app.media.objects.has(second.json.key)).toBe(true);
  });

  it("avviser video, ukjente filer, filer som er i bruk og manglende innlogging", async () => {
    const kari = await app.login(KARI);
    const ola = await app.login(OLA);
    const video = await upload(kari, "video/mp4");
    expect((await app.call("POST", "/me/photo", { token: kari, body: { media_key: video.json.key } })).status).toBe(400);
    expect((await app.call("POST", "/me/photo", { token: kari, body: { media_key: "0".repeat(32) + ".jpg" } })).status).toBe(400);
    expect((await app.call("POST", "/me/photo", { token: kari, body: {} })).status).toBe(400);
    expect((await app.call("POST", "/me/photo", { body: { media_key: video.json.key } })).status).toBe(401);

    // Et bilde fra et innlegg, eller en annens profilbilde, kan ikke brukes (det ville blitt slettet sammen med dem).
    const img = await upload(kari);
    await app.call("POST", "/posts", { token: kari, body: { media_key: img.json.key } });
    expect((await app.call("POST", "/me/photo", { token: kari, body: { media_key: img.json.key } })).status).toBe(400);
    const mine = await upload(kari);
    await app.call("POST", "/me/photo", { token: kari, body: { media_key: mine.json.key } });
    expect((await app.call("POST", "/me/photo", { token: ola, body: { media_key: mine.json.key } })).status).toBe(400);
  });

  it("verten kan sette og fjerne profilbildet for en gjest", async () => {
    const host = await app.login(HOST);
    const kari = await app.login(KARI);
    const karisId = (await app.call("GET", "/me", { token: kari })).json.guest.id;
    const first = await upload(host);
    const r = await app.call("POST", `/guests/${karisId}/photo`, { token: host, body: { media_key: first.json.key } });
    expect(r.status).toBe(200);
    expect(r.json.guest.photo_url).toBe(`/media/${first.json.key}`);
    expect((await app.call("GET", "/me", { token: kari })).json.guest.photo_url).toBe(`/media/${first.json.key}`);

    // Nytt bilde fra verten erstatter det gamle, som tas vare på i minnearkivet.
    const second = await upload(host);
    await app.call("POST", `/guests/${karisId}/photo`, { token: host, body: { media_key: second.json.key } });
    expect(app.media.objects.has(first.json.key)).toBe(true);

    const del = await app.call("DELETE", `/guests/${karisId}/photo`, { token: host });
    expect(del.json.guest.photo_url).toBeNull();
    expect(app.media.objects.has(second.json.key)).toBe(true);
  });

  it("bare verten kan sette andres profilbilde", async () => {
    const host = await app.login(HOST);
    const kari = await app.login(KARI);
    const ola = await app.login(OLA);
    const olasId = (await app.call("GET", "/me", { token: ola })).json.guest.id;
    const img = await upload(kari);
    expect((await app.call("POST", `/guests/${olasId}/photo`, { token: kari, body: { media_key: img.json.key } })).status).toBe(403);
    expect((await app.call("DELETE", `/guests/${olasId}/photo`, { token: kari })).status).toBe(403);
    expect((await app.call("POST", `/guests/${olasId}/photo`, { body: { media_key: img.json.key } })).status).toBe(401);
    const hostImg = await upload(host);
    expect((await app.call("POST", "/guests/9999/photo", { token: host, body: { media_key: hostImg.json.key } })).status).toBe(404);
    const video = await upload(host, "video/mp4");
    expect((await app.call("POST", `/guests/${olasId}/photo`, { token: host, body: { media_key: video.json.key } })).status).toBe(400);
  });
});

describe("golf-repair (hemmelig)", () => {
  const ids = (app: TestApp) => {
    const r = app.sql.prepare("SELECT id, code FROM guests").all() as { id: number; code: string }[];
    return Object.fromEntries(r.map((x) => [x.code, x.id]));
  };
  /** Lager n ekstra gjester og gir id-ene deres. */
  const extraGuests = (n: number) =>
    Array.from({ length: n }, (_, i) => {
      const code = String(7000 + i);
      app.sql.exec(`INSERT INTO guests (code, name, created_at) VALUES ('${code}', 'Gjest ${i}', 'x')`);
      return { code, id: ids(app)[code] };
    });

  it("er usynlig for gjester som ikke er invitert, og før verten sender", async () => {
    const host = await app.login(HOST);
    const kari = await app.login(KARI);
    const ola = await app.login(OLA);
    expect((await app.call("GET", "/golf", { token: kari })).status).toBe(404);
    expect((await app.call("GET", "/golf/admin", { token: kari })).status).toBe(403);
    await app.call("POST", "/golf/admin/invitees", { token: host, body: { guest_ids: [ids(app)[OLA]] } });
    // Valgt, men ikke sendt: Ola ser fortsatt ingenting.
    const before = await app.call("GET", "/golf", { token: ola });
    expect(before.status).toBe(404);
    expect(before.json.error).toBe("Fant ikke siden");
    expect((await app.call("POST", "/golf/respond", { token: ola, body: { answer: "accept", binding_confirmed: true } })).status).toBe(404);
    const sent = await app.call("POST", "/golf/admin/send", { token: host });
    expect(sent.json.sent).toBe(1);
    const inv = await app.call("GET", "/golf", { token: ola });
    expect(inv.json.golf).toMatchObject({ status: "invited", meet_text: "Oppmøte kl. 11:30 i Marstranderveien 18. Hjemme igjen ca. kl. 19.", seats: 16 });
    expect(inv.json.golf.players).toBeUndefined();
    // Det de betaler selv står i invitasjonen, før de sier bindende ja.
    expect(inv.json.golf.cost_text).toBe("Greenfee og drikke på bussen betaler du selv.");
    expect((await app.call("GET", "/golf", { token: kari })).status).toBe(404);
  });

  it("ja er bindende, krever bekreftelse, og gir Golf-fanen med hvem som er med", async () => {
    const host = await app.login(HOST);
    const ola = await app.login(OLA);
    await app.call("POST", "/golf/admin/invitees", { token: host, body: { guest_ids: [ids(app)[OLA]] } });
    await app.call("POST", "/golf/admin/send", { token: host });
    expect((await app.call("POST", "/golf/respond", { token: ola, body: { answer: "accept" } })).status).toBe(400);
    const yes = await app.call("POST", "/golf/respond", { token: ola, body: { answer: "accept", binding_confirmed: true } });
    expect(yes.json.golf).toMatchObject({ status: "accepted", seats_taken: 1 });
    expect(yes.json.golf.players.map((p: { name: string }) => p.name)).toEqual(["Ola Hansen"]);
    expect(yes.json.golf.course).toBeUndefined();
    expect((await app.call("POST", "/golf/respond", { token: ola, body: { answer: "decline" } })).status).toBe(409);
    // Buss og program vises når verten slår det på. Banen avsløres for seg, på bussen.
    await app.call("POST", "/golf/admin/info", { token: host, body: { course: "Hemmelig bane", bus_text: "Buss kl. 12", reveal_details: true } });
    const shown = (await app.call("GET", "/golf", { token: ola })).json.golf;
    expect(shown.bus_text).toBe("Buss kl. 12");
    expect(shown.course).toBeUndefined();
    // Verten kan melde ham av.
    await app.call("DELETE", `/golf/admin/invitees/${ids(app)[OLA]}`, { token: host });
    expect((await app.call("GET", "/golf", { token: ola })).status).toBe(404);
  });

  it("pasientjournalen: verten skriver, bare de som har sagt ja ser den", async () => {
    const host = await app.login(HOST);
    const ola = await app.login(OLA);
    const kari = await app.login(KARI);
    const olaId = ids(app)[OLA];
    // Ikke valgt ennå: ingen journal.
    expect((await app.call("POST", `/golf/admin/journal/${olaId}`, { token: host, body: { diagnosis: "x" } })).status).toBe(404);
    await app.call("POST", "/golf/admin/invitees", { token: host, body: { guest_ids: [olaId, ids(app)[KARI]] } });
    expect((await app.call("POST", `/golf/admin/journal/${olaId}`, { token: kari, body: { diagnosis: "x" } })).status).toBe(403);
    const saved = await app.call("POST", `/golf/admin/journal/${olaId}`, {
      token: host,
      body: { diagnosis: "Kronisk slice", prognosis: "Dårlig", treatment: "" },
    });
    expect(saved.json.invites.find((i: { guest_id: number }) => i.guest_id === olaId).journal).toEqual({
      diagnosis: "Kronisk slice",
      prognosis: "Dårlig",
      treatment: "",
    });
    expect((await app.call("POST", `/golf/admin/journal/${olaId}`, { token: host, body: { diagnosis: "x".repeat(301) } })).status).toBe(400);
    await app.call("POST", "/golf/admin/send", { token: host });
    // Invitert, men ikke svart: ser ikke journaler.
    expect((await app.call("GET", "/golf", { token: ola })).json.golf.players).toBeUndefined();
    const yes = await app.call("POST", "/golf/respond", { token: ola, body: { answer: "accept", binding_confirmed: true } });
    expect(yes.json.golf.players[0].journal).toMatchObject({ diagnosis: "Kronisk slice", prognosis: "Dårlig" });
    // Kari har ikke svart: ingen tilgang.
    expect((await app.call("GET", "/golf", { token: kari })).json.golf.players).toBeUndefined();
    await app.call("POST", "/golf/respond", { token: kari, body: { answer: "accept", binding_confirmed: true } });
    const both = (await app.call("GET", "/golf", { token: kari })).json.golf.players;
    const byName = Object.fromEntries(both.map((p: { name: string; journal: unknown }) => [p.name, p.journal]));
    expect(byName["Ola Hansen"]).not.toBeNull();
    expect(byName["Kari Nordmann"]).toBeNull();
    // Journalen blir stående om verten fjerner og velger gjesten på nytt.
    await app.call("DELETE", `/golf/admin/invitees/${olaId}`, { token: host });
    const again = await app.call("POST", "/golf/admin/invitees", { token: host, body: { guest_ids: [olaId] } });
    expect(again.json.invites.find((i: { guest_id: number }) => i.guest_id === olaId).journal.diagnosis).toBe("Kronisk slice");
  });

  it("nei skjuler alt, og verten kan invitere en ny", async () => {
    const host = await app.login(HOST);
    const ola = await app.login(OLA);
    await app.call("POST", "/golf/admin/invitees", { token: host, body: { guest_ids: [ids(app)[OLA]] } });
    await app.call("POST", "/golf/admin/send", { token: host });
    expect((await app.call("POST", "/golf/respond", { token: ola, body: { answer: "decline" } })).json.golf).toBeNull();
    expect((await app.call("GET", "/golf", { token: ola })).status).toBe(404);
    await app.call("POST", "/golf/admin/invitees", { token: host, body: { guest_ids: [ids(app)[KARI]] } });
    const admin = await app.call("POST", "/golf/admin/send", { token: host });
    expect(admin.json.sent).toBe(1);
    expect(admin.json.counts).toEqual({ selected: 0, invited: 1, accepted: 0, declined: 1 });
  });

  it("verten kan invitere 21, og alle kan si ja", async () => {
    const host = await app.login(HOST);
    const extra = extraGuests(21);
    expect((await app.call("POST", "/golf/admin/invitees", { token: host, body: { guest_ids: [ids(app)[HOST]] } })).status).toBe(400);
    await app.call("POST", "/golf/admin/invitees", { token: host, body: { guest_ids: extra.map((g) => g.id) } });
    expect((await app.call("POST", "/golf/admin/send", { token: host })).json.sent).toBe(21);
    for (const g of extra) {
      const t = await app.login(g.code);
      // Appen gråer ut «Jeg er med!» når seats_taken >= seats, så seats må følge antall inviterte.
      const before = (await app.call("GET", "/golf", { token: t })).json.golf;
      expect(before.seats_taken).toBeLessThan(before.seats);
      expect((await app.call("POST", "/golf/respond", { token: t, body: { answer: "accept", binding_confirmed: true } })).status).toBe(200);
    }
    const admin = (await app.call("GET", "/golf/admin", { token: host })).json;
    expect(admin.counts).toMatchObject({ accepted: 21, invited: 0 });
    expect(admin.seats).toBe(21);
  });

  describe("legevakten søndag morgen", () => {
    const openNow = () => app.sql.exec("UPDATE golf_legevakt SET opens_at = '2020-01-01T00:00:00Z'");
    /** Ola og Kari har sagt ja. */
    async function team() {
      const host = await app.login(HOST);
      const ola = await app.login(OLA);
      const kari = await app.login(KARI);
      await app.call("POST", "/golf/admin/invitees", { token: host, body: { guest_ids: [ids(app)[OLA], ids(app)[KARI]] } });
      await app.call("POST", "/golf/admin/send", { token: host });
      for (const t of [ola, kari]) await app.call("POST", "/golf/respond", { token: t, body: { answer: "accept", binding_confirmed: true } });
      return { host, ola, kari };
    }

    it("åpner 25. april 2027 kl. 09:00 norsk tid", () => {
      const r = app.sql.prepare("SELECT opens_at FROM golf_legevakt").get() as { opens_at: string };
      expect(new Date(r.opens_at).toLocaleString("nb-NO", { timeZone: "Europe/Oslo" })).toBe("25.4.2027, 09:00:00");
    });

    it("er skjult for laget til den åpner, men verten ser den og kan teste", async () => {
      const { host, ola } = await team();
      const g = (await app.call("GET", "/golf", { token: ola })).json.golf;
      expect(g.legevakt).toBeNull();
      expect((await app.call("POST", "/golf/legevakt", { token: ola, body: { score: 3 } })).status).toBe(409);
      // Verten kan melde dagsformen og se listen før søndagen.
      const h = await app.call("POST", "/golf/legevakt", { token: host, body: { score: 2 } });
      expect(h.json.legevakt).toMatchObject({ open: false, my_score: 2 });
      const admin = (await app.call("GET", "/golf/admin", { token: host })).json.legevakt;
      expect(admin).toMatchObject({ open: false, notified_at: null, opens_at: "2027-04-25T07:00:00Z" });
      // Verten først (meldt 2), så laget som ikke har meldt ennå.
      expect(admin.patients.map((p: { id: number; score: number | null }) => [p.id, p.score])).toEqual([
        [ids(app)[HOST], 2],
        [ids(app)[KARI], null],
        [ids(app)[OLA], null],
      ]);
    });

    it("bare de som har sagt ja kan melde seg, og de dårligste står øverst", async () => {
      const { ola, kari } = await team();
      openNow();
      app.sql.exec(`INSERT INTO guests (code, name, created_at) VALUES ('9999', 'Utenfor', 'x')`);
      const outsider = await app.login("9999");
      expect((await app.call("POST", "/golf/legevakt", { token: outsider, body: { score: 1 } })).status).toBe(404);
      expect((await app.call("POST", "/golf/legevakt", { token: ola, body: { score: 0 } })).status).toBe(400);
      expect((await app.call("POST", "/golf/legevakt", { token: ola, body: { score: 11 } })).status).toBe(400);
      expect((await app.call("POST", "/golf/legevakt", { token: ola, body: { score: 2.5 } })).status).toBe(400);
      // Ikke meldt: nederst, uten tall.
      let l = (await app.call("POST", "/golf/legevakt", { token: ola, body: { score: 7 } })).json.legevakt;
      expect(l.patients.map((p: { name: string; score: number | null }) => [p.name, p.score])).toEqual([
        ["Ola Hansen", 7],
        ["Kari Nordmann", null],
      ]);
      l = (await app.call("POST", "/golf/legevakt", { token: kari, body: { score: 2 } })).json.legevakt;
      expect(l.my_score).toBe(2);
      expect(l.patients.map((p: { name: string }) => p.name)).toEqual(["Kari Nordmann", "Ola Hansen"]);
      // Ola blir dårligere utover morgenen.
      await app.call("POST", "/golf/legevakt", { token: ola, body: { score: 1 } });
      const g = (await app.call("GET", "/golf", { token: kari })).json.golf;
      expect(g.legevakt.open).toBe(true);
      expect(g.legevakt.patients.map((p: { name: string }) => p.name)).toEqual(["Ola Hansen", "Kari Nordmann"]);
    });

    it("varselet går én gang, bare til laget og verten, og ikke før tiden", async () => {
      const { generateKeyPairSync } = await import("node:crypto");
      const pem = generateKeyPairSync("ec", { namedCurve: "P-256" }).privateKey.export({ type: "pkcs8", format: "pem" }).toString();
      app = createApp({ APNS_KEY: pem, APNS_KEY_ID: "K", APNS_TEAM_ID: "T", APNS_TOPIC: "no.test" });
      seedGuests(app);
      const { host } = await team();
      app.sql.exec(`INSERT INTO guests (code, name, created_at) VALUES ('9999', 'Utenfor', 'x')`);
      for (const [code, tok] of [[HOST, "aa"], [OLA, "bb"], [KARI, "cc"], ["9999", "dd"]]) {
        await app.call("POST", "/devices", { token: await app.login(code), body: { token: tok.repeat(32), environment: "production" } });
      }
      const sent: { url: string; body: string }[] = [];
      vi.stubGlobal("fetch", vi.fn(async (url: string, init: RequestInit) => (sent.push({ url, body: String(init.body) }), new Response(""))));
      // For tidlig: ingenting.
      expect(await openLegevakt(app.env)).toBe(0);
      expect(sent).toHaveLength(0);
      // Testvarselet går bare til verten.
      await app.call("POST", "/golf/admin/legevakt/test", { token: host });
      expect(sent.map((s) => s.url.split("/").pop())).toEqual(["aa".repeat(32)]);
      sent.length = 0;
      openNow();
      expect(await openLegevakt(app.env)).toBe(3);
      expect(sent.map((s) => s.url.split("/").pop()).sort()).toEqual(["aa".repeat(32), "bb".repeat(32), "cc".repeat(32)]);
      expect(JSON.parse(sent[0].body).aps.alert.title).toBe("Legevakten er åpen 🚑");
      sent.length = 0;
      expect(await openLegevakt(app.env)).toBe(0);
      expect(sent).toHaveLength(0);
    });
  });

  it("meld inn skade: bare laget ser bildene, og knappen åpner først når verten vil", async () => {
    const host = await app.login(HOST);
    const ola = await app.login(OLA);
    const kari = await app.login(KARI);
    const [olaId, kariId, hostId] = [ids(app)[OLA], ids(app)[KARI], ids(app)[HOST]];
    const up = async (token: string) =>
      (await app.call("POST", "/media", { token, raw: new Uint8Array([1, 2, 3]), contentType: "image/jpeg" })).json.key as string;
    await app.call("POST", "/golf/admin/invitees", { token: host, body: { guest_ids: [olaId, kariId] } });
    await app.call("POST", "/golf/admin/send", { token: host });
    await app.call("POST", "/golf/respond", { token: ola, body: { answer: "accept", binding_confirmed: true } });
    // Kari er invitert, men har ikke svart: hun ser ingenting.
    expect((await app.call("GET", "/golf/injuries", { token: kari })).status).toBe(404);
    expect((await app.call("POST", "/golf/injuries", { token: kari, body: { media_key: await up(kari) } })).status).toBe(404);
    // Legevakten er stengt: Ola ser en tom liste og kan ikke sende inn.
    expect((await app.call("GET", "/golf", { token: ola })).json.golf.injuries_open).toBe(false);
    expect((await app.call("GET", "/golf/injuries", { token: ola })).json).toEqual({ open: false, patients: [], injuries: [] });
    expect((await app.call("POST", "/golf/injuries", { token: ola, body: { media_key: await up(ola) } })).status).toBe(403);
    // Verten åpner.
    const opened = await app.call("POST", "/golf/admin/info", { token: host, body: { injuries_open: true } });
    expect(opened.json.info).toMatchObject({ injuries_open: true, reveal_details: false });
    expect((await app.call("GET", "/golf", { token: ola })).json.golf.injuries_open).toBe(true);
    // Pasienten må være på laget (Kari har ikke sagt ja), og bildet må finnes.
    expect((await app.call("POST", "/golf/injuries", { token: ola, body: { media_key: await up(ola), patient_id: kariId } })).status).toBe(400);
    expect((await app.call("POST", "/golf/injuries", { token: ola, body: { caption: "uten bilde" } })).status).toBe(400);
    const key = await up(ola);
    const sent = await app.call("POST", "/golf/injuries", { token: ola, body: { media_key: key, patient_id: hostId, caption: "Akutt dansegulv-skade" } });
    expect(sent.status).toBe(200);
    expect(sent.json.injuries).toHaveLength(1);
    expect(sent.json.injuries[0]).toMatchObject({
      reporter: "Ola Hansen",
      caption: "Akutt dansegulv-skade",
      media_url: `/media/${key}`,
      media_type: "image",
      mine: true,
      can_delete: true,
    });
    expect(sent.json.injuries[0].patient.id).toBe(hostId);
    expect(sent.json.patients.map((p: { name: string }) => p.name)).toEqual(["Fredrik", "Ola Hansen"]);
    // Kari ser fortsatt ingenting, heller ikke via Wall.
    expect((await app.call("GET", "/golf/injuries", { token: kari })).status).toBe(404);
    expect(JSON.stringify((await app.call("GET", "/posts", { token: kari })).json)).not.toContain(key);
    // Verten ser alt, også i oversikten.
    expect((await app.call("GET", "/golf/admin", { token: host })).json.injuries).toBe(1);
    const id = sent.json.injuries[0].id;
    // Kari sier ja og ser bildet, men kan ikke slette Olas.
    await app.call("POST", "/golf/respond", { token: kari, body: { answer: "accept", binding_confirmed: true } });
    const seen = await app.call("GET", "/golf/injuries", { token: kari });
    expect(seen.json.injuries[0]).toMatchObject({ mine: false, can_delete: false });
    expect((await app.call("DELETE", `/golf/injuries/${id}`, { token: kari })).status).toBe(403);
    // Verten sletter, og filen blir liggende for minneboken.
    expect((await app.call("DELETE", `/golf/injuries/${id}`, { token: host })).json.injuries).toEqual([]);
    expect(app.media.objects.has(key)).toBe(true);
    // Stenger verten igjen, ser laget ingenting, men verten kan fortsatt se og sende inn.
    await app.call("POST", "/golf/admin/info", { token: host, body: { injuries_open: false } });
    const hostPost = await app.call("POST", "/golf/injuries", { token: host, body: { media_key: await up(host), patient_id: olaId } });
    expect(hostPost.json.injuries).toHaveLength(1);
    expect((await app.call("GET", "/golf/injuries", { token: ola })).json.injuries).toEqual([]);
    // Den som meldte inn kan slette sin egen.
    await app.call("POST", "/golf/admin/info", { token: host, body: { injuries_open: true } });
    const own = await app.call("POST", "/golf/injuries", { token: ola, body: { media_key: await up(ola) } });
    const mine = own.json.injuries.find((x: { mine: boolean }) => x.mine);
    expect(mine.patient).toBeNull();
    expect((await app.call("DELETE", `/golf/injuries/${mine.id}`, { token: ola })).status).toBe(200);
    // Fjerner verten Ola fra golf-repair, mister han tilgangen.
    await app.call("DELETE", `/golf/admin/invitees/${olaId}`, { token: host });
    expect((await app.call("GET", "/golf/injuries", { token: ola })).status).toBe(404);
  });

  it("verten kan endre teksten, men ikke tømme det som må stå der", async () => {
    const host = await app.login(HOST);
    expect((await app.call("POST", "/golf/admin/info", { token: host, body: { meet_text: " " } })).status).toBe(400);
    const r = await app.call("POST", "/golf/admin/info", { token: host, body: { deadline: "Svar innen 1. mars", greenfee: "ca. 800 kr" } });
    expect(r.json.info).toMatchObject({ deadline: "Svar innen 1. mars", greenfee: "ca. 800 kr", reveal_details: false, title: "Golf-repair" });
  });

  /** Ola og Kari har sagt ja. */
  const twoPlayers = async (host: string) => {
    const ola = await app.login(OLA);
    const kari = await app.login(KARI);
    await app.call("POST", "/golf/admin/invitees", { token: host, body: { guest_ids: [ids(app)[OLA], ids(app)[KARI]] } });
    await app.call("POST", "/golf/admin/send", { token: host });
    for (const t of [ola, kari]) await app.call("POST", "/golf/respond", { token: t, body: { answer: "accept", binding_confirmed: true } });
    return { ola, kari };
  };

  it("lagene: Fredrik setter dem, og de er skjult til han kunngjør dem", async () => {
    const host = await app.login(HOST);
    const { ola, kari } = await twoPlayers(host);
    const [olaId, kariId, hostId] = [ids(app)[OLA], ids(app)[KARI], ids(app)[HOST]];
    // Bare verten kan sette lag, og bare de som har sagt ja (og verten) kan stå på et.
    expect((await app.call("POST", "/golf/admin/teams", { token: ola, body: { teams: [] } })).status).toBe(403);
    expect((await app.call("POST", "/golf/admin/announce", { token: ola, body: { what: "teams" } })).status).toBe(403);
    expect((await app.call("POST", "/golf/admin/announce", { token: host, body: { what: "teams" } })).status).toBe(400);
    const extra = extraGuests(1)[0];
    expect((await app.call("POST", "/golf/admin/teams", { token: host, body: { teams: [{ id: 1, name: "A", guest_ids: [extra.id] }] } })).status).toBe(400);
    expect((await app.call("POST", "/golf/admin/teams", { token: host, body: { teams: [{ id: 1, guest_ids: [olaId] }, { id: 2, guest_ids: [olaId] }] } })).status).toBe(400);
    expect((await app.call("POST", "/golf/admin/teams", { token: host, body: { teams: [{ id: 9, guest_ids: [] }] } })).status).toBe(400);
    const set = await app.call("POST", "/golf/admin/teams", {
      token: host,
      body: { teams: [{ id: 1, name: "Slicerne", guest_ids: [olaId, hostId] }, { id: 2, name: "Hookerne", guest_ids: [kariId] }] },
    });
    expect(set.status).toBe(200);
    expect(set.json.teams.map((t: { id: number; players: { id: number }[] }) => [t.id, t.players.map((p) => p.id).sort()])).toEqual([
      [1, [hostId, olaId].sort()],
      [2, [kariId]],
    ]);
    // Ikke kunngjort: serveren sender ingenting om lagene.
    const before = (await app.call("GET", "/golf", { token: ola })).json.golf;
    expect(before.teams).toBeUndefined();
    expect(before.my_team_id).toBeUndefined();
    expect(before.teams_announced).toBe(false);
    const ann = await app.call("POST", "/golf/admin/announce", { token: host, body: { what: "teams" } });
    expect(ann.json.info.teams_announced).toBe(true);
    const after = (await app.call("GET", "/golf", { token: kari })).json.golf;
    expect(after.teams_announced).toBe(true);
    expect(after.my_team_id).toBe(2);
    expect(after.teams.map((t: { name: string }) => t.name)).toEqual(["Slicerne", "Hookerne"]);
    // Lag-id er stabil når Fredrik flytter folk og endrer navn.
    await app.call("POST", "/golf/admin/teams", { token: host, body: { teams: [{ id: 2, name: "Nye", guest_ids: [kariId, olaId] }] } });
    const moved = (await app.call("GET", "/golf", { token: ola })).json.golf;
    expect(moved.my_team_id).toBe(2);
    expect(moved.teams).toHaveLength(1);
    // Kan skjules igjen etter en test.
    await app.call("POST", "/golf/admin/announce", { token: host, body: { what: "teams", on: false } });
    expect((await app.call("GET", "/golf", { token: ola })).json.golf.teams).toBeUndefined();
    // Melder verten av en spiller, forsvinner han fra laget.
    await app.call("DELETE", `/golf/admin/invitees/${olaId}`, { token: host });
    const admin = (await app.call("GET", "/golf/admin", { token: host })).json;
    expect(admin.teams[0].players.map((p: { id: number }) => p.id)).toEqual([kariId]);
  });

  it("banen avsløres for seg når Fredrik utløser det", async () => {
    const host = await app.login(HOST);
    const { ola } = await twoPlayers(host);
    expect((await app.call("POST", "/golf/admin/announce", { token: host, body: { what: "course" } })).status).toBe(400);
    await app.call("POST", "/golf/admin/info", { token: host, body: { course: "Hemmelig bane" } });
    const hidden = (await app.call("GET", "/golf", { token: ola })).json.golf;
    expect(hidden.course).toBeUndefined();
    expect(hidden.course_revealed).toBe(false);
    const r = await app.call("POST", "/golf/admin/announce", { token: host, body: { what: "course" } });
    expect(r.json.info).toMatchObject({ course_revealed: true, teams_announced: false });
    const shown = (await app.call("GET", "/golf", { token: ola })).json.golf;
    expect(shown).toMatchObject({ course: "Hemmelig bane", course_revealed: true });
    expect(shown.teams).toBeUndefined();
    // Gjester som ikke er med ser fortsatt ingenting.
    const extra = extraGuests(1)[0];
    expect((await app.call("GET", "/golf", { token: await app.login(extra.code) })).status).toBe(404);
  });
});

describe("golf-repair: friskmelding etterpå", () => {
  const idOf = (code: string) => (app.sql.prepare("SELECT id FROM guests WHERE code = ?").get(code) as { id: number }).id;
  const upload = (token: string, contentType = "image/jpeg") =>
    app.call("POST", "/media", { token, raw: new Uint8Array([1, 2, 3]), contentType });
  /** Ola har sagt ja, Kari er invitert men har ikke svart. Ola og verten står på lag 1. */
  async function setup() {
    const host = await app.login(HOST);
    const ola = await app.login(OLA);
    const kari = await app.login(KARI);
    await app.call("POST", "/golf/admin/invitees", { token: host, body: { guest_ids: [idOf(OLA), idOf(KARI)] } });
    await app.call("POST", "/golf/admin/send", { token: host });
    await app.call("POST", "/golf/respond", { token: ola, body: { answer: "accept", binding_confirmed: true } });
    app.sql.exec(`INSERT INTO golf_teams (id, name, updated_at) VALUES (1, 'Slicerne', 'x'), (2, '', 'x')`);
    app.sql.exec(`INSERT INTO golf_team_members (guest_id, team_id, updated_at) VALUES (${idOf(OLA)}, 1, 'x'), (${idOf(HOST)}, 1, 'x')`);
    return { host, ola, kari };
  }

  it("bare verten kan skrive, og bare for de som er med", async () => {
    const { host, ola } = await setup();
    expect((await app.call("GET", "/golf/admin/discharges", { token: ola })).status).toBe(403);
    expect((await app.call("POST", `/golf/admin/discharges/${idOf(OLA)}`, { token: ola, body: { title: "x" } })).status).toBe(403);
    // Kari har ikke sagt ja: ingen friskmelding.
    expect((await app.call("POST", `/golf/admin/discharges/${idOf(KARI)}`, { token: host, body: { title: "x" } })).status).toBe(404);
    expect((await app.call("POST", `/golf/admin/discharges/${idOf(OLA)}`, { token: host, body: { title: "x".repeat(81) } })).status).toBe(400);
    const r = await app.call("POST", `/golf/admin/discharges/${idOf(OLA)}`, { token: host, body: { title: "Dagens mirakel", note: "Traff fairway én gang." } });
    expect(r.json.sent_at).toBeNull();
    // Verten står på lag 1 og kan også få friskmelding.
    expect(r.json.discharges.map((d: { name: string }) => d.name)).toEqual(["Fredrik", "Ola Hansen"]);
    const olaD = r.json.discharges.find((d: { guest_id: number }) => d.guest_id === idOf(OLA));
    expect(olaD).toMatchObject({ title: "Dagens mirakel", note: "Traff fairway én gang.", team: { id: 1, name: "Slicerne", photo_url: null } });
    expect(r.json.teams).toEqual([
      { id: 1, name: "Slicerne", photo_url: null },
      { id: 2, name: "Lag 2", photo_url: null },
    ]);
  });

  it("ingen ser friskmeldingen før verten sender, og gjester utenfor golf ser aldri noe", async () => {
    const { host, ola, kari } = await setup();
    await app.call("POST", `/golf/admin/discharges/${idOf(OLA)}`, { token: host, body: { title: "Bør ikke behandles igjen" } });
    const img = await upload(host);
    const photo = await app.call("POST", "/golf/admin/team-photo/1", { token: host, body: { media_key: img.json.key } });
    expect(photo.json.teams[0].photo_url).toBe(`/media/${img.json.key}`);
    expect((await app.call("GET", "/golf", { token: ola })).json.golf.discharges).toBeUndefined();
    // Prøve til verten: fortsatt skjult for deltakerne.
    const test = await app.call("POST", "/golf/admin/discharges-send", { token: host, body: { test: true } });
    expect(test.json).toMatchObject({ test: true, sent: 0, sent_at: null });
    expect((await app.call("GET", "/golf", { token: ola })).json.golf.discharges).toBeUndefined();

    const sent = await app.call("POST", "/golf/admin/discharges-send", { token: host, body: {} });
    expect(sent.json.sent).toBe(1);
    expect(sent.json.sent_at).not.toBeNull();
    expect((await app.call("POST", "/golf/admin/discharges-send", { token: host, body: {} })).status).toBe(409);
    const g = (await app.call("GET", "/golf", { token: ola })).json.golf;
    // Bare friskmeldinger med tittel vises (verten har ingen).
    expect(g.discharges).toEqual([
      {
        guest_id: idOf(OLA),
        name: "Ola Hansen",
        photo_url: null,
        title: "Bør ikke behandles igjen",
        note: "",
        team: { id: 1, name: "Slicerne", photo_url: `/media/${img.json.key}` },
      },
    ]);
    // Kari har ikke sagt ja: ingen discharges. Gjester utenfor golf får 404.
    expect((await app.call("GET", "/golf", { token: kari })).json.golf.discharges).toBeUndefined();
    await app.call("DELETE", `/golf/admin/invitees/${idOf(KARI)}`, { token: host });
    expect((await app.call("GET", "/golf", { token: kari })).status).toBe(404);
    // Verten kan trekke dem tilbake.
    await app.call("DELETE", "/golf/admin/discharges-send", { token: host });
    expect((await app.call("GET", "/golf", { token: ola })).json.golf.discharges).toBeUndefined();
  });

  it("varsel bare til deltakere med friskmelding, og prøven bare til verten", async () => {
    const { generateKeyPairSync } = await import("node:crypto");
    const pem = generateKeyPairSync("ec", { namedCurve: "P-256" }).privateKey.export({ type: "pkcs8", format: "pem" }).toString();
    app = createApp({ APNS_KEY: pem, APNS_KEY_ID: "K", APNS_TEAM_ID: "T", APNS_TOPIC: "no.test" });
    seedGuests(app);
    const sent: { url: string; body: string }[] = [];
    vi.stubGlobal("fetch", vi.fn(async (url: string, init: RequestInit) => (sent.push({ url, body: String(init.body) }), new Response(""))));
    const { host, ola, kari } = await setup();
    await app.call("POST", "/devices", { token: host, body: { token: "aa".repeat(32), environment: "production" } });
    await app.call("POST", "/devices", { token: ola, body: { token: "bb".repeat(32), environment: "production" } });
    await app.call("POST", "/devices", { token: kari, body: { token: "cc".repeat(32), environment: "production" } });
    expect((await app.call("POST", "/golf/admin/discharges-send", { token: host, body: {} })).status).toBe(400);
    await app.call("POST", `/golf/admin/discharges/${idOf(OLA)}`, { token: host, body: { title: "Dagens mirakel" } });
    await app.call("POST", `/golf/admin/discharges/${idOf(HOST)}`, { token: host, body: { title: "Overlege" } });
    sent.length = 0;
    await app.call("POST", "/golf/admin/discharges-send", { token: host, body: { test: true } });
    expect(sent.map((s) => s.url)).toEqual([`https://api.push.apple.com/3/device/${"aa".repeat(32)}`]);
    sent.length = 0;
    await app.call("POST", "/golf/admin/discharges-send", { token: host, body: {} });
    expect(sent.map((s) => s.url)).toEqual([`https://api.push.apple.com/3/device/${"bb".repeat(32)}`]);
    expect(JSON.parse(sent[0].body)).toMatchObject({ aps: { alert: { title: "Du er friskmeldt 🩺", body: "Åpne appen." } }, tab: "golf" });
  });

  it("lagbildet må være et bilde, og det gamle tas vare på når det byttes", async () => {
    const { host, ola } = await setup();
    const video = await upload(host, "video/mp4");
    expect((await app.call("POST", "/golf/admin/team-photo/1", { token: host, body: { media_key: video.json.key } })).status).toBe(400);
    expect((await app.call("POST", "/golf/admin/team-photo/9", { token: host, body: { media_key: video.json.key } })).status).toBe(404);
    const a = await upload(host);
    expect((await app.call("POST", "/golf/admin/team-photo/1", { token: ola, body: { media_key: a.json.key } })).status).toBe(403);
    await app.call("POST", "/golf/admin/team-photo/1", { token: host, body: { media_key: a.json.key } });
    expect((await app.call("POST", "/golf/admin/team-photo/2", { token: host, body: { media_key: a.json.key } })).status).toBe(400);
    const b = await upload(host);
    await app.call("POST", "/golf/admin/team-photo/1", { token: host, body: { media_key: b.json.key } });
    expect((await app.call("GET", `/media/${a.json.key}`)).status).toBe(200);
    const del = await app.call("DELETE", "/golf/admin/team-photo/1", { token: host });
    expect(del.json.teams[0].photo_url).toBeNull();
    expect((await app.call("GET", `/media/${b.json.key}`)).status).toBe(200);
  });
});
