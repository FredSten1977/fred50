import { deleteUnused } from "./minnebok";
import { sendPush } from "./push";
import { mediaRef } from "./social";
import { type Ctx, type Route, HttpError, body, now, photoUrl, requireHost, text } from "./util";

/**
 * Friskmeldingen etter golf-repair. Verten skriver en tittel (f.eks. «Dagens mirakel») og en
 * kort tekst til hver deltaker, og laster opp ett lagbilde per lag. Ingen deltaker ser noe før
 * verten trykker «Send friskmeldinger». Da får de som har sagt ja, og som har fått en tittel,
 * et varsel. Gjester som ikke er med på golf-repair ser ingenting, som resten av golf.ts.
 *
 * Under testing kan verten sende en prøve til seg selv: da får bare verten varselet, og
 * ingenting blir synlig for deltakerne.
 */
const TITLE_MAX = 80;
const NOTE_MAX = 500;

type DischargeRow = {
  guest_id: number;
  name: string;
  photo_key: string | null;
  title: string;
  note: string;
  team_id: number | null;
  team_name: string | null;
  team_photo_key: string | null;
};

/**
 * Alle som kan få friskmelding: de som har sagt ja, og verten selv hvis han står på et lag.
 * Med lag (golf_team_members, 0016) og lagbilde når de finnes.
 */
async function rows(ctx: Ctx): Promise<DischargeRow[]> {
  const r = await ctx.env.DB.prepare(
    `SELECT g.id AS guest_id, g.name, g.photo_key,
            COALESCE(d.title, '') AS title, COALESCE(d.note, '') AS note,
            m.team_id, t.name AS team_name, p.photo_key AS team_photo_key
     FROM guests g
     LEFT JOIN golf_invites i ON i.guest_id = g.id
     LEFT JOIN golf_team_members m ON m.guest_id = g.id
     LEFT JOIN golf_teams t ON t.id = m.team_id
     LEFT JOIN golf_team_photos p ON p.team_id = m.team_id
     LEFT JOIN golf_discharges d ON d.guest_id = g.id
     WHERE i.status = 'accepted' OR (g.is_host = 1 AND m.team_id IS NOT NULL)
     ORDER BY m.team_id IS NULL, m.team_id, g.name`,
  ).all<DischargeRow>();
  return r.results;
}

const teamName = (id: number, name: string | null) => (name?.trim() ? name : `Lag ${id}`);

function publicDischarge(d: DischargeRow) {
  return {
    guest_id: d.guest_id,
    name: d.name,
    photo_url: photoUrl(d.photo_key),
    title: d.title,
    note: d.note,
    team: d.team_id == null ? null : { id: d.team_id, name: teamName(d.team_id, d.team_name), photo_url: photoUrl(d.team_photo_key) },
  };
}

async function sentAt(ctx: Ctx): Promise<string | null> {
  return (await ctx.env.DB.prepare("SELECT discharged_at FROM golf_info WHERE id = 1").first<string | null>("discharged_at")) ?? null;
}

/**
 * Til Golf-fanen for den som har sagt ja: alle friskmeldinger med tittel, men først når
 * verten har sendt dem. Før det: ingenting (feltet er udefinert).
 */
export async function guestDischarges(ctx: Ctx) {
  const sent = await sentAt(ctx);
  if (!sent) return {};
  return { discharges: (await rows(ctx)).filter((d) => d.title).map(publicDischarge) };
}

/** Til verten: alle deltakerne, lagene med bilde, og om friskmeldingene er sendt. */
async function adminDischarges(ctx: Ctx) {
  const all = await rows(ctx);
  const teams = await ctx.env.DB.prepare(
    `SELECT t.id, t.name, p.photo_key FROM golf_teams t LEFT JOIN golf_team_photos p ON p.team_id = t.id ORDER BY t.id`,
  ).all<{ id: number; name: string; photo_key: string | null }>();
  return {
    sent_at: await sentAt(ctx),
    discharges: all.map(publicDischarge),
    teams: teams.results.map((t) => ({ id: t.id, name: teamName(t.id, t.name), photo_url: photoUrl(t.photo_key) })),
  };
}

async function requireDischargeable(ctx: Ctx, id: number) {
  const ok = (await rows(ctx)).some((d) => d.guest_id === id);
  if (!ok) throw new HttpError(404, "Gjesten er ikke med på golf-repair");
}

export const golfDischargeRoutes: Route[] = [
  ["GET", "/golf/admin/discharges", async (ctx) => (requireHost(ctx), adminDischarges(ctx))],
  [
    "POST",
    "/golf/admin/discharges/:id",
    async (ctx) => {
      // Tittel og tekst for én deltaker. Tom tittel betyr ingen friskmelding for ham.
      requireHost(ctx);
      const id = Number(ctx.params.id);
      await requireDischargeable(ctx, id);
      const b = await body<{ title?: unknown; note?: unknown }>(ctx.req);
      const title = text(b.title, "Tittel", TITLE_MAX, false);
      const note = text(b.note, "Tekst", NOTE_MAX, false);
      await ctx.env.DB.prepare(
        `INSERT INTO golf_discharges (guest_id, title, note, updated_at) VALUES (?1, ?2, ?3, ?4)
         ON CONFLICT (guest_id) DO UPDATE SET title = ?2, note = ?3, updated_at = ?4`,
      )
        .bind(id, title, note, now())
        .run();
      return adminDischarges(ctx);
    },
  ],
  [
    "POST",
    "/golf/admin/team-photo/:team",
    async (ctx) => {
      // Lagbildet lastes først opp med POST /media. Det gamle slettes fra R2.
      requireHost(ctx);
      const team = Number(ctx.params.team);
      if (!Number.isInteger(team) || team < 1 || team > 8) throw new HttpError(404, "Fant ikke laget");
      const b = await body<{ media_key?: unknown }>(ctx.req);
      const media = await mediaRef(ctx, b.media_key);
      if (!media) throw new HttpError(400, "Velg et bilde");
      if (media.kind !== "image") throw new HttpError(400, "Lagbildet må være et bilde, ikke video");
      const old = await ctx.env.DB.prepare("SELECT photo_key FROM golf_team_photos WHERE team_id = ?").bind(team).first<string>("photo_key");
      if (old === media.key) return adminDischarges(ctx);
      const used = await ctx.env.DB.prepare(
        `SELECT 1 FROM posts WHERE media_key = ?1 UNION ALL SELECT 1 FROM memories WHERE media_key = ?1
         UNION ALL SELECT 1 FROM guests WHERE photo_key = ?1 UNION ALL SELECT 1 FROM golf_team_photos WHERE photo_key = ?1 LIMIT 1`,
      )
        .bind(media.key)
        .first();
      if (used) throw new HttpError(400, "Bildet er allerede i bruk. Last det opp på nytt.");
      await ctx.env.DB.prepare(
        `INSERT INTO golf_team_photos (team_id, photo_key, updated_at) VALUES (?1, ?2, ?3)
         ON CONFLICT (team_id) DO UPDATE SET photo_key = ?2, updated_at = ?3`,
      )
        .bind(team, media.key, now())
        .run();
      if (old) await deleteUnused(ctx, [old]);
      return adminDischarges(ctx);
    },
  ],
  [
    "DELETE",
    "/golf/admin/team-photo/:team",
    async (ctx) => {
      requireHost(ctx);
      const team = Number(ctx.params.team);
      const old = await ctx.env.DB.prepare("DELETE FROM golf_team_photos WHERE team_id = ? RETURNING photo_key").bind(team).first<string>("photo_key");
      if (old) await deleteUnused(ctx, [old]);
      return adminDischarges(ctx);
    },
  ],
  [
    "POST",
    "/golf/admin/discharges-send",
    async (ctx) => {
      // test: true sender bare til verten selv og gjør ingenting synlig for deltakerne.
      const host = requireHost(ctx);
      const b = await body<{ test?: unknown }>(ctx.req);
      const withTitle = (await rows(ctx)).filter((d) => d.title);
      if (withTitle.length === 0) throw new HttpError(400, "Skriv minst én friskmelding først");
      const alert = { title: "Du er friskmeldt 🩺", body: "Åpne appen." };
      if (b.test === true) {
        ctx.waitUntil(sendPush(ctx.env, [host.id], { ...alert, body: "Prøve: bare du fikk dette varselet." }, { data: { tab: "golf_admin" } }));
        return { sent: 0, test: true, ...(await adminDischarges(ctx)) };
      }
      if (await sentAt(ctx)) throw new HttpError(409, "Friskmeldingene er allerede sendt");
      await ctx.env.DB.prepare("UPDATE golf_info SET discharged_at = ? WHERE id = 1").bind(now()).run();
      // Verten får ikke varsel om sin egen friskmelding; han har nettopp sendt dem.
      const ids = withTitle.filter((d) => d.guest_id !== host.id).map((d) => d.guest_id);
      ctx.waitUntil(sendPush(ctx.env, ids, alert, { data: { tab: "golf" } }));
      return { sent: ids.length, ...(await adminDischarges(ctx)) };
    },
  ],
  [
    "DELETE",
    "/golf/admin/discharges-send",
    async (ctx) => {
      // Trekker friskmeldingene tilbake (skjuler dem igjen), uten varsel. Nyttig etter testing.
      requireHost(ctx);
      await ctx.env.DB.prepare("UPDATE golf_info SET discharged_at = NULL WHERE id = 1").run();
      return adminDischarges(ctx);
    },
  ],
];
