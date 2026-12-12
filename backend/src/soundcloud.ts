// DJ-sett fra SoundCloud: søk, og godkjente sett i Fredriks SoundCloud-spilleliste.
//
// Samme regler som Spotify-delen: gjesten søker og foreslår, verten lytter og godkjenner,
// godkjente sett legges i spillelisten, avviste tas ut, og et sett Fredrik sletter
// direkte i SoundCloud forsvinner også fra appen.
//
// Søket bruker app-nøkkelen (Client Credentials). Å endre spillelisten krever Fredriks
// egen innlogging (OAuth 2.1 med PKCE). Backenden lagrer refresh token i D1, og det
// forlater aldri backenden. Spillelisten «Fred50 DJ-sett» lages automatisk første gang.

import { type Env, type Route, HttpError, now, requireHost, requireMe } from "./util";

const API = "https://api.soundcloud.com";
const AUTH = "https://secure.soundcloud.com";
const STATE_TTL_MS = 10 * 60_000;
export const PLAYLIST_TITLE = "Fred50 DJ-sett";
/** Listen i appen som SoundCloud-settene hører til. */
export const SC_LIST = "dj";
const URN_RE = /^soundcloud:tracks:\d+$/;

function configured(env: Env): { id: string; secret: string } {
  if (!env.SOUNDCLOUD_CLIENT_ID || !env.SOUNDCLOUD_CLIENT_SECRET) throw new HttpError(503, "SoundCloud er ikke satt opp ennå");
  return { id: env.SOUNDCLOUD_CLIENT_ID, secret: env.SOUNDCLOUD_CLIENT_SECRET };
}

interface TokenResponse {
  ok: boolean;
  access_token?: string;
  refresh_token?: string;
  expires_in?: number;
  error?: string;
}

async function tokenRequest(params: Record<string, string>, basic?: string): Promise<TokenResponse> {
  const res = await fetch(`${AUTH}/oauth/token`, {
    method: "POST",
    headers: {
      accept: "application/json; charset=utf-8",
      "content-type": "application/x-www-form-urlencoded",
      ...(basic ? { authorization: `Basic ${basic}` } : {}),
    },
    body: new URLSearchParams(params).toString(),
  });
  const j = (await res.json().catch(() => ({}))) as Omit<TokenResponse, "ok">;
  return { ok: res.ok && !!j.access_token, ...j };
}

// ---------- søk (app-token) ----------

let cachedApp: { token: string; expires: number } | null = null;

async function appToken(env: Env): Promise<string> {
  const { id, secret } = configured(env);
  if (cachedApp && cachedApp.expires > Date.now() + 60_000) return cachedApp.token;
  const row = await env.DB.prepare("SELECT access_token, expires_at FROM soundcloud_app_token WHERE id = 1").first<{ access_token: string; expires_at: number }>();
  if (row && row.expires_at > Date.now() + 60_000) {
    cachedApp = { token: row.access_token, expires: row.expires_at };
    return row.access_token;
  }
  const t = await tokenRequest({ grant_type: "client_credentials" }, btoa(`${id}:${secret}`));
  if (!t.ok) throw new HttpError(502, "Fikk ikke kontakt med SoundCloud");
  cachedApp = { token: t.access_token!, expires: Date.now() + (t.expires_in ?? 3600) * 1000 };
  await env.DB.prepare(
    "INSERT INTO soundcloud_app_token (id, access_token, expires_at) VALUES (1, ?, ?) ON CONFLICT(id) DO UPDATE SET access_token = excluded.access_token, expires_at = excluded.expires_at",
  )
    .bind(cachedApp.token, cachedApp.expires)
    .run();
  return cachedApp.token;
}

/** Bare for tester. */
export function resetSoundCloudCache() {
  cachedApp = null;
  lastReconcile = 0;
}

export interface ScTrack {
  soundcloud_urn: string;
  title: string;
  artist: string;
  image_url: string | null;
  duration_ms: number;
  url: string;
}

interface SoundCloudTrack {
  urn: string;
  title: string;
  duration: number;
  artwork_url?: string | null;
  permalink_url: string;
  metadata_artist?: string | null;
  user?: { username?: string; avatar_url?: string | null } | null;
}

export function toScTrack(t: SoundCloudTrack): ScTrack {
  // SoundCloud gir 100x100 («-large»). 300x300 ser skarpt ut i appen.
  const art = t.artwork_url || t.user?.avatar_url || null;
  return {
    soundcloud_urn: t.urn,
    title: t.title,
    artist: t.metadata_artist || t.user?.username || "",
    image_url: art ? art.replace("-large.", "-t300x300.") : null,
    duration_ms: t.duration,
    url: t.permalink_url,
  };
}

async function sc(token: string, method: string, path: string, body?: unknown): Promise<Response> {
  return fetch(path.startsWith("https://") ? path : `${API}${path}`, {
    method,
    headers: {
      authorization: `OAuth ${token}`,
      accept: "application/json; charset=utf-8",
      ...(body ? { "content-type": "application/json" } : {}),
    },
    body: body ? JSON.stringify(body) : undefined,
  });
}

export async function searchScTracks(env: Env, q: string): Promise<ScTrack[]> {
  const token = await appToken(env);
  const res = await sc(token, "GET", `/tracks?q=${encodeURIComponent(q)}&access=playable,preview&limit=15&linked_partitioning=true`);
  if (!res.ok) throw new HttpError(502, "SoundCloud-søket feilet");
  const j = (await res.json()) as { collection?: SoundCloudTrack[] } | SoundCloudTrack[];
  const items = Array.isArray(j) ? j : (j.collection ?? []);
  return items.filter((t) => t && URN_RE.test(t.urn)).map(toScTrack);
}

/** Henter ett spor, så et forslag alltid er et ekte SoundCloud-spor. */
export async function getScTrack(env: Env, urn: string): Promise<ScTrack> {
  if (!URN_RE.test(urn)) throw new HttpError(400, "Ugyldig SoundCloud-ID");
  const token = await appToken(env);
  const res = await sc(token, "GET", `/tracks/${urn}`);
  if (res.status === 404 || res.status === 400) throw new HttpError(404, "Fant ikke settet på SoundCloud");
  if (!res.ok) throw new HttpError(502, "Fikk ikke kontakt med SoundCloud");
  return toScTrack((await res.json()) as SoundCloudTrack);
}

// ---------- Fredriks spilleliste (brukertoken) ----------

interface AuthRow {
  refresh_token: string;
  access_token: string | null;
  expires_at: number | null;
  soundcloud_user: string | null;
  playlist_urn: string | null;
  playlist_url: string | null;
}

export function redirectUri(url: URL) {
  return `${url.origin}/soundcloud/callback`;
}

/** Fredriks access token (fornyes automatisk). Kaster 409 hvis SoundCloud ikke er koblet til. */
async function userAuth(env: Env): Promise<{ token: string; row: AuthRow }> {
  const { id, secret } = configured(env);
  const row = await env.DB.prepare("SELECT * FROM soundcloud_auth WHERE id = 1").first<AuthRow>();
  if (!row) throw new HttpError(409, "SoundCloud er ikke koblet til ennå");
  if (row.access_token && (row.expires_at ?? 0) > Date.now() + 60_000) return { token: row.access_token, row };
  // Refresh token kan bare brukes én gang, så det nye lagres med en gang.
  const t = await tokenRequest({ grant_type: "refresh_token", client_id: id, client_secret: secret, refresh_token: row.refresh_token });
  if (!t.ok) {
    if (t.error === "invalid_grant") {
      await env.DB.prepare("UPDATE soundcloud_auth SET access_token = NULL WHERE id = 1").run();
      throw new HttpError(409, "SoundCloud-tilkoblingen er utløpt. Koble til på nytt.");
    }
    throw new HttpError(502, "Fikk ikke kontakt med SoundCloud");
  }
  await env.DB.prepare("UPDATE soundcloud_auth SET access_token = ?, expires_at = ?, refresh_token = ?, updated_at = ? WHERE id = 1")
    .bind(t.access_token, Date.now() + (t.expires_in ?? 3600) * 1000, t.refresh_token ?? row.refresh_token, now())
    .run();
  return { token: t.access_token!, row };
}

async function scOrThrow(token: string, method: string, path: string, body?: unknown): Promise<Response> {
  const res = await sc(token, method, path, body);
  if (!res.ok) {
    const detail = await res.text().catch(() => "");
    console.error(`SoundCloud ${method} ${path} ${res.status} ${detail}`);
    if (res.status === 401 || res.status === 403) throw new HttpError(502, "SoundCloud nektet endringen. Koble til på nytt.");
    throw new HttpError(502, "SoundCloud-listen kunne ikke oppdateres");
  }
  return res;
}

/** Spillelisten «Fred50 DJ-sett». Lages første gang. */
async function ensurePlaylist(env: Env, token: string, row: AuthRow): Promise<string> {
  if (row.playlist_urn) return row.playlist_urn;
  const res = await scOrThrow(token, "POST", "/playlists", {
    playlist: { title: PLAYLIST_TITLE, description: "DJ-sett gjestene har ønsket seg til Fredriks 50-årsdag.", sharing: "public", tracks: [] },
  });
  const p = (await res.json()) as { urn: string; permalink_url?: string };
  await env.DB.prepare("UPDATE soundcloud_auth SET playlist_urn = ?, playlist_url = ?, updated_at = ? WHERE id = 1")
    .bind(p.urn, p.permalink_url ?? null, now())
    .run();
  row.playlist_urn = p.urn;
  row.playlist_url = p.permalink_url ?? null;
  return p.urn;
}

/** Sporene som ligger i spillelisten nå, i rekkefølge, eller null hvis listen ikke kunne leses. */
async function playlistTrackUrns(token: string, playlistUrn: string): Promise<string[] | null> {
  const urns: string[] = [];
  let next: string | null = `/playlists/${playlistUrn}/tracks?access=playable,preview,blocked&limit=200&linked_partitioning=true`;
  for (let pages = 0; next && pages < 20; pages++) {
    const res = await sc(token, "GET", next);
    if (!res.ok) {
      console.error(`SoundCloud GET playlist ${playlistUrn} ${res.status}`);
      return null;
    }
    const j = (await res.json().catch(() => null)) as { collection?: { urn?: string }[]; next_href?: string | null } | { urn?: string }[] | null;
    const items = Array.isArray(j) ? j : j?.collection;
    // Uten en liste vet vi ikke hva som ligger der, og da sletter vi ingenting.
    if (!Array.isArray(items)) return null;
    for (const it of items) if (it?.urn) urns.push(it.urn);
    next = Array.isArray(j) ? null : (j?.next_href ?? null);
  }
  return next ? null : urns;
}

export interface ScSyncResult {
  ok: boolean;
  added: number;
  removed: number;
  error?: string;
}

/**
 * Får SoundCloud-listen i takt med databasen: godkjente sett legges inn, avviste tas ut.
 * Sett Fredrik selv har lagt i listen blir liggende. Sett som feiler prøves igjen neste gang.
 */
export async function syncSoundCloud(env: Env): Promise<ScSyncResult> {
  const r = await env.DB.prepare(
    `SELECT id, spotify_id AS urn, status, list, playlist_synced FROM songs
     WHERE source = 'soundcloud' AND (
       (status = 'approved' AND list = '${SC_LIST}' AND playlist_synced IS NULL)
       OR ((status != 'approved' OR list IS NOT '${SC_LIST}') AND playlist_synced IS NOT NULL))
     ORDER BY decided_at, id`,
  ).all<{ id: number; urn: string; status: string; list: string | null; playlist_synced: string | null }>();
  const out: ScSyncResult = { ok: true, added: 0, removed: 0 };
  if (r.results.length === 0) return out;
  try {
    const { token, row } = await userAuth(env);
    const playlist = await ensurePlaylist(env, token, row);
    const current = await playlistTrackUrns(token, playlist);
    if (!current) throw new HttpError(502, "SoundCloud-listen kunne ikke leses");
    const add = r.results.filter((s) => s.playlist_synced === null).map((s) => s.urn);
    const remove = new Set(r.results.filter((s) => s.playlist_synced !== null).map((s) => s.urn));
    const kept = current.filter((u) => !remove.has(u));
    const next = [...kept, ...add.filter((u) => !kept.includes(u))];
    out.removed = current.length - kept.length;
    out.added = next.length - kept.length;
    if (out.added || out.removed) {
      await scOrThrow(token, "PUT", `/playlists/${playlist}`, { playlist: { tracks: next.map((urn) => ({ urn })) } });
    }
    await env.DB.batch(
      r.results.map((s) =>
        env.DB.prepare("UPDATE songs SET playlist_synced = ? WHERE id = ?").bind(s.playlist_synced === null ? SC_LIST : null, s.id),
      ),
    );
  } catch (e) {
    if (!(e instanceof HttpError)) throw e;
    out.ok = false;
    out.error = e.message;
    out.added = out.removed = 0;
  }
  return out;
}

export interface ScReconcileResult {
  ok: boolean;
  removed: number;
  error?: string;
}

/**
 * Speiler slettinger Fredrik gjør direkte i SoundCloud tilbake til appen.
 * Bare sett backenden selv har lagt inn vurderes, og kan ikke listen leses, slettes ingenting.
 */
export async function reconcileSoundCloud(env: Env): Promise<ScReconcileResult> {
  const out: ScReconcileResult = { ok: true, removed: 0 };
  const r = await env.DB.prepare(
    `SELECT id, spotify_id AS urn FROM songs WHERE source = 'soundcloud' AND status = 'approved' AND playlist_synced = '${SC_LIST}'`,
  ).all<{ id: number; urn: string }>();
  if (r.results.length === 0) return out;
  try {
    const { token, row } = await userAuth(env);
    if (!row.playlist_urn) return out;
    const current = await playlistTrackUrns(token, row.playlist_urn);
    if (!current) throw new HttpError(502, "SoundCloud-listen kunne ikke leses");
    const here = new Set(current);
    for (const s of r.results) {
      if (here.has(s.urn)) continue;
      await env.DB.prepare(
        "UPDATE songs SET status = 'removed', playlist_synced = NULL, decided_at = ? WHERE id = ? AND status = 'approved' AND playlist_synced = ?",
      )
        .bind(now(), s.id, SC_LIST)
        .run();
      out.removed++;
    }
  } catch (e) {
    if (!(e instanceof HttpError)) throw e;
    out.ok = false;
    out.error = e.message;
  }
  return out;
}

const RECONCILE_EVERY_MS = 30_000;
let lastReconcile = 0;

/** Som reconcileSoundCloud, men høyst hvert 30. sekund og uten å kaste feil (brukes når låtlistene lastes). */
export async function reconcileSoundCloudIfDue(env: Env): Promise<void> {
  if (!env.SOUNDCLOUD_CLIENT_ID || !env.SOUNDCLOUD_CLIENT_SECRET) return;
  if (Date.now() - lastReconcile < RECONCILE_EVERY_MS) return;
  lastReconcile = Date.now();
  try {
    await reconcileSoundCloud(env);
  } catch (e) {
    console.error("Synk fra SoundCloud feilet", e);
  }
}

/** Lenken til spillelisten (ikke hemmelig), eller null før den er laget. */
export async function playlistUrl(env: Env): Promise<string | null> {
  const row = await env.DB.prepare("SELECT playlist_url FROM soundcloud_auth WHERE id = 1").first<{ playlist_url: string | null }>();
  return row?.playlist_url ?? null;
}

// ---------- PKCE ----------

function base64url(bytes: Uint8Array): string {
  let s = "";
  for (const b of bytes) s += String.fromCharCode(b);
  return btoa(s).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

async function pkcePair(): Promise<{ verifier: string; challenge: string }> {
  const verifier = base64url(crypto.getRandomValues(new Uint8Array(32)));
  const digest = new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(verifier)));
  return { verifier, challenge: base64url(digest) };
}

function page(title: string, msg: string, status = 200) {
  const esc = (s: string) => s.replace(/[&<>"]/g, (c) => `&#${c.charCodeAt(0)};`);
  return new Response(
    `<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>${esc(title)}</title>
<body style="font-family:-apple-system,system-ui,sans-serif;max-width:32rem;margin:15vh auto;padding:0 1.5rem;text-align:center">
<h1 style="font-size:1.6rem">${esc(title)}</h1><p style="font-size:1.1rem;line-height:1.5">${esc(msg)}</p></body>`,
    { status, headers: { "content-type": "text/html; charset=utf-8" } },
  );
}

export const soundcloudRoutes: Route[] = [
  [
    "GET",
    "/soundcloud/search",
    async (ctx) => {
      requireMe(ctx);
      const q = (ctx.url.searchParams.get("q") ?? "").trim();
      if (q.length < 2) return { tracks: [] };
      return { tracks: await searchScTracks(ctx.env, q.slice(0, 100)) };
    },
  ],
  // Verten ber om en innloggingslenke til SoundCloud.
  [
    "POST",
    "/soundcloud/connect",
    async (ctx) => {
      requireHost(ctx);
      const { id } = configured(ctx.env);
      const state = crypto.randomUUID();
      const { verifier, challenge } = await pkcePair();
      await ctx.env.DB.batch([
        ctx.env.DB.prepare("DELETE FROM soundcloud_oauth_states WHERE created_at < ?").bind(Date.now() - STATE_TTL_MS),
        ctx.env.DB.prepare("INSERT INTO soundcloud_oauth_states (state, verifier, created_at) VALUES (?, ?, ?)").bind(state, verifier, Date.now()),
      ]);
      const q = new URLSearchParams({
        client_id: id,
        redirect_uri: redirectUri(ctx.url),
        response_type: "code",
        code_challenge: challenge,
        code_challenge_method: "S256",
        state,
      });
      return { url: `${AUTH}/authorize?${q}` };
    },
  ],
  // SoundCloud sender Fredrik hit etter innloggingen.
  [
    "GET",
    "/soundcloud/callback",
    async (ctx) => {
      const state = ctx.url.searchParams.get("state") ?? "";
      const code = ctx.url.searchParams.get("code");
      const valid = await ctx.env.DB.prepare("DELETE FROM soundcloud_oauth_states WHERE state = ? AND created_at >= ? RETURNING verifier")
        .bind(state, Date.now() - STATE_TTL_MS)
        .first<{ verifier: string }>();
      if (!valid) return page("Lenken er utløpt", "Be om en ny SoundCloud-lenke og prøv igjen.", 400);
      if (!code) return page("Ikke koblet til", "SoundCloud-innloggingen ble avbrutt.", 400);
      const { id, secret } = configured(ctx.env);
      const t = await tokenRequest({
        grant_type: "authorization_code",
        client_id: id,
        client_secret: secret,
        redirect_uri: redirectUri(ctx.url),
        code_verifier: valid.verifier,
        code,
      });
      if (!t.ok || !t.refresh_token) return page("Noe gikk galt", "SoundCloud ga ikke tilgang. Prøv igjen.", 502);
      const meRes = await sc(t.access_token!, "GET", "/me");
      const me = meRes.ok ? ((await meRes.json()) as { urn?: string; username?: string }) : null;
      // Ny konto: glem spillelisten til den forrige. Samme konto: behold den.
      await ctx.env.DB.prepare(
        `INSERT INTO soundcloud_auth (id, refresh_token, access_token, expires_at, soundcloud_user, updated_at) VALUES (1, ?, ?, ?, ?, ?)
         ON CONFLICT(id) DO UPDATE SET refresh_token = excluded.refresh_token, access_token = excluded.access_token,
           expires_at = excluded.expires_at,
           playlist_urn = CASE WHEN soundcloud_user IS excluded.soundcloud_user THEN playlist_urn END,
           playlist_url = CASE WHEN soundcloud_user IS excluded.soundcloud_user THEN playlist_url END,
           soundcloud_user = excluded.soundcloud_user, updated_at = excluded.updated_at`,
      )
        .bind(t.refresh_token, t.access_token, Date.now() + (t.expires_in ?? 3600) * 1000, me?.username ?? null, now())
        .run();
      const sync = await syncSoundCloud(ctx.env);
      const who = me?.username || "SoundCloud-kontoen";
      if (!sync.ok) return page("Koblet til, men…", `${who} er koblet til, men listen kunne ikke oppdateres: ${sync.error}`);
      return page("SoundCloud er koblet til", `${who} er koblet til. ${sync.added} godkjente DJ-sett ble lagt i «${PLAYLIST_TITLE}». Du kan lukke dette vinduet.`);
    },
  ],
  [
    "GET",
    "/soundcloud/status",
    async (ctx) => {
      requireHost(ctx);
      const row = await ctx.env.DB.prepare("SELECT soundcloud_user, playlist_url FROM soundcloud_auth WHERE id = 1").first<{
        soundcloud_user: string | null;
        playlist_url: string | null;
      }>();
      const waiting = await ctx.env.DB.prepare(
        `SELECT COUNT(*) AS n FROM songs WHERE source = 'soundcloud' AND status = 'approved' AND list = '${SC_LIST}' AND playlist_synced IS NULL`,
      ).first<{ n: number }>();
      return {
        configured: !!(ctx.env.SOUNDCLOUD_CLIENT_ID && ctx.env.SOUNDCLOUD_CLIENT_SECRET),
        connected: !!row,
        soundcloud_user: row?.soundcloud_user ?? null,
        playlist_url: row?.playlist_url ?? null,
        waiting: waiting?.n ?? 0,
      };
    },
  ],
  [
    "POST",
    "/soundcloud/sync",
    async (ctx) => {
      requireHost(ctx);
      const fromSoundCloud = await reconcileSoundCloud(ctx.env);
      return { ...(await syncSoundCloud(ctx.env)), fromSoundCloud };
    },
  ],
];
