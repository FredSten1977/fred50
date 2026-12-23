import { appVersionRoutes, rememberBuild } from "./appversion";
import { blodproveRoutes } from "./blodprove";
import { golfRoutes } from "./golf";
import { golfDischargeRoutes } from "./golf_discharge";
import { golfScoreRoutes } from "./golf_score";
import { greetingRoutes } from "./greetings";
import { legevaktRoutes, openLegevakt } from "./legevakt";
import { filmRoutes } from "./film";
import { memoryBookRoutes } from "./minnebok";
import { partyRoutes } from "./party";
import { pushRoutes } from "./push";
import { serveMedia, socialRoutes } from "./social";
import { playlistRoutes } from "./playlists";
import { speechRoutes } from "./speeches";
import { spotifyRoutes } from "./spotify";
import { type Ctx, type Env, type Route, HttpError, json, sessionGuest } from "./util";

const routes: Route[] = [
  ["GET", "/health", async () => ({ ok: true })],
  ...partyRoutes,
  ...spotifyRoutes,
  ...playlistRoutes,
  ...socialRoutes,
  ...pushRoutes,
  ...speechRoutes,
  ...greetingRoutes,
  ...golfRoutes,
  ...golfDischargeRoutes,
  ...legevaktRoutes,
  ...blodproveRoutes,
  ...golfScoreRoutes,
  ...memoryBookRoutes,
  ...filmRoutes,
  ...appVersionRoutes,
];

const compiled = routes.map(([method, path, handler]) => {
  const names: string[] = [];
  const re = new RegExp("^" + path.replace(/:(\w+)/g, (_, n) => (names.push(n), "([^/]+)")) + "/?$");
  return { method, re, names, handler };
});

export default {
  /** Cron (wrangler.toml): sender «Legevakten er åpen» søndag morgen, én gang. */
  async scheduled(_event: ScheduledController, env: Env, exec: ExecutionContext): Promise<void> {
    exec.waitUntil(openLegevakt(env));
  },

  async fetch(req: Request, env: Env, exec?: ExecutionContext): Promise<Response> {
    const url = new URL(req.url);
    if (req.method === "OPTIONS") {
      return new Response(null, {
        headers: {
          "access-control-allow-origin": "*",
          "access-control-allow-methods": "GET, POST, DELETE, OPTIONS",
          "access-control-allow-headers": "authorization, content-type, x-taken-at, x-duration, x-app-build",
        },
      });
    }
    const media = url.pathname.match(/^\/media\/([^/]+)$/);
    if (media && req.method === "GET") return serveMedia(env, req, media[1]);

    for (const r of compiled) {
      if (r.method !== req.method) continue;
      const m = url.pathname.match(r.re);
      if (!m) continue;
      const params = Object.fromEntries(r.names.map((n, i) => [n, decodeURIComponent(m[i + 1])]));
      const pending: Promise<unknown>[] = [];
      const ctx: Ctx = {
        env,
        req,
        url,
        params,
        me: await sessionGuest(env, req),
        waitUntil: (p) => (exec ? exec.waitUntil(p) : pending.push(p)),
      };
      if (ctx.me) ctx.waitUntil(rememberBuild(ctx).catch((e) => console.error(e)));
      try {
        const out = await r.handler(ctx);
        await Promise.all(pending);
        return out instanceof Response ? out : json(out);
      } catch (e) {
        if (e instanceof HttpError) return json({ error: e.message }, e.status);
        console.error(e);
        return json({ error: "Noe gikk galt" }, 500);
      }
    }
    return json({ error: "Fant ikke siden" }, 404);
  },
};
