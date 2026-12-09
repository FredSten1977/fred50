import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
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
