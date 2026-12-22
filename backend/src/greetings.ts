import { mediaRef } from "./social";
import { type Ctx, type Route, HttpError, body, now, requireHost, requireMe, text } from "./util";

/** Lengste hilsen vi tar imot (en lang tale er rundt 5 000 tegn). */
export const MAX_GREETING = 10000;
/** Flest bilder og videoer i én hilsen. */
export const MAX_GREETING_MEDIA = 10;

type GreetingRow = { id: number; guest_id: number; text: string; created_at: string; updated_at: string };
type MediaRow = { greeting_id: number; media_key: string; media_type: string };

/** Bildene og videoene i hilsenene, i rekkefølgen gjesten valgte, gruppert per hilsen. */
async function mediaFor(ctx: Ctx, greetingIds: number[]) {
  const out = new Map<number, { key: string; type: string; url: string }[]>();
  if (greetingIds.length === 0) return out;
  const r = await ctx.env.DB.prepare(
    `SELECT greeting_id, media_key, media_type FROM greeting_media
     WHERE greeting_id IN (${greetingIds.map(() => "?").join(",")}) ORDER BY greeting_id, position`,
  )
    .bind(...greetingIds)
    .all<MediaRow>();
  for (const m of r.results) {
    const list = out.get(m.greeting_id) ?? [];
    list.push({ key: m.media_key, type: m.media_type, url: `/media/${m.media_key}` });
    out.set(m.greeting_id, list);
  }
  return out;
}

async function withMedia(ctx: Ctx, g: GreetingRow | null) {
  if (!g) return null;
  return { ...g, media: (await mediaFor(ctx, [g.id])).get(g.id) ?? [] };
}

/**
 * Sletter filene fra R2, men bare de som ikke brukes noe annet sted (Wall, Minner, profilbilder,
 * skademeldinger eller en annen hilsen). En gjest kan ellers legge ved en annens fil og slette den.
 */
export async function deleteUnused(ctx: Ctx, keys: string[]) {
  for (const key of keys) {
    const used = await ctx.env.DB.prepare(
      `SELECT EXISTS (SELECT 1 FROM greeting_media WHERE media_key = ?1)
           OR EXISTS (SELECT 1 FROM posts WHERE media_key = ?1)
           OR EXISTS (SELECT 1 FROM memories WHERE media_key = ?1)
           OR EXISTS (SELECT 1 FROM guests WHERE photo_key = ?1)
           OR EXISTS (SELECT 1 FROM golf_injuries WHERE media_key = ?1) AS used`,
    )
      .bind(key)
      .first<{ used: number }>();
    if (!used?.used) await ctx.env.MEDIA.delete(key);
  }
}

/**
 * Hilsener til Fredrik. Hver gjest har én hilsen som de kan skrive om eller trekke.
 * Hilsenen kan ha bilder og video (opptil MAX_GREETING_MEDIA), lastet opp med POST /media først.
 * Bare verten får lese hilsenboken; ingen rute gir en gjest andres hilsener.
 */
export const greetingRoutes: Route[] = [
  [
    "GET",
    "/greetings/mine",
    async (ctx) => {
      const me = requireMe(ctx);
      const g = await ctx.env.DB.prepare("SELECT * FROM greetings WHERE guest_id = ?").bind(me.id).first<GreetingRow>();
      return { greeting: await withMedia(ctx, g) };
    },
  ],
  [
    "POST",
    "/greetings/mine",
    async (ctx) => {
      const me = requireMe(ctx);
      const b = await body<{ text?: string; media_keys?: unknown }>(ctx.req);
      const existing = await ctx.env.DB.prepare("SELECT * FROM greetings WHERE guest_id = ?").bind(me.id).first<GreetingRow>();
      const before = existing ? ((await mediaFor(ctx, [existing.id])).get(existing.id) ?? []) : [];

      // Uten media_keys (eldre app) beholdes bildene og videoene som ligger der fra før.
      let media = before.map((m) => ({ key: m.key, kind: m.type }));
      if (b.media_keys !== undefined && b.media_keys !== null) {
        if (!Array.isArray(b.media_keys)) throw new HttpError(400, "Ugyldig media");
        if (b.media_keys.length > MAX_GREETING_MEDIA) throw new HttpError(400, `Maks ${MAX_GREETING_MEDIA} bilder og videoer i en hilsen`);
        if (new Set(b.media_keys).size !== b.media_keys.length) throw new HttpError(400, "Samme fil er lagt ved to ganger");
        media = [];
        for (const key of b.media_keys) {
          const m = await mediaRef(ctx, key);
          if (m) media.push(m);
        }
      }
      const t = text(b.text, "Hilsenen", MAX_GREETING, media.length === 0);

      const ts = now();
      const g = await ctx.env.DB.prepare(
        `INSERT INTO greetings (guest_id, text, created_at, updated_at) VALUES (?, ?, ?, ?)
         ON CONFLICT(guest_id) DO UPDATE SET text = excluded.text, updated_at = excluded.updated_at
         RETURNING *`,
      )
        .bind(me.id, t, ts, ts)
        .first<GreetingRow>();
      await ctx.env.DB.batch([
        ctx.env.DB.prepare("DELETE FROM greeting_media WHERE greeting_id = ?").bind(g!.id),
        ...media.map((m, i) =>
          ctx.env.DB.prepare("INSERT INTO greeting_media (greeting_id, media_key, media_type, position) VALUES (?, ?, ?, ?)").bind(
            g!.id,
            m.key,
            m.kind,
            i,
          ),
        ),
      ]);
      const kept = new Set(media.map((m) => m.key));
      await deleteUnused(ctx, before.map((m) => m.key).filter((k) => !kept.has(k)));
      return { greeting: await withMedia(ctx, g) };
    },
  ],
  [
    "DELETE",
    "/greetings/mine",
    async (ctx) => {
      const me = requireMe(ctx);
      const g = await ctx.env.DB.prepare("SELECT * FROM greetings WHERE guest_id = ?").bind(me.id).first<GreetingRow>();
      if (!g) return { ok: true };
      const keys = ((await mediaFor(ctx, [g.id])).get(g.id) ?? []).map((m) => m.key);
      // Mediaradene slettes eksplisitt også, ikke bare via ON DELETE CASCADE.
      await ctx.env.DB.batch([
        ctx.env.DB.prepare("DELETE FROM greeting_media WHERE greeting_id = ?").bind(g.id),
        ctx.env.DB.prepare("DELETE FROM greetings WHERE id = ?").bind(g.id),
      ]);
      await deleteUnused(ctx, keys);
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
      ).all<{ id: number }>();
      const media = await mediaFor(ctx, r.results.map((g) => g.id));
      return { greetings: r.results.map((g) => ({ ...g, media: media.get(g.id) ?? [] })) };
    },
  ],
];
