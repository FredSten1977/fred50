// Gjester, svar, låtforslag, meldinger til verten (med vertens svar) og beskjeder fra verten.

import { hostIds, sendPush } from "./push";
import { reconcileIfDue, syncPlaylists } from "./playlists";
import { deleteUnused } from "./minnebok";
import { mediaRef } from "./social";
import { getTrack } from "./spotify";
import { type Ctx, type GuestRow, type Route, HttpError, body, newToken, now, publicGuest, rateLimit, requireHost, requireMe, text } from "./util";

export const LISTS = ["early", "late", "dj"] as const;
export const LIST_NAMES: Record<string, string> = { early: "Early liste", late: "Sen liste", dj: "DJ set" };
const RSVP = ["coming", "declined"];
export const MAX_PENDING_SONGS = 5;
/** Plass til 2–3 setninger om hver gjest. */
export const MAX_BIO = 500;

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

  // ---------- profilbilde ----------
  // Gjesten laster først opp bildet med POST /media, og setter det så som sitt profilbilde.
  // Det gamle bildet slettes fra R2. Bildet vises i gjestelisten og ved navnet i Wall og Minner.
  [
    "POST",
    "/me/photo",
    async (ctx) => {
      const me = requireMe(ctx);
      const b = await body<{ media_key?: string }>(ctx.req);
      return { guest: publicGuest(await setPhoto(ctx, me, b.media_key)) };
    },
  ],
  ["DELETE", "/me/photo", async (ctx) => ({ guest: publicGuest(await clearPhoto(ctx, requireMe(ctx))) })],
  // Verten kan sette eller fjerne profilbildet for en gjest som ikke har gjort det selv.
  [
    "POST",
    "/guests/:id/photo",
    async (ctx) => {
      requireHost(ctx);
      const g = await guestById(ctx, ctx.params.id);
      const b = await body<{ media_key?: string }>(ctx.req);
      return { guest: publicGuest(await setPhoto(ctx, g, b.media_key), true) };
    },
  ],
  [
    "DELETE",
    "/guests/:id/photo",
    async (ctx) => {
      requireHost(ctx);
      return { guest: publicGuest(await clearPhoto(ctx, await guestById(ctx, ctx.params.id)), true) };
    },
  ],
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

  // ---------- gjestelisten (alle gjester) ----------
  // Alle innloggede ser hvem som er invitert, med vertens beskrivelse av hver gjest.
  // Gjester som har meldt seg av vises ikke, og kodene sendes aldri med.
  [
    "GET",
    "/guestlist",
    async (ctx) => {
      requireMe(ctx);
      const r = await ctx.env.DB.prepare("SELECT * FROM guests WHERE rsvp != 'declined' ORDER BY is_host DESC, name").all<GuestRow>();
      return { guests: r.results.map((g) => publicGuest(g)) };
    },
  ],
  [
    "POST",
    "/guests/:id/bio",
    async (ctx) => {
      requireHost(ctx);
      const b = await body<{ bio?: string }>(ctx.req);
      const bio = text(b.bio, "Beskrivelse", MAX_BIO, false);
      const g = await ctx.env.DB.prepare("UPDATE guests SET bio = ? WHERE id = ? RETURNING *").bind(bio, Number(ctx.params.id)).first<GuestRow>();
      if (!g) throw new HttpError(404, "Fant ikke gjesten");
      return { guest: publicGuest(g, true) };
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
  // Verten kan rette navnet på en gjest. Innlogging bruker koden, så den virker som før,
  // og alle lister henter navnet fra guests, så det nye navnet vises overalt med en gang.
  [
    "POST",
    "/guests/:id/name",
    async (ctx) => {
      requireHost(ctx);
      const b = await body<{ name?: string }>(ctx.req);
      const name = text(b.name, "Navn", 80);
      const g = await ctx.env.DB.prepare("UPDATE guests SET name = ? WHERE id = ? RETURNING *").bind(name, Number(ctx.params.id)).first<GuestRow>();
      if (!g) throw new HttpError(404, "Fant ikke gjesten");
      return { guest: publicGuest(g, true) };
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
      await reconcileIfDue(ctx.env);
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
      };
    },
  ],
  [
    "POST",
    "/songs",
    async (ctx) => {
      const me = requireMe(ctx);
      const b = await body<{ spotify_id?: string }>(ctx.req);
      const pending = await ctx.env.DB.prepare("SELECT COUNT(*) AS n FROM songs WHERE guest_id = ? AND status = 'pending'")
        .bind(me.id)
        .first<{ n: number }>();
      if ((pending?.n ?? 0) >= MAX_PENDING_SONGS) throw new HttpError(400, `Du har ${MAX_PENDING_SONGS} forslag som venter på Fredrik`);
      const t = await getTrack(ctx.env, String(b.spotify_id ?? ""));
      const dup = await ctx.env.DB.prepare("SELECT status FROM songs WHERE spotify_id = ? AND status != 'rejected'").bind(t.spotify_id).first();
      if (dup) throw new HttpError(409, "Den låten er allerede foreslått");
      const song = await ctx.env.DB.prepare(
        "INSERT INTO songs (guest_id, spotify_id, title, artist, image_url, created_at) VALUES (?, ?, ?, ?, ?, ?) RETURNING *",
      )
        .bind(me.id, t.spotify_id, t.title, t.artist, t.image_url, now())
        .first();
      ctx.waitUntil(
        sendPush(ctx.env, await hostIds(ctx.env), { title: "Nytt låtforslag", body: `${firstName(me)}: ${t.title} – ${t.artist}` }, { data: { tab: "approve" } }),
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
      const song = await ctx.env.DB.prepare("UPDATE songs SET status = ?, list = ?, decided_at = ? WHERE id = ? RETURNING *")
        .bind(list ? "approved" : "rejected", list, now(), Number(ctx.params.id))
        .first<{ guest_id: number; title: string }>();
      if (!song) throw new HttpError(404, "Fant ikke forslaget");
      if (list) {
        ctx.waitUntil(sendPush(ctx.env, [song.guest_id], { title: "Låten din er med!", body: `${song.title} er lagt i ${LIST_NAMES[list]}.` }));
      }
      // Legg låten i (eller ta den ut av) Fredriks Spotify-liste. Feiler det, står den
      // fortsatt som godkjent og prøves igjen ved neste godkjenning eller /spotify/sync.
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

async function guestById(ctx: Ctx, id: string | undefined): Promise<GuestRow> {
  const g = await ctx.env.DB.prepare("SELECT * FROM guests WHERE id = ?").bind(Number(id)).first<GuestRow>();
  if (!g) throw new HttpError(404, "Fant ikke gjesten");
  return g;
}

/** Setter et bilde lastet opp med POST /media som gjestens profilbilde, og sletter det gamle fra R2. */
async function setPhoto(ctx: Ctx, guest: GuestRow, mediaKey: unknown): Promise<GuestRow> {
  const media = await mediaRef(ctx, mediaKey);
  if (!media) throw new HttpError(400, "Velg et bilde");
  if (media.kind !== "image") throw new HttpError(400, "Profilbildet må være et bilde, ikke video");
  if (media.key === guest.photo_key) return guest;
  // Samme fil kan ikke være både profilbilde og innlegg/minne (den slettes sammen med dem).
  const used = await ctx.env.DB.prepare(
    `SELECT 1 FROM posts WHERE media_key = ? UNION ALL SELECT 1 FROM memories WHERE media_key = ?
     UNION ALL SELECT 1 FROM guests WHERE photo_key = ? LIMIT 1`,
  )
    .bind(media.key, media.key, media.key)
    .first();
  if (used) throw new HttpError(400, "Bildet er allerede i bruk. Last det opp på nytt.");
  const g = await ctx.env.DB.prepare("UPDATE guests SET photo_key = ? WHERE id = ? RETURNING *").bind(media.key, guest.id).first<GuestRow>();
  if (guest.photo_key) await deleteUnused(ctx, [guest.photo_key]);
  return g!;
}

async function clearPhoto(ctx: Ctx, guest: GuestRow): Promise<GuestRow> {
  const g = await ctx.env.DB.prepare("UPDATE guests SET photo_key = NULL WHERE id = ? RETURNING *").bind(guest.id).first<GuestRow>();
  if (guest.photo_key) await deleteUnused(ctx, [guest.photo_key]);
  return g!;
}
