import { type Ctx, type Env, type Route, HttpError, body, now, requireHost } from "./util";

/** Gjestelenken i TestFlight. Knappen på «Du må oppdatere»-skjermen åpner den. */
export const TESTFLIGHT_URL = "https://testflight.apple.com/join/bbCuApZf";

const MIN_BUILD_KEY = "min_build";

/** Byggnummeret appen sender i X-App-Build, eller null (eldre bygg sender ingenting). */
export function appBuild(req: Request): number | null {
  const raw = req.headers.get("x-app-build");
  if (!raw || !/^\d{1,6}$/.test(raw)) return null;
  return Number(raw);
}

export async function minBuild(env: Env): Promise<number | null> {
  const v = await env.DB.prepare("SELECT value FROM app_settings WHERE key = ?").bind(MIN_BUILD_KEY).first<string>("value");
  return v ? Number(v) : null;
}

/** Husker hvilket bygg gjesten bruker, bare når det har endret seg (ingen skriving per forespørsel). */
export async function rememberBuild(ctx: Ctx): Promise<void> {
  const build = appBuild(ctx.req);
  if (!ctx.me || build === null || ctx.me.app_build === build) return;
  await ctx.env.DB.prepare("UPDATE guests SET app_build = ?, app_seen_at = ? WHERE id = ?").bind(build, now(), ctx.me.id).run();
}

export const appVersionRoutes: Route[] = [
  // Åpen, uten innlogging: også gjester som ikke er logget inn skal få beskjed.
  ["GET", "/app/version", async (ctx) => ({ min_build: await minBuild(ctx.env), testflight_url: TESTFLIGHT_URL })],

  // Verten ser hvilket bygg hver gjest sist brukte.
  [
    "GET",
    "/app/builds",
    async (ctx) => {
      requireHost(ctx);
      const { results } = await ctx.env.DB.prepare(
        "SELECT id, name, app_build, app_seen_at FROM guests WHERE is_host = 0 ORDER BY app_build IS NULL, app_build DESC, name",
      ).all<{ id: number; name: string; app_build: number | null; app_seen_at: string | null }>();
      return { min_build: await minBuild(ctx.env), my_build: appBuild(ctx.req), guests: results };
    },
  ],

  // Verten setter eldste tillatte bygg, eller null for å skru av.
  [
    "POST",
    "/app/min-build",
    async (ctx) => {
      requireHost(ctx);
      const b = await body<{ min_build?: unknown }>(ctx.req);
      const v = b.min_build;
      if (v === null || v === undefined) {
        await ctx.env.DB.prepare("DELETE FROM app_settings WHERE key = ?").bind(MIN_BUILD_KEY).run();
        return { min_build: null };
      }
      if (typeof v !== "number" || !Number.isInteger(v) || v < 1 || v > 999999) throw new HttpError(400, "Ugyldig byggnummer");
      // Verten skal aldri kunne sperre seg selv ute: grensen kan ikke være nyere enn bygget verten har.
      const mine = appBuild(ctx.req);
      if (mine === null) throw new HttpError(400, "Oppdater appen din først, så vi vet hvilket bygg du har");
      if (v > mine) throw new HttpError(400, `Du har selv bygg ${mine}. Grensen kan ikke være nyere enn det.`);
      await ctx.env.DB.prepare(
        "INSERT INTO app_settings (key, value, updated_at) VALUES (?, ?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at",
      )
        .bind(MIN_BUILD_KEY, String(v), now())
        .run();
      return { min_build: v };
    },
  ],
];
