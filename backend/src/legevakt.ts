import { guestBlodprove } from "./blodprove";
import { hostIds, sendPush } from "./push";
import { type Ctx, type Env, type GuestRow, type Route, HttpError, body, now, photoUrl, requireHost, requireMe } from "./util";

/**
 * Legevakten søndag morgen (golf-repair). Kl. 09:00 25. april 2027 får de som har sagt ja
 * varselet «Legevakten er åpen». De melder dagsformen fra 1 til 10, og akuttlisten sorteres
 * med de dårligste øverst.
 *
 * Tilgang: bare de som har sagt ja, og bare etter at legevakten har åpnet. Verten ser listen
 * hele tiden og kan melde dagsformen når som helst, så han kan teste før søndagen.
 * Varselet går fra cron-jobben (scheduled i index.ts), én gang. Testvarselet går bare til verten.
 */

export const LEGEVAKT_ALERT = { title: "Legevakten er åpen 🚑", body: "God morgen! Hvordan er formen? Meld deg på akuttlisten." };

type LegevaktRow = { opens_at: string; notified_at: string | null };
type Patient = { id: number; name: string; photo_url: string | null; score: number | null; updated_at: string | null };

async function legevaktRow(env: Env): Promise<LegevaktRow> {
  return (await env.DB.prepare("SELECT opens_at, notified_at FROM golf_legevakt WHERE id = 1").first<LegevaktRow>())!;
}

const isOpen = (r: LegevaktRow) => Date.parse(r.opens_at) <= Date.now();

async function isAccepted(ctx: Ctx, guestId: number): Promise<boolean> {
  const s = await ctx.env.DB.prepare("SELECT status FROM golf_invites WHERE guest_id = ?").bind(guestId).first<string>("status");
  return s === "accepted";
}

/**
 * Akuttlisten: alle som har sagt ja, pluss verten hvis han har meldt seg. Lavest dagsform øverst;
 * ved likt tall står den som meldte først øverst. De som ikke har meldt ennå, kommer nederst.
 */
async function patients(env: Env): Promise<Patient[]> {
  const r = await env.DB.prepare(
    `SELECT g.id, g.name, g.photo_key, c.score, c.updated_at FROM guests g
     LEFT JOIN golf_invites i ON i.guest_id = g.id
     LEFT JOIN golf_condition c ON c.guest_id = g.id
     WHERE i.status = 'accepted' OR (g.is_host = 1 AND c.score IS NOT NULL)
     ORDER BY c.score IS NULL, c.score, c.updated_at, g.name`,
  ).all<{ id: number; name: string; photo_key: string | null; score: number | null; updated_at: string | null }>();
  return r.results.map((p) => ({ id: p.id, name: p.name, photo_url: photoUrl(p.photo_key), score: p.score, updated_at: p.updated_at }));
}

async function view(env: Env, me: GuestRow, row: LegevaktRow) {
  const list = await patients(env);
  return {
    opens_at: row.opens_at,
    open: isOpen(row),
    my_score: list.find((p) => p.id === me.id)?.score ?? null,
    patients: list,
    blodprove: await guestBlodprove(env, me),
  };
}

/** Til Golf-fanen for en som har sagt ja: null til legevakten åpner, så ingenting røper overraskelsen. */
export async function guestLegevakt(ctx: Ctx, me: GuestRow) {
  const row = await legevaktRow(ctx.env);
  return isOpen(row) ? view(ctx.env, me, row) : null;
}

/** Til vertens Golf-repair-side: alltid, med når varselet ble sendt. */
export async function hostLegevakt(ctx: Ctx) {
  const me = requireHost(ctx);
  const row = await legevaktRow(ctx.env);
  return { ...(await view(ctx.env, me, row)), notified_at: row.notified_at };
}

/**
 * Kjøres av cron-jobben. Sender «Legevakten er åpen» én gang, når tiden er inne, til alle som
 * har sagt ja og til verten. Raden låses i samme setning som den sjekkes, så to kjøringer
 * samtidig ikke gir to varsler.
 */
export async function openLegevakt(env: Env): Promise<number> {
  const ts = now();
  const r = await env.DB.prepare("UPDATE golf_legevakt SET notified_at = ?1 WHERE id = 1 AND notified_at IS NULL AND opens_at <= ?1")
    .bind(ts)
    .run();
  if (!r.meta.changes) return 0;
  const accepted = await env.DB.prepare("SELECT guest_id FROM golf_invites WHERE status = 'accepted'").all<{ guest_id: number }>();
  const ids = [...new Set([...accepted.results.map((x) => x.guest_id), ...(await hostIds(env))])];
  await sendPush(env, ids, LEGEVAKT_ALERT, { data: { tab: "golf" } });
  return ids.length;
}

export const legevaktRoutes: Route[] = [
  [
    "POST",
    "/golf/legevakt",
    async (ctx) => {
      // Meld dagsformen. Gjester: bare de som har sagt ja, og bare når legevakten er åpen.
      const me = requireMe(ctx);
      const row = await legevaktRow(ctx.env);
      if (!me.is_host) {
        if (!(await isAccepted(ctx, me.id))) throw new HttpError(404, "Fant ikke siden");
        if (!isOpen(row)) throw new HttpError(409, "Legevakten er ikke åpen ennå");
      }
      const b = await body<{ score?: unknown }>(ctx.req);
      const score = b.score;
      if (typeof score !== "number" || !Number.isInteger(score) || score < 1 || score > 10) {
        throw new HttpError(400, "Velg et tall fra 1 til 10");
      }
      await ctx.env.DB.prepare(
        `INSERT INTO golf_condition (guest_id, score, updated_at) VALUES (?1, ?2, ?3)
         ON CONFLICT (guest_id) DO UPDATE SET score = ?2, updated_at = ?3`,
      )
        .bind(me.id, score, now())
        .run();
      return { legevakt: await view(ctx.env, me, row) };
    },
  ],
  [
    "POST",
    "/golf/admin/legevakt/test",
    async (ctx) => {
      // Testvarsel til verten alene, så han kan prøve varselet uten at gjestene får noe.
      requireHost(ctx);
      ctx.waitUntil(sendPush(ctx.env, await hostIds(ctx.env), LEGEVAKT_ALERT, { data: { tab: "golf_admin" } }));
      return { ok: true };
    },
  ],
];
