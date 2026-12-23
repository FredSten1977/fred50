// «Hold en tale»: gjester melder seg på, toastmaster godkjenner, setter opp
// kjøreplanen og styrer talene på festkvelden.
//
// Hvem som skal tale, er en overraskelse. Gjestene ser bare sin egen påmelding
// og hvem som taler akkurat nå. Verten (Fredrik) ser navn og antall, men ikke
// hva gjestene har skrevet til toastmaster. Toastmaster ser alt. Finnes ingen
// toastmaster, styrer verten talene selv. Verten får også varsel når noen
// melder seg på, og ser hvem som venter på toastmaster.

import { hostIds, sendPush } from "./push";
import { type Ctx, type Env, type GuestRow, type Route, HttpError, body, now, requireHost, requireMe, text } from "./util";

export const PARTS = ["starter", "main", "dessert", "late"] as const;
export const PART_NAMES: Record<string, string> = { starter: "forretten", main: "hovedretten", dessert: "desserten", late: "senere på kvelden" };
export const MINUTES = [2, 3, 5] as const;

interface SpeechRow {
  id: number;
  guest_id: number;
  speaker_name: string;
  co_speakers: string;
  relation: string;
  minutes: number;
  av_needs: number | null;
  av_details: string;
  part: string;
  note: string;
  status: string;
  reply: string;
  position: number | null;
  started_at: string | null;
  ended_at: string | null;
  created_at: string;
  decided_at: string | null;
}

/** Lyd/video som JSON: null = ikke oppgitt. */
const av = (s: SpeechRow) => ({ av_needs: s.av_needs === null ? null : s.av_needs === 1, av_details: s.av_details });

function avLabel(needs: boolean, details: string) {
  if (!needs) return "uten lyd/video";
  return details ? `trenger lyd/video: ${details}` : "trenger lyd/video";
}

const SELECT = "SELECT s.*, g.name AS speaker_name FROM speeches s JOIN guests g ON g.id = s.guest_id";

function firstName(name: string) {
  return name.split(" ")[0];
}

async function toastmasterIds(env: Env): Promise<number[]> {
  const r = await env.DB.prepare("SELECT id FROM guests WHERE is_toastmaster = 1").all<{ id: number }>();
  return r.results.map((x) => x.id);
}

/** Toastmaster styrer. Verten styrer bare når ingen er toastmaster. */
async function managerIds(env: Env): Promise<number[]> {
  const tm = await toastmasterIds(env);
  if (tm.length) return tm;
  const r = await env.DB.prepare("SELECT id FROM guests WHERE is_host = 1").all<{ id: number }>();
  return r.results.map((x) => x.id);
}

async function canManage(ctx: Ctx, me: GuestRow): Promise<boolean> {
  if (me.is_toastmaster) return true;
  if (!me.is_host) return false;
  return (await toastmasterIds(ctx.env)).length === 0;
}

async function requireManager(ctx: Ctx): Promise<GuestRow> {
  const me = requireMe(ctx);
  if (!(await canManage(ctx, me))) throw new HttpError(403, "Bare for toastmaster");
  return me;
}

async function approvedInOrder(env: Env): Promise<SpeechRow[]> {
  const r = await env.DB.prepare(`${SELECT} WHERE s.status = 'approved' ORDER BY s.position, s.id`).all<SpeechRow>();
  return r.results;
}

async function renumber(env: Env, ids: number[]) {
  if (ids.length === 0) return;
  await env.DB.batch(ids.map((id, i) => env.DB.prepare("UPDATE speeches SET position = ? WHERE id = ?").bind(i + 1, id)));
}

/** Det gjesten selv har skrevet, uten notatet til toastmaster. */
const own = (s: SpeechRow) => ({
  id: s.id,
  co_speakers: s.co_speakers,
  relation: s.relation,
  minutes: s.minutes,
  ...av(s),
  part: s.part,
  note: s.note,
  status: s.status,
  reply: s.reply,
  started_at: s.started_at,
  ended_at: s.ended_at,
  created_at: s.created_at,
});
/** Alt, for toastmaster. */
const full = (s: SpeechRow) => ({ ...own(s), guest_id: s.guest_id, speaker_name: s.speaker_name, position: s.position });
/** Navn, tid og lyd/video, for verten. */
const namesOnly = (s: SpeechRow) => ({
  id: s.id,
  speaker_name: s.speaker_name,
  co_speakers: s.co_speakers,
  minutes: s.minutes,
  ...av(s),
  part: s.part,
  status: s.status,
  started_at: s.started_at,
  ended_at: s.ended_at,
});

async function state(ctx: Ctx, me: GuestRow) {
  const manage = await canManage(ctx, me);
  const role = me.is_toastmaster ? "toastmaster" : me.is_host ? "host" : "guest";
  const approved = await approvedInOrder(ctx.env);
  const current = approved.find((s) => s.started_at && !s.ended_at) ?? null;
  const upcoming = approved.filter((s) => !s.started_at);
  const mine = await ctx.env.DB.prepare(`${SELECT} WHERE s.guest_id = ? ORDER BY s.created_at DESC`).bind(me.id).all<SpeechRow>();

  let pending: ReturnType<typeof full>[] = [];
  let pendingCount = 0;
  if (manage) {
    const r = await ctx.env.DB.prepare(`${SELECT} WHERE s.status = 'pending' ORDER BY s.created_at`).all<SpeechRow>();
    pending = r.results.map(full);
    pendingCount = pending.length;
  } else if (me.is_host) {
    // Verten ser hvem som venter på toastmaster, men ikke hva de har skrevet.
    const r = await ctx.env.DB.prepare(`${SELECT} WHERE s.status = 'pending' ORDER BY s.created_at`).all<SpeechRow>();
    pending = r.results.map(namesOnly) as ReturnType<typeof full>[];
    pendingCount = pending.length;
  }

  const toastmasters = await ctx.env.DB.prepare("SELECT name FROM guests WHERE is_toastmaster = 1 ORDER BY name").all<{ name: string }>();

  return {
    role,
    can_manage: manage,
    toastmaster: toastmasters.results.map((t) => t.name).join(" og ") || null,
    mine: mine.results.map(own),
    // Kjøreplanen: hele for toastmaster, bare navn for verten, ingenting for gjestene.
    program: manage ? approved.map(full) : me.is_host ? approved.map(namesOnly) : [],
    pending,
    pending_count: pendingCount,
    total_minutes: manage || me.is_host ? approved.reduce((n, s) => n + s.minutes, 0) : null,
    live: {
      started: approved.some((s) => s.started_at),
      finished: approved.length > 0 && upcoming.length === 0 && !current,
      // Den som taler, står der uansett, så navnet vises for alle.
      current: current
        ? { id: current.id, speaker_name: current.speaker_name, co_speakers: current.co_speakers, minutes: current.minutes, started_at: current.started_at }
        : null,
      // Neste taler er en overraskelse. Bare den det gjelder, får vite det.
      remaining: upcoming.length,
      next_is_me: upcoming[0]?.guest_id === me.id,
      next: manage && upcoming[0] ? { id: upcoming[0].id, speaker_name: upcoming[0].speaker_name, co_speakers: upcoming[0].co_speakers } : null,
    },
    now: now(),
  };
}

async function getSpeech(ctx: Ctx): Promise<SpeechRow> {
  const s = await ctx.env.DB.prepare(`${SELECT} WHERE s.id = ?`).bind(Number(ctx.params.id)).first<SpeechRow>();
  if (!s) throw new HttpError(404, "Fant ikke talen");
  return s;
}

function speakerLabel(s: { speaker_name: string; co_speakers: string }) {
  return s.co_speakers ? `${s.speaker_name} ${s.co_speakers}` : s.speaker_name;
}

export const speechRoutes: Route[] = [
  ["GET", "/speeches", async (ctx) => state(ctx, requireMe(ctx))],
  [
    "POST",
    "/speeches",
    async (ctx) => {
      const me = requireMe(ctx);
      const b = await body<{
        co_speakers?: string;
        relation?: string;
        minutes?: number;
        av_needs?: boolean;
        av_details?: string;
        part?: string;
        note?: string;
      }>(ctx.req);
      // Gjesten oppgir ikke lengde lenger; toastmaster kan sette den selv. Eldre
      // app-bygg sender fortsatt minutter, og da godtas det at lyd/video mangler.
      const minutes = Number(b.minutes ?? 3);
      if (!MINUTES.includes(minutes as (typeof MINUTES)[number])) throw new HttpError(400, "Velg 2, 3 eller 5 minutter");
      if (b.av_needs !== undefined && typeof b.av_needs !== "boolean") throw new HttpError(400, "Ugyldig svar om lyd/video");
      if (b.av_needs === undefined && b.minutes === undefined) throw new HttpError(400, "Svar på om du trenger lyd eller video");
      const avNeeds = b.av_needs === undefined ? null : b.av_needs;
      const avDetails = avNeeds ? text(b.av_details, "Hva du trenger av lyd/video", 300) : "";
      const part = b.part ?? "main";
      if (!PARTS.includes(part as (typeof PARTS)[number])) throw new HttpError(400, "Ugyldig del av kvelden");
      const relation = text(b.relation, "Hvem du er for Fredrik", 120);
      const co = text(b.co_speakers, "Medtalere", 120, false);
      const note = text(b.note, "Lapp til toastmaster", 1000, false);
      const active = await ctx.env.DB.prepare("SELECT 1 FROM speeches WHERE guest_id = ? AND status != 'declined' AND ended_at IS NULL")
        .bind(me.id)
        .first();
      if (active) throw new HttpError(409, "Du er allerede påmeldt. Trekk den først hvis du vil endre den.");
      await ctx.env.DB.prepare(
        "INSERT INTO speeches (guest_id, co_speakers, relation, minutes, av_needs, av_details, part, note, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
      )
        .bind(me.id, co, relation, minutes, avNeeds === null ? null : avNeeds ? 1 : 0, avDetails, part, note, now())
        .run();
      ctx.waitUntil(
        (async () => {
          // Toastmaster og verten får beskjed (verten får ikke lappen til toastmaster).
          const ids = [...new Set([...(await managerIds(ctx.env)), ...(await hostIds(ctx.env))])].filter((id) => id !== me.id);
          await sendPush(
            ctx.env,
            ids,
            { title: "Ny tale", body: `${speakerLabel({ speaker_name: me.name, co_speakers: co })} vil holde tale (${avNeeds === null ? `${minutes} min` : avLabel(avNeeds, avDetails)}, ${PART_NAMES[part]}).` },
            { data: { tab: "speeches" } },
          );
        })(),
      );
      return state(ctx, me);
    },
  ],
  [
    "DELETE",
    "/speeches/:id",
    async (ctx) => {
      const me = requireMe(ctx);
      const s = await getSpeech(ctx);
      if (s.guest_id !== me.id && !(await canManage(ctx, me))) throw new HttpError(403, "Du kan bare trekke din egen tale");
      if (s.started_at && !s.ended_at) throw new HttpError(409, "Talen pågår");
      await ctx.env.DB.prepare("DELETE FROM speeches WHERE id = ?").bind(s.id).run();
      if (s.status === "approved") await renumber(ctx.env, (await approvedInOrder(ctx.env)).map((x) => x.id));
      return state(ctx, me);
    },
  ],

  // ---------- toastmaster ----------
  [
    "POST",
    "/speeches/:id/decision",
    async (ctx) => {
      const me = await requireManager(ctx);
      const b = await body<{ approve?: boolean; reply?: string }>(ctx.req);
      const s = await getSpeech(ctx);
      const reply = text(b.reply, "Hilsen", 500, false);
      if (b.approve) {
        // Settes inn etter de andre talene i samme del av kvelden.
        const list = (await approvedInOrder(ctx.env)).filter((x) => x.id !== s.id);
        const rank = PARTS.indexOf(s.part as (typeof PARTS)[number]);
        let at = 0;
        list.forEach((x, i) => {
          if (PARTS.indexOf(x.part as (typeof PARTS)[number]) <= rank) at = i + 1;
        });
        const ids = list.map((x) => x.id);
        ids.splice(at, 0, s.id);
        await ctx.env.DB.prepare("UPDATE speeches SET status = 'approved', reply = ?, decided_at = ? WHERE id = ?").bind(reply, now(), s.id).run();
        await renumber(ctx.env, ids);
        ctx.waitUntil(
          sendPush(
            ctx.env,
            [s.guest_id],
            { title: "Talen din er med!", body: reply || `Du står på kjøreplanen. Du får beskjed på telefonen når du er neste.` },
            { data: { tab: "speeches" } },
          ),
        );
      } else {
        if (s.started_at) throw new HttpError(409, "Talen er allerede holdt");
        await ctx.env.DB.prepare("UPDATE speeches SET status = 'declined', reply = ?, position = NULL, decided_at = ? WHERE id = ?")
          .bind(reply, now(), s.id)
          .run();
        await renumber(ctx.env, (await approvedInOrder(ctx.env)).map((x) => x.id));
        ctx.waitUntil(
          sendPush(
            ctx.env,
            [s.guest_id],
            { title: "Om talen din", body: reply || "Toastmaster fikk ikke plass til talen din denne gangen." },
            { data: { tab: "speeches" } },
          ),
        );
      }
      return state(ctx, me);
    },
  ],
  [
    "POST",
    "/speeches/:id/edit",
    async (ctx) => {
      const me = await requireManager(ctx);
      const s = await getSpeech(ctx);
      const b = await body<{ minutes?: number; part?: string }>(ctx.req);
      const minutes = b.minutes === undefined ? s.minutes : Number(b.minutes);
      if (!Number.isInteger(minutes) || minutes < 1 || minutes > 30) throw new HttpError(400, "Mellom 1 og 30 minutter");
      const part = b.part ?? s.part;
      if (!PARTS.includes(part as (typeof PARTS)[number])) throw new HttpError(400, "Ugyldig del av kvelden");
      await ctx.env.DB.prepare("UPDATE speeches SET minutes = ?, part = ? WHERE id = ?").bind(minutes, part, s.id).run();
      return state(ctx, me);
    },
  ],
  [
    "POST",
    "/speeches/order",
    async (ctx) => {
      const me = await requireManager(ctx);
      const b = await body<{ ids?: number[] }>(ctx.req);
      const approved = (await approvedInOrder(ctx.env)).map((s) => s.id);
      const ids = (Array.isArray(b.ids) ? b.ids : []).map(Number).filter((id) => approved.includes(id));
      // Det som ikke er med i listen, beholder plassen sin bakerst.
      const order = [...new Set(ids), ...approved.filter((id) => !ids.includes(id))];
      await renumber(ctx.env, order);
      return state(ctx, me);
    },
  ],
  [
    "POST",
    "/speeches/next",
    async (ctx) => {
      const me = await requireManager(ctx);
      const approved = await approvedInOrder(ctx.env);
      const firstStart = !approved.some((s) => s.started_at);
      const t = now();
      const current = approved.find((s) => s.started_at && !s.ended_at);
      if (current) await ctx.env.DB.prepare("UPDATE speeches SET ended_at = ? WHERE id = ?").bind(t, current.id).run();
      const upcoming = approved.filter((s) => !s.started_at);
      const next = upcoming[0];
      if (next) {
        await ctx.env.DB.prepare("UPDATE speeches SET started_at = ? WHERE id = ?").bind(t, next.id).run();
        const after = upcoming[1];
        ctx.waitUntil(
          (async () => {
            if (firstStart) {
              await sendPush(ctx.env, null, { title: "Talene starter!", body: "Finn plassen din og fyll glasset." }, { data: { tab: "home" } });
            }
            if (after) {
              await sendPush(
                ctx.env,
                [after.guest_id],
                { title: "Du er neste!", body: `Gjør deg klar. ${firstName(next.speaker_name)} taler nå, og etterpå er det din tur.` },
                { important: true, data: { tab: "speeches" } },
              );
            }
          })(),
        );
      }
      return state(ctx, me);
    },
  ],
  [
    "POST",
    "/speeches/stop",
    async (ctx) => {
      const me = await requireManager(ctx);
      await ctx.env.DB.prepare("UPDATE speeches SET ended_at = ? WHERE started_at IS NOT NULL AND ended_at IS NULL").bind(now()).run();
      return state(ctx, me);
    },
  ],
  [
    "POST",
    "/speeches/reset",
    async (ctx) => {
      // Til prøvekjøring: alle godkjente taler blir «ikke holdt» igjen.
      const me = await requireManager(ctx);
      await ctx.env.DB.prepare("UPDATE speeches SET started_at = NULL, ended_at = NULL WHERE status = 'approved'").run();
      return state(ctx, me);
    },
  ],

  // ---------- verten velger toastmaster ----------
  [
    "POST",
    "/guests/:id/toastmaster",
    async (ctx) => {
      requireHost(ctx);
      const b = await body<{ on?: boolean }>(ctx.req);
      const g = await ctx.env.DB.prepare("UPDATE guests SET is_toastmaster = ? WHERE id = ? RETURNING id")
        .bind(b.on ? 1 : 0, Number(ctx.params.id))
        .first();
      if (!g) throw new HttpError(404, "Fant ikke gjesten");
      return { ok: true };
    },
  ],
];
