// Legger godkjente låter inn i Fredriks Spotify-spillelister.
//
// Å endre en spilleliste krever Fredriks egen Spotify-innlogging (OAuth med
// playlist-modify-scopes), ikke bare app-nøkkelen som søket bruker. Verten kobler
// til én gang (POST /spotify/connect gir en lenke), og backenden lagrer et
// refresh token i D1. Tokenet forlater aldri backenden, så gjestene (og appen)
// kan bare lytte til listene, aldri endre dem.

import { type Env, type Route, HttpError, now, requireHost } from "./util";

/** Spillelistene, eid av Fredrik. Listene skal ikke være samarbeidslister. */
export const PLAYLISTS: Record<string, { id: string; name: string }> = {
  early: { id: "6XAdE8Ar93M129mgEzJfVp", name: "Fred50 Rolig" },
  late: { id: "5Ejcjv1g4rhinejXI1grNs", name: "Fred50 fest" },
  dj: { id: "7bseuB2jDFZwudh2sJ1g0r", name: "Fred50 set" },
};

const SCOPES = "playlist-modify-public playlist-modify-private playlist-read-private";
const STATE_TTL_MS = 10 * 60_000;
const API = "https://api.spotify.com/v1";

interface AuthRow {
  refresh_token: string;
  access_token: string | null;
  expires_at: number | null;
  spotify_user: string | null;
}

function basicAuth(env: Env) {
  if (!env.SPOTIFY_CLIENT_ID || !env.SPOTIFY_CLIENT_SECRET) throw new HttpError(503, "Spotify er ikke satt opp ennå");
  return `Basic ${btoa(`${env.SPOTIFY_CLIENT_ID}:${env.SPOTIFY_CLIENT_SECRET}`)}`;
}

async function tokenRequest(env: Env, params: Record<string, string>) {
  const res = await fetch("https://accounts.spotify.com/api/token", {
    method: "POST",
    headers: { authorization: basicAuth(env), "content-type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams(params).toString(),
  });
  const j = (await res.json().catch(() => ({}))) as { access_token?: string; refresh_token?: string; expires_in?: number; error?: string };
  return { ok: res.ok && !!j.access_token, ...j };
}

export function redirectUri(url: URL) {
  return `${url.origin}/spotify/callback`;
}

/** Fredriks access token (fornyes automatisk). Kaster 409 hvis Spotify ikke er koblet til. */
async function userToken(env: Env): Promise<string> {
  const row = await env.DB.prepare("SELECT * FROM spotify_auth WHERE id = 1").first<AuthRow>();
  if (!row) throw new HttpError(409, "Spotify er ikke koblet til ennå");
  if (row.access_token && (row.expires_at ?? 0) > Date.now() + 60_000) return row.access_token;
  const t = await tokenRequest(env, { grant_type: "refresh_token", refresh_token: row.refresh_token });
  if (!t.ok) {
    if (t.error === "invalid_grant") {
      await env.DB.prepare("DELETE FROM spotify_auth WHERE id = 1").run();
      throw new HttpError(409, "Spotify-tilkoblingen er utløpt. Koble til på nytt.");
    }
    throw new HttpError(502, "Fikk ikke kontakt med Spotify");
  }
  await env.DB.prepare("UPDATE spotify_auth SET access_token = ?, expires_at = ?, refresh_token = ?, updated_at = ? WHERE id = 1")
    .bind(t.access_token, Date.now() + (t.expires_in ?? 3600) * 1000, t.refresh_token ?? row.refresh_token, now())
    .run();
  return t.access_token!;
}

async function spotify(token: string, method: string, path: string, body?: unknown) {
  const res = await fetch(`${API}${path}`, {
    method,
    headers: { authorization: `Bearer ${token}`, ...(body ? { "content-type": "application/json" } : {}) },
    body: body ? JSON.stringify(body) : undefined,
  });
  if (!res.ok) {
    const detail = await res.text().catch(() => "");
    console.error(`Spotify ${method} ${path} ${res.status} ${detail}`);
    if (res.status === 401 || res.status === 403) throw new HttpError(502, "Spotify nektet endringen. Sjekk at Fredrik eier listene, og koble til på nytt.");
    throw new HttpError(502, "Spotify-listen kunne ikke oppdateres");
  }
  return res;
}

export interface SyncResult {
  ok: boolean;
  added: number;
  removed: number;
  error?: string;
}

/**
 * Får Spotify-listene i takt med databasen: godkjente låter legges i riktig liste,
 * låter som er flyttet tas ut av den gamle, og avviste låter tas ut.
 * Låter som feiler prøves igjen neste gang.
 */
export async function syncPlaylists(env: Env): Promise<SyncResult> {
  const r = await env.DB.prepare(
    `SELECT id, spotify_id, list, playlist_synced FROM songs
     WHERE source = 'spotify' AND (
           (status = 'approved' AND (playlist_synced IS NULL OR playlist_synced != list))
        OR (status != 'approved' AND playlist_synced IS NOT NULL))
     ORDER BY decided_at, id`,
  ).all<{ id: number; spotify_id: string; list: string | null; playlist_synced: string | null }>();
  const out: SyncResult = { ok: true, added: 0, removed: 0 };
  if (r.results.length === 0) return out;
  try {
    const token = await userToken(env);
    for (const s of r.results) {
      const uri = `spotify:track:${s.spotify_id}`;
      const old = s.playlist_synced ? PLAYLISTS[s.playlist_synced] : undefined;
      if (old) {
        await spotify(token, "DELETE", `/playlists/${old.id}/items`, { items: [{ uri }] });
        out.removed++;
      }
      const target = s.list ? PLAYLISTS[s.list] : undefined;
      if (target) {
        await spotify(token, "POST", `/playlists/${target.id}/items`, { uris: [uri] });
        out.added++;
      }
      await env.DB.prepare("UPDATE songs SET playlist_synced = ? WHERE id = ?").bind(target ? s.list : null, s.id).run();
    }
  } catch (e) {
    if (!(e instanceof HttpError)) throw e;
    out.ok = false;
    out.error = e.message;
  }
  return out;
}

/** Låt-ID-ene som faktisk ligger i en Spotify-liste nå, eller null hvis listen ikke kunne leses. */
async function playlistTrackIds(token: string, playlistId: string): Promise<Set<string> | null> {
  const ids = new Set<string>();
  let next: string | null = `${API}/playlists/${playlistId}/items?limit=50`;
  for (let pages = 0; next && pages < 40; pages++) {
    const res = await fetch(next, { headers: { authorization: `Bearer ${token}` } });
    if (!res.ok) {
      console.error(`Spotify GET playlist ${playlistId} ${res.status}`);
      return null;
    }
    const j = (await res.json().catch(() => null)) as {
      items?: { item?: { id?: string | null } | null; track?: { id?: string | null } | null }[];
      next?: string | null;
    } | null;
    // Uten en items-liste vet vi ikke hva som ligger der, og da sletter vi ingenting.
    if (!j || !Array.isArray(j.items)) return null;
    for (const it of j.items) {
      const id = (it.item ?? it.track)?.id;
      if (id) ids.add(id);
    }
    next = j.next ?? null;
  }
  return next ? null : ids;
}

export interface ReconcileResult {
  ok: boolean;
  removed: number;
  moved: number;
  error?: string;
}

/**
 * Speiler endringer Fredrik gjør direkte i Spotify tilbake til appen:
 * en låt han har slettet fra listen forsvinner fra listen i appen (status «removed»),
 * og en låt han har flyttet til en av de andre Fred50-listene flyttes også i appen.
 * Bare låter backenden selv har lagt inn (playlist_synced = list) vurderes, og en liste
 * som ikke kan leses hoppes over, så en feil hos Spotify aldri tømmer listene.
 */
export async function reconcilePlaylists(env: Env): Promise<ReconcileResult> {
  const out: ReconcileResult = { ok: true, removed: 0, moved: 0 };
  // Hent radene før listene, så en låt som legges inn mens vi leser ikke feilaktig fjernes.
  const r = await env.DB.prepare(
    "SELECT id, spotify_id, list FROM songs WHERE source = 'spotify' AND status = 'approved' AND list IS NOT NULL AND playlist_synced = list",
  ).all<{ id: number; spotify_id: string; list: string }>();
  if (r.results.length === 0) return out;
  try {
    const token = await userToken(env);
    const entries = await Promise.all(Object.entries(PLAYLISTS).map(async ([list, p]) => [list, await playlistTrackIds(token, p.id)] as const));
    const contents = Object.fromEntries(entries) as Record<string, Set<string> | null>;
    if (entries.some(([, ids]) => ids === null)) out.ok = false;
    for (const s of r.results) {
      const here = contents[s.list];
      if (!here || here.has(s.spotify_id)) continue;
      // Ligger den i en annen Fred50-liste, har Fredrik flyttet den.
      const other = entries.find(([list, ids]) => list !== s.list && ids?.has(s.spotify_id));
      if (other) {
        await env.DB.prepare("UPDATE songs SET list = ?, playlist_synced = ? WHERE id = ? AND status = 'approved' AND playlist_synced = ?")
          .bind(other[0], other[0], s.id, s.list)
          .run();
        out.moved++;
      } else if (entries.every(([, ids]) => ids !== null)) {
        await env.DB.prepare("UPDATE songs SET status = 'removed', playlist_synced = NULL, decided_at = ? WHERE id = ? AND status = 'approved' AND playlist_synced = ?")
          .bind(now(), s.id, s.list)
          .run();
        out.removed++;
      }
    }
  } catch (e) {
    if (!(e instanceof HttpError)) throw e;
    out.ok = false;
    out.error = e.message;
  }
  if (!out.ok && !out.error) out.error = "En av Spotify-listene kunne ikke leses";
  return out;
}

const RECONCILE_EVERY_MS = 30_000;
let lastReconcile = 0;

/** Som reconcilePlaylists, men høyst hvert 30. sekund og uten å kaste feil (brukes når låtlistene lastes). */
export async function reconcileIfDue(env: Env): Promise<void> {
  if (Date.now() - lastReconcile < RECONCILE_EVERY_MS) return;
  lastReconcile = Date.now();
  try {
    await reconcilePlaylists(env);
  } catch (e) {
    console.error("Synk fra Spotify feilet", e);
  }
}

/** Bare for tester. */
export function resetReconcileThrottle() {
  lastReconcile = 0;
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

export const playlistRoutes: Route[] = [
  // Verten ber om en innloggingslenke til Spotify.
  [
    "POST",
    "/spotify/connect",
    async (ctx) => {
      requireHost(ctx);
      if (!ctx.env.SPOTIFY_CLIENT_ID || !ctx.env.SPOTIFY_CLIENT_SECRET) throw new HttpError(503, "Spotify er ikke satt opp ennå");
      const state = crypto.randomUUID();
      await ctx.env.DB.batch([
        ctx.env.DB.prepare("DELETE FROM spotify_oauth_states WHERE created_at < ?").bind(Date.now() - STATE_TTL_MS),
        ctx.env.DB.prepare("INSERT INTO spotify_oauth_states (state, created_at) VALUES (?, ?)").bind(state, Date.now()),
      ]);
      const q = new URLSearchParams({
        client_id: ctx.env.SPOTIFY_CLIENT_ID,
        response_type: "code",
        redirect_uri: redirectUri(ctx.url),
        scope: SCOPES,
        state,
        show_dialog: "true",
      });
      return { url: `https://accounts.spotify.com/authorize?${q}` };
    },
  ],
  // Spotify sender Fredrik hit etter innloggingen.
  [
    "GET",
    "/spotify/callback",
    async (ctx) => {
      const state = ctx.url.searchParams.get("state") ?? "";
      const code = ctx.url.searchParams.get("code");
      const valid = await ctx.env.DB.prepare("DELETE FROM spotify_oauth_states WHERE state = ? AND created_at >= ? RETURNING state")
        .bind(state, Date.now() - STATE_TTL_MS)
        .first();
      if (!valid) return page("Lenken er utløpt", "Be om en ny Spotify-lenke og prøv igjen.", 400);
      if (!code) return page("Ikke koblet til", "Spotify-innloggingen ble avbrutt.", 400);
      const t = await tokenRequest(ctx.env, { grant_type: "authorization_code", code, redirect_uri: redirectUri(ctx.url) });
      if (!t.ok || !t.refresh_token) return page("Noe gikk galt", "Spotify ga ikke tilgang. Prøv igjen.", 502);
      const meRes = await fetch(`${API}/me`, { headers: { authorization: `Bearer ${t.access_token}` } });
      const me = meRes.ok ? ((await meRes.json()) as { id: string; display_name?: string }) : null;
      await ctx.env.DB.prepare(
        `INSERT INTO spotify_auth (id, refresh_token, access_token, expires_at, spotify_user, updated_at) VALUES (1, ?, ?, ?, ?, ?)
         ON CONFLICT(id) DO UPDATE SET refresh_token = excluded.refresh_token, access_token = excluded.access_token,
           expires_at = excluded.expires_at, spotify_user = excluded.spotify_user, updated_at = excluded.updated_at`,
      )
        .bind(t.refresh_token, t.access_token, Date.now() + (t.expires_in ?? 3600) * 1000, me?.id ?? null, now())
        .run();
      const sync = await syncPlaylists(ctx.env);
      const who = me?.display_name || me?.id || "Spotify-kontoen";
      if (!sync.ok) return page("Koblet til, men…", `${who} er koblet til, men listene kunne ikke oppdateres: ${sync.error}`);
      return page("Spotify er koblet til", `${who} er koblet til. ${sync.added} godkjente låter ble lagt i spillelistene. Du kan lukke dette vinduet.`);
    },
  ],
  // Status for verten: tilkoblet konto, og at listene er Fredriks og ikke samarbeidslister.
  [
    "GET",
    "/spotify/status",
    async (ctx) => {
      requireHost(ctx);
      const row = await ctx.env.DB.prepare("SELECT spotify_user FROM spotify_auth WHERE id = 1").first<{ spotify_user: string | null }>();
      const waiting = await ctx.env.DB.prepare(
        "SELECT COUNT(*) AS n FROM songs WHERE source = 'spotify' AND status = 'approved' AND (playlist_synced IS NULL OR playlist_synced != list)",
      ).first<{ n: number }>();
      const out: Record<string, unknown> = { connected: !!row, spotify_user: row?.spotify_user ?? null, waiting: waiting?.n ?? 0 };
      if (row) {
        const token = await userToken(ctx.env);
        out.playlists = await Promise.all(
          Object.entries(PLAYLISTS).map(async ([list, p]) => {
            const res = await fetch(`${API}/playlists/${p.id}?fields=name,public,collaborative,owner(id)`, { headers: { authorization: `Bearer ${token}` } });
            if (!res.ok) return { list, id: p.id, error: res.status };
            const j = (await res.json()) as { name: string; public: boolean | null; collaborative: boolean; owner: { id: string } };
            return { list, id: p.id, name: j.name, public: j.public, collaborative: j.collaborative, owned: j.owner.id === row.spotify_user };
          }),
        );
      }
      return out;
    },
  ],
  // Hent endringer Fredrik har gjort i Spotify, og prøv igjen for låter som ikke kom inn
  // (f.eks. godkjent før Spotify ble koblet til).
  [
    "POST",
    "/spotify/sync",
    async (ctx) => {
      requireHost(ctx);
      const fromSpotify = await reconcilePlaylists(ctx.env);
      return { ...(await syncPlaylists(ctx.env)), fromSpotify };
    },
  ],
];
