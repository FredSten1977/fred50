import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { resetReconcileThrottle } from "../src/playlists";
import { resetSoundCloudCache } from "../src/soundcloud";
import { type TestApp, createApp } from "./helpers/worker";

const HOST = "5050";
const KARI = "2404";
const OLA = "1111";
const SET = "soundcloud:tracks:111";
const SET2 = "soundcloud:tracks:222";
const FREDS_OWN = "soundcloud:tracks:999";
const PLAYLIST = "soundcloud:playlists:42";

function scTrack(urn: string) {
  return {
    urn,
    title: `DJ-sett ${urn.split(":")[2]}`,
    duration: 3_600_000,
    artwork_url: `https://i1.sndcdn.com/artworks-${urn.split(":")[2]}-large.jpg`,
    permalink_url: `https://soundcloud.com/dj/sett-${urn.split(":")[2]}`,
    user: { username: "DJ Fred" },
  };
}

let app: TestApp;
let calls: { method: string; url: string; body: any; auth: string }[];
let playlist: string[] | null; // null = finnes ikke ennå
let failPlaylistRead: boolean;
let tokenRequests: URLSearchParams[];

beforeEach(() => {
  resetReconcileThrottle();
  resetSoundCloudCache();
  app = createApp({ SOUNDCLOUD_CLIENT_ID: "scid", SOUNDCLOUD_CLIENT_SECRET: "scsecret" });
  app.sql.exec(`INSERT INTO guests (code, name, plus_one, created_at) VALUES ('${KARI}', 'Kari Nordmann', 1, 'x'), ('${OLA}', 'Ola Hansen', 0, 'x')`);
  calls = [];
  playlist = null;
  failPlaylistRead = false;
  tokenRequests = [];
  vi.stubGlobal(
    "fetch",
    vi.fn(async (url: string, init?: RequestInit) => {
      const method = init?.method ?? "GET";
      const headers = (init?.headers ?? {}) as Record<string, string>;
      const raw = typeof init?.body === "string" ? init.body : "";
      const body = raw.startsWith("{") ? JSON.parse(raw) : raw;
      calls.push({ method, url, body, auth: headers.authorization ?? "" });
      if (url === "https://secure.soundcloud.com/oauth/token") {
        const p = new URLSearchParams(raw);
        tokenRequests.push(p);
        if (p.get("grant_type") === "client_credentials") return Response.json({ access_token: "app-token", expires_in: 3600 });
        return Response.json({ access_token: "user-token", refresh_token: "sc-refresh", expires_in: 3600 });
      }
      const u = new URL(url);
      if (u.pathname === "/me") return Response.json({ urn: "soundcloud:users:7", username: "fredsten" });
      if (u.pathname === "/tracks" && method === "GET") return Response.json({ collection: [scTrack(SET), scTrack(SET2)], next_href: null });
      if (u.pathname.startsWith("/tracks/")) return Response.json(scTrack(decodeURIComponent(u.pathname.slice(8))));
      if (u.pathname === "/playlists" && method === "POST") {
        playlist = body.playlist.tracks.map((t: { urn: string }) => t.urn);
        return Response.json({ urn: PLAYLIST, permalink_url: "https://soundcloud.com/fredsten/sets/fred50-dj-sett" }, { status: 201 });
      }
      if (u.pathname === `/playlists/${PLAYLIST}/tracks`) {
        if (failPlaylistRead || playlist === null) return new Response("nei", { status: 500 });
        return Response.json({ collection: playlist.map((urn) => ({ urn })), next_href: null });
      }
      if (u.pathname === `/playlists/${PLAYLIST}` && method === "PUT") {
        playlist = body.playlist.tracks.map((t: { urn: string }) => t.urn);
        return Response.json({ urn: PLAYLIST });
      }
      throw new Error(`Uventet fetch ${method} ${url}`);
    }),
  );
});
afterEach(() => vi.unstubAllGlobals());

async function connect(host: string) {
  const c = await app.call("POST", "/soundcloud/connect", { token: host });
  expect(c.status).toBe(200);
  const auth = new URL(c.json.url);
  expect(auth.origin + auth.pathname).toBe("https://secure.soundcloud.com/authorize");
  expect(auth.searchParams.get("code_challenge_method")).toBe("S256");
  expect(auth.searchParams.get("redirect_uri")).toBe("https://api.test/soundcloud/callback");
  const state = auth.searchParams.get("state")!;
  const res = await app.call("GET", `/soundcloud/callback?code=abc&state=${state}`);
  expect(res.status).toBe(200);
  return { state, challenge: auth.searchParams.get("code_challenge")! };
}

async function suggestAndApprove(kari: string, host: string, urn: string) {
  const s = await app.call("POST", "/songs", { token: kari, body: { soundcloud_urn: urn } });
  expect(s.status).toBe(200);
  const d = await app.call("POST", `/songs/${s.json.song.id}/decision`, { token: host, body: { list: "dj" } });
  expect(d.status).toBe(200);
  return { id: s.json.song.id as number, decision: d.json };
}

describe("DJ-sett fra SoundCloud", () => {
  it("søker i SoundCloud med app-tokenet, og tokenet gjenbrukes", async () => {
    const kari = await app.login(KARI);
    const r = await app.call("GET", "/soundcloud/search?q=house", { token: kari });
    expect(r.status).toBe(200);
    expect(r.json.tracks[0]).toEqual({
      soundcloud_urn: SET,
      title: "DJ-sett 111",
      artist: "DJ Fred",
      image_url: "https://i1.sndcdn.com/artworks-111-t300x300.jpg",
      duration_ms: 3_600_000,
      url: "https://soundcloud.com/dj/sett-111",
    });
    expect(calls.find((c) => c.url.startsWith("https://api.soundcloud.com/tracks?"))!.auth).toBe("OAuth app-token");
    await app.call("GET", "/soundcloud/search?q=techno", { token: kari });
    expect(tokenRequests.filter((p) => p.get("grant_type") === "client_credentials")).toHaveLength(1);
    expect((await app.call("GET", "/soundcloud/search?q=house")).status).toBe(401);
  });

  it("sier fra når SoundCloud ikke er satt opp", async () => {
    app = createApp({});
    const host = await app.login(HOST);
    expect((await app.call("GET", "/soundcloud/search?q=house", { token: host })).json).toEqual({ error: "SoundCloud er ikke satt opp ennå" });
    expect((await app.call("GET", "/soundcloud/status", { token: host })).json).toMatchObject({ configured: false, connected: false });
  });

  it("forslag lagres som SoundCloud og kan bare godkjennes til DJ set", async () => {
    const kari = await app.login(KARI);
    const ola = await app.login(OLA);
    const host = await app.login(HOST);
    const s = await app.call("POST", "/songs", { token: kari, body: { soundcloud_urn: SET } });
    expect(s.json.song).toMatchObject({ source: "soundcloud", spotify_id: SET, url: "https://soundcloud.com/dj/sett-111", status: "pending" });
    expect((await app.call("POST", "/songs", { token: ola, body: { soundcloud_urn: SET } })).status).toBe(409);
    expect((await app.call("POST", "/songs", { token: ola, body: { soundcloud_urn: "soundcloud:playlists:1" } })).status).toBe(400);
    const bad = await app.call("POST", `/songs/${s.json.song.id}/decision`, { token: host, body: { list: "late" } });
    expect(bad.status).toBe(400);
    const ok = await app.call("POST", `/songs/${s.json.song.id}/decision`, { token: host, body: { list: "dj" } });
    expect(ok.json.soundcloud).toMatchObject({ ok: false, error: "SoundCloud er ikke koblet til ennå" });
    const songs = (await app.call("GET", "/songs", { token: ola })).json;
    expect(songs.lists.dj.map((x: any) => x.spotify_id)).toEqual([SET]);
    expect((await app.call("GET", "/soundcloud/status", { token: host })).json).toMatchObject({ configured: true, connected: false, waiting: 1 });
  });

  it("bare verten kobler til, med PKCE, og refresh token gis aldri ut", async () => {
    const kari = await app.login(KARI);
    expect((await app.call("POST", "/soundcloud/connect", { token: kari })).status).toBe(403);
    expect((await app.call("POST", "/soundcloud/sync", { token: kari })).status).toBe(403);
    expect((await app.call("GET", "/soundcloud/status", { token: kari })).status).toBe(403);
    expect((await app.call("GET", "/soundcloud/callback?code=abc&state=feil")).status).toBe(400);

    const host = await app.login(HOST);
    const { state, challenge } = await connect(host);
    const exchange = tokenRequests.find((p) => p.get("grant_type") === "authorization_code")!;
    const verifier = exchange.get("code_verifier")!;
    const digest = new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(verifier)));
    expect(Buffer.from(digest).toString("base64url")).toBe(challenge);
    expect(app.sql.prepare("SELECT soundcloud_user FROM soundcloud_auth").get()).toMatchObject({ soundcloud_user: "fredsten" });
    expect((await app.call("GET", `/soundcloud/callback?code=abc&state=${state}`)).status).toBe(400);
    expect(JSON.stringify((await app.call("GET", "/songs", { token: kari })).json)).not.toContain("sc-refresh");
  });

  it("godkjente sett legges i spillelisten, som lages første gang, og avviste tas ut", async () => {
    const kari = await app.login(KARI);
    const host = await app.login(HOST);
    // Godkjent før tilkobling: legges inn når SoundCloud kobles til, og listen lages da.
    await suggestAndApprove(kari, host, SET);
    await connect(host);
    expect(calls.find((c) => c.method === "POST" && c.url === "https://api.soundcloud.com/playlists")!.body.playlist).toMatchObject({
      title: "Fred50 DJ-sett",
      sharing: "public",
    });
    expect(playlist).toEqual([SET]);

    // Fredrik legger selv inn et sett i SoundCloud. Det skal bli liggende.
    playlist!.push(FREDS_OWN);
    const { id: id2, decision } = await suggestAndApprove(kari, host, SET2);
    expect(decision.soundcloud).toMatchObject({ ok: true, added: 1, removed: 0 });
    expect(playlist).toEqual([SET, FREDS_OWN, SET2]);
    expect(calls.filter((c) => c.method === "POST" && c.url === "https://api.soundcloud.com/playlists")).toHaveLength(1);

    // Samme valg på nytt endrer ingenting.
    calls.length = 0;
    await app.call("POST", `/songs/${id2}/decision`, { token: host, body: { list: "dj" } });
    expect(calls.filter((c) => c.method === "PUT")).toHaveLength(0);

    // Avvis: tas ut.
    const rej = await app.call("POST", `/songs/${id2}/decision`, { token: host, body: { list: null } });
    expect(rej.json.soundcloud).toMatchObject({ ok: true, removed: 1 });
    expect(playlist).toEqual([SET, FREDS_OWN]);

    const songs = (await app.call("GET", "/songs", { token: kari })).json;
    expect(songs.soundcloud.playlist_url).toBe("https://soundcloud.com/fredsten/sets/fred50-dj-sett");
  });

  it("et sett slettet i SoundCloud forsvinner fra appen, men ingenting slettes når listen ikke kan leses", async () => {
    const kari = await app.login(KARI);
    const host = await app.login(HOST);
    await connect(host);
    await suggestAndApprove(kari, host, SET);
    await suggestAndApprove(kari, host, SET2);
    expect(playlist).toEqual([SET, SET2]);

    playlist = [SET2];
    failPlaylistRead = true;
    const failed = (await app.call("POST", "/soundcloud/sync", { token: host })).json;
    expect(failed.fromSoundCloud).toMatchObject({ ok: false, removed: 0 });
    expect((await app.call("GET", "/songs", { token: kari })).json.lists.dj).toHaveLength(2);

    failPlaylistRead = false;
    resetSoundCloudCache();
    const songs = (await app.call("GET", "/songs", { token: kari })).json;
    expect(songs.lists.dj.map((s: any) => s.spotify_id)).toEqual([SET2]);
    expect(app.sql.prepare("SELECT status, playlist_synced FROM songs WHERE spotify_id = ?").get(SET)).toMatchObject({ status: "removed", playlist_synced: null });
    // Et slettet sett kan ikke foreslås på nytt.
    expect((await app.call("POST", "/songs", { token: kari, body: { soundcloud_urn: SET } })).status).toBe(409);
  });

  it("SoundCloud-sett i DJ set blir ikke rørt av Spotify-synken", async () => {
    const kari = await app.login(KARI);
    const host = await app.login(HOST);
    await connect(host);
    await suggestAndApprove(kari, host, SET);
    // Spotify er ikke koblet til, så Spotify-synken har ingenting å gjøre med settet.
    const sp = (await app.call("GET", "/spotify/status", { token: host })).json;
    expect(sp).toMatchObject({ connected: false, waiting: 0 });
    expect(calls.some((c) => c.url.includes("spotify.com"))).toBe(false);
  });
});
