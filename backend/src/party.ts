// Gjester, svar, låtforslag, meldinger til verten (med vertens svar) og beskjeder fra verten.

import { hostIds, sendPush } from "./push";
import { reconcileIfDue, syncPlaylists } from "./playlists";
import { SC_LIST, getScTrack, playlistUrl, reconcileSoundCloudIfDue, syncSoundCloud } from "./soundcloud";
import { getTrack } from "./spotify";
import { type GuestRow, type Route, HttpError, body, newToken, now, publicGuest, rateLimit, requireHost, requireMe, text } from "./util";

export const LISTS = ["early", "late", "dj"] as const;
export const LIST_NAMES: Record<string, string> = { early: "Early liste", late: "Sen liste", dj: "DJ set" };
const RSVP = ["coming", "declined"];
export const MAX_PENDING_SONGS = 5;

async function newCode(ctx: { env: { DB: D1Database } }): Promise<string> {
  for (let i = 0; i < 50; i++) {
    const n = crypto.getRandomValues(new Uint32Array(1))[0] % 9000 + 1000;
    const code = String(n);
    const taken = await ctx.env.DB.prepare("SELECT 1 FROM guests WHERE code = ?").bind(code).first();
    if (!taken) return code;
  }
  throw new HttpError(500, "Fant ingen ledig kode");
}

function firstName(g: GuestRow) {
  return g.name.split(" ")[0];
}

export const partyRoutes: Route[] = [
  // ---------- innlogging ----------
  [
    "POST",
    "/login",
    async (ctx) => {
      await rateLimit(ctx, "login");
      const b = await body<{ code?: string }>(ctx.req);
      const code = String(b.code ?? "").trim();
      if (!/^\d{4}$/.test(code)) throw new HttpError(400, "Koden har fire sifre");
      const g = await ctx.env.DB.prepare("SELECT * FROM guests WHERE code = ?").bind(code).first<GuestRow>();
      if (!g) throw new HttpError(401, "Feil kode");
      const token = newToken();
      await ctx.env.DB.prepare("INSERT INTO sessions (token, guest_id, created_at) VALUES (?, ?, ?)").bind(token, g.id, now()).run();
      return { token, guest: publicGuest(g) };
    },
  ],
  ["GET", "/me", async (ctx) => ({ guest: publicGuest(requireMe(ctx)) })],
  [
    "POST",
    "/logout",
    async (ctx) => {
      const token = (ctx.req.headers.get("authorization") ?? "").slice(7);
      await ctx.env.DB.prepare("DELETE FROM sessions WHERE token = ?").bind(token).run();
      return { ok: true };
    },
  ],

  // ---------- svar ----------
  [
    "POST",
    "/rsvp",
    async (ctx) => {
      const me = requireMe(ctx);
      const b = await body<{ status?: string; message?: string }>(ctx.req);
      if (!RSVP.includes(b.status ?? "")) throw new HttpError(400, "Ugyldig svar");
      // Den som ikke kommer, må si det til Fredrik med en melding.
      const message = text(b.message, "Melding til Fredrik", 2000, b.status === "declined");
      await ctx.env.DB.prepare("UPDATE guests SET rsvp = ? WHERE id = ?").bind(b.status, me.id).run();
      if (b.status === "declined") {
        await ctx.env.DB.prepare("INSERT INTO messages (guest_id, kind, text, created_at) VALUES (?, 'decline', ?, ?)")
          .bind(me.id, message, now())
          .run();
        ctx.waitUntil(sendPush(ctx.env, await hostIds(ctx.env), { title: `${me.name} kan ikke komme`, body: message }));
      }
      return { guest: publicGuest({ ...me, rsvp: b.status! }) };
    },
  ],

  // ---------- gjesteliste (verten) ----------
  [
    "GET",
    "/guests",
    async (ctx) => {
      requireHost(ctx);
      const r = await ctx.env.DB.prepare("SELECT * FROM guests ORDER BY is_host DESC, name").all<GuestRow>();
      return { guests: r.results.map((g) => publicGuest(g, true)) };
    },
  ],
  [
    "POST",
    "/guests",
    async (ctx) => {
      requireHost(ctx);
      const b = await body<{ name?: string; plus_one?: boolean }>(ctx.req);
      const name = text(b.name, "Navn", 80);
      const code = await newCode(ctx);
      const g = await ctx.env.DB.prepare("INSERT INTO guests (code, name, plus_one, created_at) VALUES (?, ?, ?, ?) RETURNING *")
        .bind(code, name, b.plus_one ? 1 : 0, now())
        .first<GuestRow>();
      return { guest: publicGuest(g!, true) };
    },
  ],
  [
    "DELETE",
    "/guests/:id",
    async (ctx) => {
      const me = requireHost(ctx);
      if (Number(ctx.params.id) === me.id) throw new HttpError(400, "Du kan ikke slette deg selv");
      await ctx.env.DB.prepare("DELETE FROM guests WHERE id = ? AND is_host = 0").bind(Number(ctx.params.id)).run();
      return { ok: true };
    },
  ],

  // ---------- låtforslag ----------
  [
    "GET",
    "/songs",
    async (ctx) => {
      const me = requireMe(ctx);
      // Låter Fredrik har slettet eller flyttet direkte i Spotify skal også bort/flyttes her.
      await Promise.all([reconcileIfDue(ctx.env), reconcileSoundCloudIfDue(ctx.env)]);
      const r = await ctx.env.DB.prepare(
        `SELECT s.*, g.name AS guest_name FROM songs s JOIN guests g ON g.id = s.guest_id
         WHERE s.status = 'approved' OR s.guest_id = ? OR ? = 1 ORDER BY s.created_at`,
      )
        .bind(me.id, me.is_host)
        .all<Record<string, unknown> & { guest_id: number; status: string; list: string | null }>();
      const songs = r.results.map((s) => ({ ...s, mine: s.guest_id === me.id }));
      return {
        lists: Object.fromEntries(LISTS.map((l) => [l, songs.filter((s) => s.status === "approved" && s.list === l)])),
        mine: songs.filter((s) => s.mine),
        pending: me.is_host ? songs.filter((s) => s.status === "pending") : [],
        soundcloud: { playlist_url: await playlistUrl(ctx.env) },
      };
    },
  ],
  [
    "POST",
    "/songs",
    async (ctx) => {
      const me = requireMe(ctx);
      const b = await body<{ spotify_id?: string; soundcloud_urn?: string }>(ctx.req);
      const pending = await ctx.env.DB.prepare("SELECT COUNT(*) AS n FROM songs WHERE guest_id = ? AND status = 'pending'")
        .bind(me.id)
        .first<{ n: number }>();
      if ((pending?.n ?? 0) >= MAX_PENDING_SONGS) throw new HttpError(400, `Du har ${MAX_PENDING_SONGS} forslag som venter på Fredrik`);
      // DJ-sett kommer fra SoundCloud, alt annet fra Spotify. For SoundCloud lagres sporets URN i spotify_id.
      const fromSc = b.soundcloud_urn !== undefined;
      const t = fromSc
        ? await getScTrack(ctx.env, String(b.soundcloud_urn ?? "")).then((x) => ({ id: x.soundcloud_urn, ...x }))
        : await getTrack(ctx.env, String(b.spotify_id ?? "")).then((x) => ({ id: x.spotify_id, ...x }));
      const dup = await ctx.env.DB.prepare("SELECT status FROM songs WHERE spotify_id = ? AND status != 'rejected'").bind(t.id).first();
      if (dup) throw new HttpError(409, fromSc ? "Det settet er allerede foreslått" : "Den låten er allerede foreslått");
      const song = await ctx.env.DB.prepare(
        "INSERT INTO songs (guest_id, spotify_id, title, artist, image_url, source, url, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?) RETURNING *",
      )
        .bind(me.id, t.id, t.title, t.artist, t.image_url, fromSc ? "soundcloud" : "spotify", t.url, now())
        .first();
      ctx.waitUntil(
        sendPush(
          ctx.env,
          await hostIds(ctx.env),
          { title: fromSc ? "Nytt DJ-sett" : "Nytt låtforslag", body: `${firstName(me)}: ${t.title} – ${t.artist}` },
          { data: { tab: "approve" } },
        ),
      );
      return { song };
    },
  ],
  [
    "POST",
    "/songs/:id/decision",
    async (ctx) => {
      requireHost(ctx);
      const b = await body<{ list?: string | null }>(ctx.req);
      const list = b.list ?? null;
      if (list !== null && !LISTS.includes(list as (typeof LISTS)[number])) throw new HttpError(400, "Ugyldig liste");
      const before = await ctx.env.DB.prepare("SELECT source FROM songs WHERE id = ?").bind(Number(ctx.params.id)).first<{ source: string }>();
      if (!before) throw new HttpError(404, "Fant ikke forslaget");
      const fromSc = before.source === "soundcloud";
      if (fromSc && list !== null && list !== SC_LIST) throw new HttpError(400, "DJ-sett fra SoundCloud kan bare legges i DJ set");
      const song = await ctx.env.DB.prepare("UPDATE songs SET status = ?, list = ?, decided_at = ? WHERE id = ? RETURNING *")
        .bind(list ? "approved" : "rejected", list, now(), Number(ctx.params.id))
        .first<{ guest_id: number; title: string }>();
      if (!song) throw new HttpError(404, "Fant ikke forslaget");
      if (list) {
        ctx.waitUntil(sendPush(ctx.env, [song.guest_id], { title: "Låten din er med!", body: `${song.title} er lagt i ${LIST_NAMES[list]}.` }));
      }
      // Legg låten i (eller ta den ut av) Fredriks Spotify- eller SoundCloud-liste. Feiler det, står den
      // fortsatt som godkjent og prøves igjen ved neste godkjenning eller /spotify/sync (/soundcloud/sync).
      if (fromSc) return { song, soundcloud: await syncSoundCloud(ctx.env) };
      const spotify = await syncPlaylists(ctx.env);
      return { song, spotify };
    },
  ],

  // ---------- meldinger til verten ----------
  [
    "POST",
    "/messages",
    async (ctx) => {
      const me = requireMe(ctx);
      const b = await body<{ text?: string }>(ctx.req);
      const t = text(b.text, "Melding");
      const m = await ctx.env.DB.prepare("INSERT INTO messages (guest_id, kind, text, created_at) VALUES (?, 'message', ?, ?) RETURNING *")
        .bind(me.id, t, now())
        .first();
      ctx.waitUntil(sendPush(ctx.env, await hostIds(ctx.env), { title: `Melding fra ${me.name}`, body: t }, { data: { tab: "inbox" } }));
      return { message: m };
    },
  ],
  [
    "GET",
    "/messages",
    async (ctx) => {
      const me = requireMe(ctx);
      const r = await ctx.env.DB.prepare(
        `SELECT m.*, g.name AS guest_name FROM messages m JOIN guests g ON g.id = m.guest_id
         WHERE ? = 1 OR m.guest_id = ? ORDER BY m.created_at DESC LIMIT 200`,
      )
        .bind(me.is_host, me.id)
        .all();
      return { messages: r.results };
    },
  ],
  [
    "POST",
    "/messages/:id/read",
    async (ctx) => {
      requireHost(ctx);
      await ctx.env.DB.prepare("UPDATE messages SET is_read = 1 WHERE id = ?").bind(Number(ctx.params.id)).run();
      return { ok: true };
    },
  ],

  [
    "POST",
    "/messages/:id/reply",
    async (ctx) => {
      requireHost(ctx);
      const b = await body<{ text?: string }>(ctx.req);
      const reply = text(b.text, "Svar", 2000);
      const m = await ctx.env.DB.prepare(
        "UPDATE messages SET reply = ?, replied_at = ?, reply_read = 0, is_read = 1 WHERE id = ? RETURNING *",
      )
        .bind(reply, now(), Number(ctx.params.id))
        .first<{ guest_id: number }>();
      if (!m) throw new HttpError(404, "Fant ikke meldingen");
      ctx.waitUntil(sendPush(ctx.env, [m.guest_id], { title: "Svar fra Fredrik", body: reply }, { data: { tab: "messages" } }));
      return { message: m };
    },
  ],
  [
    "POST",
    "/messages/replies/seen",
    async (ctx) => {
      const me = requireMe(ctx);
      await ctx.env.DB.prepare("UPDATE messages SET reply_read = 1 WHERE guest_id = ? AND reply IS NOT NULL").bind(me.id).run();
      return { ok: true };
    },
  ],

  // ---------- beskjeder fra verten ----------
  [
    "GET",
    "/broadcasts",
    async (ctx) => {
      requireMe(ctx);
      const r = await ctx.env.DB.prepare("SELECT * FROM broadcasts ORDER BY created_at DESC LIMIT 50").all();
      return { broadcasts: r.results };
    },
  ],
  [
    "POST",
    "/broadcasts",
    async (ctx) => {
      requireHost(ctx);
      const b = await body<{ title?: string; body?: string; important?: boolean }>(ctx.req);
      const title = text(b.title, "Tittel", 80, false) || "Fra Fredrik";
      const msg = text(b.body, "Beskjed", 500);
      const row = await ctx.env.DB.prepare("INSERT INTO broadcasts (title, body, important, created_at) VALUES (?, ?, ?, ?) RETURNING *")
        .bind(title, msg, b.important ? 1 : 0, now())
        .first();
      ctx.waitUntil(sendPush(ctx.env, null, { title, body: msg }, { important: !!b.important }));
      return { broadcast: row };
    },
  ],
];
