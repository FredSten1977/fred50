import { type Route, body, now, requireHost, requireMe, text } from "./util";

/** Lengste hilsen vi tar imot (en lang tale er rundt 5 000 tegn). */
export const MAX_GREETING = 10000;

type GreetingRow = { id: number; guest_id: number; text: string; created_at: string; updated_at: string };

/**
 * Hilsener til Fredrik. Hver gjest har én hilsen som de kan skrive om eller trekke.
 * Bare verten får lese hilsenboken; ingen rute gir en gjest andres hilsener.
 */
export const greetingRoutes: Route[] = [
  [
    "GET",
    "/greetings/mine",
    async (ctx) => {
      const me = requireMe(ctx);
      const g = await ctx.env.DB.prepare("SELECT * FROM greetings WHERE guest_id = ?").bind(me.id).first<GreetingRow>();
      return { greeting: g };
    },
  ],
  [
    "POST",
    "/greetings/mine",
    async (ctx) => {
      const me = requireMe(ctx);
      const b = await body<{ text?: string }>(ctx.req);
      const t = text(b.text, "Hilsenen", MAX_GREETING);
      const ts = now();
      const g = await ctx.env.DB.prepare(
        `INSERT INTO greetings (guest_id, text, created_at, updated_at) VALUES (?, ?, ?, ?)
         ON CONFLICT(guest_id) DO UPDATE SET text = excluded.text, updated_at = excluded.updated_at
         RETURNING *`,
      )
        .bind(me.id, t, ts, ts)
        .first<GreetingRow>();
      return { greeting: g };
    },
  ],
  [
    "DELETE",
    "/greetings/mine",
    async (ctx) => {
      const me = requireMe(ctx);
      await ctx.env.DB.prepare("DELETE FROM greetings WHERE guest_id = ?").bind(me.id).run();
      return { ok: true };
    },
  ],
  [
    "GET",
    "/greetings",
    async (ctx) => {
      requireHost(ctx);
      const r = await ctx.env.DB.prepare(
        `SELECT gr.id, gr.text, gr.created_at, gr.updated_at, g.name AS guest_name
         FROM greetings gr JOIN guests g ON g.id = gr.guest_id
         ORDER BY gr.created_at`,
      ).all();
      return { greetings: r.results };
    },
  ],
];
