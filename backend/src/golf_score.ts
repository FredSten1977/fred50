import { hostIds, sendPush } from "./push";
import { type Ctx, type Env, type Route, HttpError, body, now, photoUrl, requireHost } from "./util";

/**
 * Lagscore og vinner av golf-repair. Scoren føres i en annen app under runden; etterpå taster
 * verten inn én sluttscore per lag her. Høyest poengsum vinner. Lag med lik poengsum deler
 * plassen, og deler seieren hvis de deler førsteplassen.
 *
 * Hemmelig til verten kårer vinneren: før det sendes verken score eller plassering til
 * deltakerne. Da får de som har sagt ja et varsel og ser resultatlisten i Golf-fanen.
 * Verten kan trekke kåringen tilbake (uten varsel), f.eks. etter en test.
 */
export const SCORE_MIN = -999;
export const SCORE_MAX = 9999;

type TeamRow = { id: number; name: string; score: number | null };
type MemberRow = { guest_id: number; team_id: number; name: string; photo_key: string | null };

const teamName = (id: number, name: string) => (name.trim() ? name : `Lag ${id}`);

async function announcedAt(env: Env): Promise<string | null> {
  return (await env.DB.prepare("SELECT winner_announced_at FROM golf_info WHERE id = 1").first<string | null>("winner_announced_at")) ?? null;
}

/**
 * Lagene med score og spillere, sortert etter plassering (høyest først, lag uten score sist).
 * Plassering med delt plass: 120, 120, 110 gir 1, 1, 3.
 */
async function standings(env: Env) {
  const t = await env.DB.prepare(
    `SELECT t.id, t.name, s.score FROM golf_teams t LEFT JOIN golf_team_scores s ON s.team_id = t.id ORDER BY t.id`,
  ).all<TeamRow>();
  const m = await env.DB.prepare(
    `SELECT m.guest_id, m.team_id, g.name, g.photo_key FROM golf_team_members m JOIN guests g ON g.id = m.guest_id ORDER BY g.name`,
  ).all<MemberRow>();
  const sorted = [...t.results].sort((a, b) => (b.score ?? -Infinity) - (a.score ?? -Infinity) || a.id - b.id);
  const scores = sorted.map((x) => x.score).filter((s): s is number => s !== null);
  const best = scores.length ? Math.max(...scores) : null;
  const teams = sorted.map((x) => ({
    id: x.id,
    name: teamName(x.id, x.name),
    score: x.score,
    rank: x.score === null ? null : 1 + scores.filter((s) => s > x.score!).length,
    winner: x.score !== null && x.score === best,
    players: m.results.filter((p) => p.team_id === x.id).map((p) => ({ id: p.guest_id, name: p.name, photo_url: photoUrl(p.photo_key) })),
  }));
  return { teams, winner_team_ids: teams.filter((x) => x.winner).map((x) => x.id) };
}

/** Til verten: alle lag med score (også tomme og uten score), og om vinneren er kåret. */
export async function hostScores(env: Env) {
  return { announced_at: await announcedAt(env), ...(await standings(env)) };
}

/**
 * Til Golf-fanen for den som har sagt ja: resultatlisten, men først når verten har kåret
 * vinneren. Før det: ingenting (feltet er udefinert). Bare lag med score og spillere vises.
 */
export async function guestResult(env: Env, guestId: number) {
  const at = await announcedAt(env);
  if (!at) return {};
  const s = await standings(env);
  const teams = s.teams.filter((x) => x.score !== null && x.players.length > 0);
  return {
    result: {
      announced_at: at,
      teams,
      winner_team_ids: teams.filter((x) => x.winner).map((x) => x.id),
      my_team_id: teams.find((x) => x.players.some((p) => p.id === guestId))?.id ?? null,
    },
  };
}

function parseScore(v: unknown): number | null {
  if (v === null) return null;
  if (!Number.isInteger(v) || (v as number) < SCORE_MIN || (v as number) > SCORE_MAX) throw new HttpError(400, "Skriv inn poengsummen som et helt tall");
  return v as number;
}

export const golfScoreRoutes: Route[] = [
  ["GET", "/golf/admin/scores", async (ctx: Ctx) => (requireHost(ctx), { scores: await hostScores(ctx.env) })],
  [
    "POST",
    "/golf/admin/scores/:team",
    async (ctx) => {
      // Sluttscoren til ett lag. score: null fjerner den.
      requireHost(ctx);
      const team = Number(ctx.params.team);
      const exists = await ctx.env.DB.prepare("SELECT 1 FROM golf_teams WHERE id = ?").bind(team).first();
      if (!exists) throw new HttpError(404, "Fant ikke laget");
      const b = await body<{ score?: unknown }>(ctx.req);
      if (b.score === undefined) throw new HttpError(400, "Skriv inn poengsummen");
      const score = parseScore(b.score);
      if (score === null) {
        await ctx.env.DB.prepare("DELETE FROM golf_team_scores WHERE team_id = ?").bind(team).run();
      } else {
        await ctx.env.DB.prepare(
          `INSERT INTO golf_team_scores (team_id, score, updated_at) VALUES (?1, ?2, ?3)
           ON CONFLICT (team_id) DO UPDATE SET score = ?2, updated_at = ?3`,
        )
          .bind(team, score, now())
          .run();
      }
      return { scores: await hostScores(ctx.env) };
    },
  ],
  [
    "POST",
    "/golf/admin/winner",
    async (ctx) => {
      // Kårer vinneren: resultatlisten blir synlig for de som har sagt ja, og bare de får varsel.
      // on: false trekker kåringen tilbake uten varsel. test: true varsler bare verten.
      const host = requireHost(ctx);
      const b = await body<{ on?: unknown; test?: unknown }>(ctx.req);
      const s = await standings(ctx.env);
      if (b.on !== false && s.winner_team_ids.length === 0) throw new HttpError(400, "Skriv inn scoren til lagene først");
      const alert = { title: "Vinneren er kåret 🏆", body: "Se hvilket lag som ble friskest." };
      if (b.test === true) {
        ctx.waitUntil(sendPush(ctx.env, [host.id], { ...alert, body: "Prøve: bare du fikk dette varselet." }, { data: { tab: "golf_admin" } }));
        return { scores: await hostScores(ctx.env), test: true };
      }
      if (b.on === false) {
        await ctx.env.DB.prepare("UPDATE golf_info SET winner_announced_at = NULL WHERE id = 1").run();
        return { scores: await hostScores(ctx.env) };
      }
      const was = await announcedAt(ctx.env);
      if (!was) {
        await ctx.env.DB.prepare("UPDATE golf_info SET winner_announced_at = ? WHERE id = 1").bind(now()).run();
        const hosts = new Set(await hostIds(ctx.env));
        const ids = (await ctx.env.DB.prepare("SELECT guest_id FROM golf_invites WHERE status = 'accepted'").all<{ guest_id: number }>()).results
          .map((x) => x.guest_id)
          .filter((id) => !hosts.has(id));
        ctx.waitUntil(sendPush(ctx.env, ids, alert, { important: true, data: { tab: "golf" } }));
      }
      return { scores: await hostScores(ctx.env) };
    },
  ],
];
