import { deleteUnused } from "./greetings";
import { hostIds, sendPush } from "./push";
import { mediaRef } from "./social";
import { type Ctx, type GuestRow, type Route, HttpError, body, now, photoUrl, requireHost, requireMe, text } from "./util";

/**
 * Golf-repair dagen etter festen. Hemmelig: en gjest som ikke er invitert, eller som har takket
 * nei, får 404 med samme tekst som en ukjent adresse, så ingenting røper at golfdagen finnes.
 * Ja er bindende; bare verten kan melde en gjest av (ved å fjerne ham).
 */
export const GOLF_SEATS = 16;

const INFO_FIELDS = ["title", "when_text", "meet_text", "invite_text", "deadline", "cost_text", "greenfee", "course", "bus_text", "program"] as const;
/** Må ha innhold. Resten kan stå tomme. */
const REQUIRED: readonly string[] = ["title", "when_text", "meet_text", "invite_text", "cost_text"];
type InfoField = (typeof INFO_FIELDS)[number];
type GolfInfo = Record<InfoField, string> & { reveal_details: number; injuries_open: number; updated_at: string };
type InviteRow = { guest_id: number; status: string; created_at: string; invited_at: string | null; responded_at: string | null };

const MAX_LEN: Record<InfoField, number> = {
  title: 80,
  when_text: 200,
  meet_text: 200,
  invite_text: 2000,
  course: 500,
  bus_text: 2000,
  program: 4000,
  deadline: 200,
  cost_text: 500,
  greenfee: 100,
};

const notFound = () => new HttpError(404, "Fant ikke siden");

async function info(ctx: Ctx): Promise<GolfInfo> {
  return (await ctx.env.DB.prepare(`SELECT ${INFO_FIELDS.join(", ")}, reveal_details, injuries_open, updated_at FROM golf_info WHERE id = 1`).first<GolfInfo>())!;
}

async function inviteFor(ctx: Ctx, guestId: number) {
  return ctx.env.DB.prepare("SELECT * FROM golf_invites WHERE guest_id = ?").bind(guestId).first<InviteRow>();
}

async function acceptedCount(ctx: Ctx): Promise<number> {
  return (await ctx.env.DB.prepare("SELECT COUNT(*) AS n FROM golf_invites WHERE status = 'accepted'").first<number>("n")) ?? 0;
}

const JOURNAL_FIELDS = ["diagnosis", "prognosis", "treatment"] as const;
type JournalField = (typeof JOURNAL_FIELDS)[number];
type Journal = Record<JournalField, string>;
const JOURNAL_MAX: Record<JournalField, number> = { diagnosis: 300, prognosis: 200, treatment: 300 };
const JOURNAL_COLS = JOURNAL_FIELDS.map((f) => `COALESCE(j.${f}, '') AS ${f}`).join(", ");

/** Journalen, eller null når verten ikke har skrevet noe ennå. */
function journal(j: Journal): Journal | null {
  return JOURNAL_FIELDS.some((f) => j[f]) ? { diagnosis: j.diagnosis, prognosis: j.prognosis, treatment: j.treatment } : null;
}

/** De som har sagt ja, synlig for hverandre i Golf-fanen, med pasientjournalen verten har skrevet. */
async function players(ctx: Ctx) {
  const r = await ctx.env.DB.prepare(
    `SELECT g.id, g.name, g.photo_key, ${JOURNAL_COLS} FROM golf_invites i JOIN guests g ON g.id = i.guest_id
     LEFT JOIN golf_journals j ON j.guest_id = g.id
     WHERE i.status = 'accepted' ORDER BY i.responded_at, g.name`,
  ).all<{ id: number; name: string; photo_key: string | null } & Journal>();
  return r.results.map((p) => ({ id: p.id, name: p.name, photo_url: photoUrl(p.photo_key), journal: journal(p) }));
}

/**
 * Det gjesten får se. Før ja: bare invitasjonen. Etter ja: også hvem som er med.
 * Bane, buss og program først når verten slår på reveal_details.
 */
async function guestView(ctx: Ctx, inv: InviteRow) {
  const i = await info(ctx);
  const taken = await acceptedCount(ctx);
  const base = {
    status: inv.status,
    seats: GOLF_SEATS,
    seats_taken: taken,
    title: i.title,
    when_text: i.when_text,
    meet_text: i.meet_text,
    invite_text: i.invite_text,
    deadline: i.deadline,
    cost_text: i.cost_text,
    greenfee: i.greenfee,
  };
  if (inv.status !== "accepted") return base;
  const details = i.reveal_details ? { course: i.course, bus_text: i.bus_text, program: i.program } : {};
  return { ...base, ...details, players: await players(ctx), injuries_open: !!i.injuries_open };
}

async function adminView(ctx: Ctx) {
  const r = await ctx.env.DB.prepare(
    `SELECT i.*, g.name, g.photo_key, ${JOURNAL_COLS} FROM golf_invites i JOIN guests g ON g.id = i.guest_id
     LEFT JOIN golf_journals j ON j.guest_id = g.id ORDER BY g.name`,
  ).all<InviteRow & { name: string; photo_key: string | null } & Journal>();
  const invites = r.results.map((x) => ({
    guest_id: x.guest_id,
    name: x.name,
    photo_url: photoUrl(x.photo_key),
    status: x.status,
    invited_at: x.invited_at,
    responded_at: x.responded_at,
    journal: journal(x),
  }));
  const count = (s: string) => invites.filter((x) => x.status === s).length;
  const i = await info(ctx);
  return {
    info: { ...i, reveal_details: !!i.reveal_details, injuries_open: !!i.injuries_open },
    seats: GOLF_SEATS,
    counts: { selected: count("selected"), invited: count("invited"), accepted: count("accepted"), declined: count("declined") },
    invites,
    injuries: (await ctx.env.DB.prepare("SELECT COUNT(*) AS n FROM golf_injuries").first<number>("n")) ?? 0,
  };
}

/** Plasser som er lovet bort: de som har sagt ja, og de som har fått invitasjon uten å svare. */
async function seatsInPlay(ctx: Ctx): Promise<number> {
  return (await ctx.env.DB.prepare("SELECT COUNT(*) AS n FROM golf_invites WHERE status IN ('invited', 'accepted')").first<number>("n")) ?? 0;
}

// ---------- «Meld inn skade» ----------

const MAX_CAPTION = 300;
type InjuryRow = {
  id: number;
  reporter_id: number;
  reporter: string;
  patient_id: number | null;
  patient: string | null;
  patient_photo_key: string | null;
  media_key: string;
  media_type: string;
  caption: string;
  created_at: string;
};

/** Verten og de som har sagt ja er «laget». Alle andre får 404, som om ruten ikke fantes. */
async function requireTeam(ctx: Ctx): Promise<GuestRow> {
  const me = requireMe(ctx);
  if (me.is_host) return me;
  const inv = await inviteFor(ctx, me.id);
  if (inv?.status !== "accepted") throw notFound();
  return me;
}

async function injuriesOpen(ctx: Ctx): Promise<boolean> {
  return !!(await info(ctx)).injuries_open;
}

/** Skademeldingene, nyeste først. Verten kan slette alle, de andre bare sine egne. */
async function injuries(ctx: Ctx, me: GuestRow) {
  const r = await ctx.env.DB.prepare(
    `SELECT x.*, rg.name AS reporter, pg.name AS patient, pg.photo_key AS patient_photo_key
     FROM golf_injuries x JOIN guests rg ON rg.id = x.reporter_id LEFT JOIN guests pg ON pg.id = x.patient_id
     ORDER BY x.created_at DESC, x.id DESC`,
  ).all<InjuryRow>();
  return r.results.map((x) => ({
    id: x.id,
    reporter: x.reporter,
    patient: x.patient_id && x.patient ? { id: x.patient_id, name: x.patient, photo_url: photoUrl(x.patient_photo_key) } : null,
    media_url: `/media/${x.media_key}`,
    media_type: x.media_type,
    caption: x.caption,
    created_at: x.created_at,
    mine: x.reporter_id === me.id,
    can_delete: x.reporter_id === me.id || !!me.is_host,
  }));
}

/** Hvem en skade kan gjelde: verten og de som har sagt ja. */
async function patients(ctx: Ctx) {
  const r = await ctx.env.DB.prepare(
    `SELECT g.id, g.name, g.photo_key FROM guests g LEFT JOIN golf_invites i ON i.guest_id = g.id
     WHERE g.is_host = 1 OR i.status = 'accepted' ORDER BY g.is_host DESC, g.name`,
  ).all<{ id: number; name: string; photo_key: string | null }>();
  return r.results.map((p) => ({ id: p.id, name: p.name, photo_url: photoUrl(p.photo_key) }));
}

/** Svaret på alle skaderutene: om legevakten er åpen, hvem som kan være pasient, og meldingene. */
async function injuryView(ctx: Ctx, me: GuestRow) {
  const open = await injuriesOpen(ctx);
  // Før verten åpner legevakten ser laget ingenting. Verten ser alltid alt.
  const visible = open || !!me.is_host;
  return { open, patients: visible ? await patients(ctx) : [], injuries: visible ? await injuries(ctx, me) : [] };
}

/** Pasienten må være på laget: verten eller en som har sagt ja. */
async function validPatient(ctx: Ctx, v: unknown): Promise<number | null> {
  if (v === undefined || v === null) return null;
  if (!Number.isInteger(v)) throw new HttpError(400, "Ugyldig pasient");
  const p = await ctx.env.DB.prepare(
    `SELECT g.id FROM guests g LEFT JOIN golf_invites i ON i.guest_id = g.id
     WHERE g.id = ? AND (g.is_host = 1 OR i.status = 'accepted')`,
  )
    .bind(v)
    .first<{ id: number }>();
  if (!p) throw new HttpError(400, "Pasienten er ikke med på golf-repair");
  return p.id;
}

export const golfRoutes: Route[] = [
  // ---------- gjesten ----------
  [
    "GET",
    "/golf",
    async (ctx) => {
      const me = requireMe(ctx);
      const inv = await inviteFor(ctx, me.id);
      if (!inv || (inv.status !== "invited" && inv.status !== "accepted")) throw notFound();
      return { golf: await guestView(ctx, inv) };
    },
  ],
  [
    "POST",
    "/golf/respond",
    async (ctx) => {
      const me = requireMe(ctx);
      const inv = await inviteFor(ctx, me.id);
      if (!inv || (inv.status !== "invited" && inv.status !== "accepted")) throw notFound();
      if (inv.status === "accepted") throw new HttpError(409, "Påmeldingen er bindende. Snakk med Fredrik hvis noe har skjedd.");
      const b = await body<{ answer?: string; binding_confirmed?: boolean }>(ctx.req);
      if (b.answer !== "accept" && b.answer !== "decline") throw new HttpError(400, "Svar ja eller nei");
      if (b.answer === "accept") {
        if (b.binding_confirmed !== true) throw new HttpError(400, "Du må bekrefte at påmeldingen er bindende");
        // Telles og settes i én setning, så to samtidige ja ikke kan gi plass nummer 17.
        const r = await ctx.env.DB.prepare(
          `UPDATE golf_invites SET status = 'accepted', responded_at = ?1
           WHERE guest_id = ?2 AND status = 'invited'
             AND (SELECT COUNT(*) FROM golf_invites WHERE status = 'accepted') < ?3`,
        )
          .bind(now(), me.id, GOLF_SEATS)
          .run();
        if (!r.meta.changes) throw new HttpError(409, "Beklager, alle plassene er tatt");
      } else {
        await ctx.env.DB.prepare("UPDATE golf_invites SET status = 'declined', responded_at = ? WHERE guest_id = ?").bind(now(), me.id).run();
      }
      const yes = b.answer === "accept";
      ctx.waitUntil(
        sendPush(
          ctx.env,
          await hostIds(ctx.env),
          { title: yes ? "Golf-repair: ja ⛳️" : "Golf-repair: nei", body: `${me.name} ${yes ? "er med" : "kan ikke"} (${await acceptedCount(ctx)} av ${GOLF_SEATS})` },
          { data: { tab: "golf_admin" } },
        ),
      );
      if (!yes) return { golf: null };
      return { golf: await guestView(ctx, (await inviteFor(ctx, me.id))!) };
    },
  ],

  // ---------- «Meld inn skade» (verten og de som har sagt ja) ----------
  [
    "GET",
    "/golf/injuries",
    async (ctx) => {
      return injuryView(ctx, await requireTeam(ctx));
    },
  ],
  [
    "POST",
    "/golf/injuries",
    async (ctx) => {
      const me = await requireTeam(ctx);
      if (!me.is_host && !(await injuriesOpen(ctx))) throw new HttpError(403, "Legevakten er ikke åpen ennå");
      const b = await body<{ media_key?: unknown; patient_id?: unknown; caption?: unknown }>(ctx.req);
      const media = await mediaRef(ctx, b.media_key);
      if (!media) throw new HttpError(400, "Legg ved et bilde av skaden");
      const patient = await validPatient(ctx, b.patient_id);
      const caption = text(b.caption, "Beskrivelsen", MAX_CAPTION, false);
      // Ingen varsler: knappen er en hemmelighet for laget, og festen skal ikke drukne i push.
      await ctx.env.DB.prepare(
        "INSERT INTO golf_injuries (reporter_id, patient_id, media_key, media_type, caption, created_at) VALUES (?, ?, ?, ?, ?, ?)",
      )
        .bind(me.id, patient, media.key, media.kind, caption, now())
        .run();
      return injuryView(ctx, me);
    },
  ],
  [
    "DELETE",
    "/golf/injuries/:id",
    async (ctx) => {
      const me = await requireTeam(ctx);
      const x = await ctx.env.DB.prepare("SELECT reporter_id, media_key FROM golf_injuries WHERE id = ?")
        .bind(Number(ctx.params.id))
        .first<{ reporter_id: number; media_key: string }>();
      if (!x) throw new HttpError(404, "Fant ikke skademeldingen");
      if (x.reporter_id !== me.id && !me.is_host) throw new HttpError(403, "Bare Fredrik kan slette andres skademeldinger");
      await ctx.env.DB.prepare("DELETE FROM golf_injuries WHERE id = ?").bind(Number(ctx.params.id)).run();
      await deleteUnused(ctx, [x.media_key]);
      return injuryView(ctx, me);
    },
  ],

  // ---------- verten ----------
  ["GET", "/golf/admin", async (ctx) => (requireHost(ctx), adminView(ctx))],
  [
    "POST",
    "/golf/admin/info",
    async (ctx) => {
      requireHost(ctx);
      const b = await body<Record<string, unknown>>(ctx.req);
      const current = await info(ctx);
      const next = Object.fromEntries(
        INFO_FIELDS.map((f) => [f, b[f] === undefined ? current[f] : text(b[f], f, MAX_LEN[f], REQUIRED.includes(f))]),
      ) as Record<InfoField, string>;
      const flag = (v: unknown, cur: number) => (v === undefined ? cur : v === true ? 1 : 0);
      const reveal = flag(b.reveal_details, current.reveal_details);
      const injuriesOpen = flag(b.injuries_open, current.injuries_open);
      await ctx.env.DB.prepare(
        `UPDATE golf_info SET ${INFO_FIELDS.map((f) => `${f} = ?`).join(", ")}, reveal_details = ?, injuries_open = ?, updated_at = ? WHERE id = 1`,
      )
        .bind(...INFO_FIELDS.map((f) => next[f]), reveal, injuriesOpen, now())
        .run();
      return adminView(ctx);
    },
  ],
  [
    "POST",
    "/golf/admin/invitees",
    async (ctx) => {
      requireHost(ctx);
      const b = await body<{ guest_ids?: unknown }>(ctx.req);
      if (!Array.isArray(b.guest_ids) || b.guest_ids.some((x) => !Number.isInteger(x))) throw new HttpError(400, "Velg gjester");
      const ids = [...new Set(b.guest_ids as number[])];
      for (const id of ids) {
        const g = await ctx.env.DB.prepare("SELECT * FROM guests WHERE id = ?").bind(id).first<GuestRow>();
        if (!g) throw new HttpError(404, "Fant ikke gjesten");
        if (g.is_host) throw new HttpError(400, "Verten er alltid med");
      }
      // Gjester som allerede er valgt eller har svart, beholder statusen sin.
      await ctx.env.DB.batch(
        ids.map((id) => ctx.env.DB.prepare("INSERT INTO golf_invites (guest_id, created_at) VALUES (?, ?) ON CONFLICT (guest_id) DO NOTHING").bind(id, now())),
      );
      return adminView(ctx);
    },
  ],
  [
    "DELETE",
    "/golf/admin/invitees/:id",
    async (ctx) => {
      // Fjerner gjesten helt: Golf-fanen forsvinner for ham. Brukes også for å melde av en som har sagt ja.
      requireHost(ctx);
      await ctx.env.DB.prepare("DELETE FROM golf_invites WHERE guest_id = ?").bind(Number(ctx.params.id)).run();
      return adminView(ctx);
    },
  ],
  [
    "POST",
    "/golf/admin/journal/:id",
    async (ctx) => {
      // Pasientjournalen: diagnose, prognose og behandling. Bare for gjester verten har valgt.
      // Tomme felt er lov; er alle tomme, vises ingen journal.
      requireHost(ctx);
      const id = Number(ctx.params.id);
      if (!(await inviteFor(ctx, id))) throw new HttpError(404, "Gjesten er ikke valgt til golf-repair");
      const b = await body<Record<string, unknown>>(ctx.req);
      const j = Object.fromEntries(JOURNAL_FIELDS.map((f) => [f, text(b[f], f, JOURNAL_MAX[f], false)])) as Journal;
      await ctx.env.DB.prepare(
        `INSERT INTO golf_journals (guest_id, diagnosis, prognosis, treatment, updated_at) VALUES (?1, ?2, ?3, ?4, ?5)
         ON CONFLICT (guest_id) DO UPDATE SET diagnosis = ?2, prognosis = ?3, treatment = ?4, updated_at = ?5`,
      )
        .bind(id, j.diagnosis, j.prognosis, j.treatment, now())
        .run();
      return adminView(ctx);
    },
  ],
  [
    "POST",
    "/golf/admin/send",
    async (ctx) => {
      // Sender invitasjonen til alle som er valgt, men ikke har fått den. Ingen andre får vite noe.
      requireHost(ctx);
      const sel = await ctx.env.DB.prepare("SELECT guest_id FROM golf_invites WHERE status = 'selected'").all<{ guest_id: number }>();
      const ids = sel.results.map((x) => x.guest_id);
      if (ids.length === 0) throw new HttpError(400, "Ingen nye gjester å sende til");
      const inPlay = await seatsInPlay(ctx);
      if (inPlay + ids.length > GOLF_SEATS) {
        throw new HttpError(400, `Det er ${GOLF_SEATS - inPlay} ledige plasser, men du har valgt ${ids.length}. Fjern noen først.`);
      }
      const ts = now();
      await ctx.env.DB.prepare("UPDATE golf_invites SET status = 'invited', invited_at = ? WHERE status = 'selected'").bind(ts).run();
      // Nøytral tekst, så låseskjermen ikke røper noe for andre som ser telefonen.
      ctx.waitUntil(
        sendPush(ctx.env, ids, { title: "Du er utvalgt 🤫", body: "Åpne appen." }, { data: { tab: "golf" } }),
      );
      return { sent: ids.length, ...(await adminView(ctx)) };
    },
  ],
];
