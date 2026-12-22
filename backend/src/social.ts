// Wall (tekst, bilder, video og kommentarer) og Minner (bilde og tekst fra et år gjesten velger, eller uten årstall).

import { deleteUnused } from "./minnebok";
import { sendPush } from "./push";
import { type Ctx, type GuestRow, type Route, HttpError, body, newToken, now, photoUrl, requireMe, text } from "./util";

export const MEDIA_TYPES: Record<string, { ext: string; kind: "image" | "video" }> = {
  "image/jpeg": { ext: "jpg", kind: "image" },
  "image/png": { ext: "png", kind: "image" },
  "image/heic": { ext: "heic", kind: "image" },
  "video/mp4": { ext: "mp4", kind: "video" },
  "video/quicktime": { ext: "mov", kind: "video" },
};
export const MAX_IMAGE_BYTES = 15 * 1024 * 1024;
export const MAX_VIDEO_BYTES = 95 * 1024 * 1024;
export const MAX_COMMENT = 1000;
export const FIRST_YEAR = 1976;
export const LAST_YEAR = 2027;

/**
 * Opptakstid og lengde fra appen (X-Taken-At, X-Duration), til minnefilmen. Appen leser dem
 * fra filen før den komprimeres. Ugyldige verdier ignoreres; opplastingen skal aldri stoppe
 * fordi metadata mangler.
 */
async function saveMediaMeta(ctx: Ctx, key: string, kind: "image" | "video") {
  const takenRaw = ctx.req.headers.get("x-taken-at");
  const taken = takenRaw ? new Date(takenRaw) : null;
  // Fra 1900 til et døgn frem (klokka på telefonen kan gå litt feil).
  const takenAt = taken && !isNaN(taken.getTime()) && taken.getUTCFullYear() >= 1900 && taken.getTime() < Date.now() + 86_400_000
    ? taken.toISOString().replace(/\.\d{3}Z$/, "Z")
    : null;
  const dur = Number(ctx.req.headers.get("x-duration"));
  const duration = kind === "video" && Number.isFinite(dur) && dur > 0 && dur < 3600 ? Math.round(dur * 10) / 10 : null;
  if (takenAt === null && duration === null) return;
  await ctx.env.DB.prepare("INSERT INTO media_meta (media_key, taken_at, duration, uploader_id, created_at) VALUES (?, ?, ?, ?, ?)")
    .bind(key, takenAt, duration, ctx.me?.id ?? null, now())
    .run();
}

/** Bilde eller video som allerede er lastet opp med POST /media. */
export async function mediaRef(ctx: Ctx, key: unknown): Promise<{ key: string; kind: string } | null> {
  if (key === undefined || key === null || key === "") return null;
  if (typeof key !== "string" || !/^[0-9a-f]{32}\.(jpg|png|heic|mp4|mov)$/.test(key)) throw new HttpError(400, "Ugyldig media");
  const head = await ctx.env.MEDIA.head(key);
  if (!head) throw new HttpError(400, "Fant ikke filen. Last opp på nytt.");
  return { key, kind: /\.(mp4|mov)$/.test(key) ? "video" : "image" };
}

const mediaUrl = (key: string | null) => (key ? `/media/${key}` : null);

type CommentRow = { id: number; post_id: number; guest_id: number; text: string; created_at: string; author: string; author_photo_key?: string | null };

/** Kommentaren slik appen får den. Verten kan slette alle, gjester bare sine egne. */
const publicComment = (c: CommentRow, me: GuestRow) => ({
  id: c.id,
  post_id: c.post_id,
  text: c.text,
  created_at: c.created_at,
  author: c.author,
  author_photo_url: photoUrl(c.author_photo_key),
  mine: c.guest_id === me.id,
  can_delete: c.guest_id === me.id || !!me.is_host,
});

export const socialRoutes: Route[] = [
  // ---------- media ----------
  [
    "POST",
    "/media",
    async (ctx) => {
      requireMe(ctx);
      const type = (ctx.req.headers.get("content-type") ?? "").split(";")[0].trim().toLowerCase();
      const t = MEDIA_TYPES[type];
      if (!t) throw new HttpError(415, "Bare bilder (JPEG, PNG, HEIC) og video (MP4, MOV)");
      const max = t.kind === "video" ? MAX_VIDEO_BYTES : MAX_IMAGE_BYTES;
      const len = Number(ctx.req.headers.get("content-length") ?? 0);
      if (len > max) throw new HttpError(413, `Filen er for stor (maks ${max / 1024 / 1024} MB)`);
      const data = await ctx.req.arrayBuffer();
      if (data.byteLength === 0) throw new HttpError(400, "Tom fil");
      if (data.byteLength > max) throw new HttpError(413, `Filen er for stor (maks ${max / 1024 / 1024} MB)`);
      const key = `${newToken(16)}.${t.ext}`;
      await ctx.env.MEDIA.put(key, data, { httpMetadata: { contentType: type } });
      await saveMediaMeta(ctx, key, t.kind);
      return { key, kind: t.kind, url: mediaUrl(key) };
    },
  ],

  // ---------- wall ----------
  [
    "GET",
    "/posts",
    async (ctx) => {
      const me = requireMe(ctx);
      const r = await ctx.env.DB.prepare(
        `SELECT p.*, g.name AS author, g.photo_key AS author_photo_key,
           (SELECT COUNT(*) FROM post_likes l WHERE l.post_id = p.id) AS likes,
           EXISTS (SELECT 1 FROM post_likes l WHERE l.post_id = p.id AND l.guest_id = ?) AS liked
         FROM posts p JOIN guests g ON g.id = p.guest_id
         ORDER BY p.pinned DESC, p.created_at DESC, p.id DESC LIMIT 200`,
      )
        .bind(me.id)
        .all<Record<string, unknown>>();
      const ids = r.results.map((p) => p.id as number);
      const byPost = new Map<number, ReturnType<typeof publicComment>[]>();
      if (ids.length > 0) {
        const c = await ctx.env.DB.prepare(
          `SELECT c.*, g.name AS author, g.photo_key AS author_photo_key FROM post_comments c JOIN guests g ON g.id = c.guest_id
           WHERE c.post_id IN (SELECT id FROM posts ORDER BY pinned DESC, created_at DESC, id DESC LIMIT 200)
           ORDER BY c.created_at, c.id`,
        ).all<CommentRow>();
        for (const row of c.results) {
          const list = byPost.get(row.post_id) ?? [];
          list.push(publicComment(row, me));
          byPost.set(row.post_id, list);
        }
      }
      return {
        posts: r.results.map((p) => ({
          ...p,
          pinned: !!p.pinned,
          liked: !!p.liked,
          media_url: mediaUrl(p.media_key as string | null),
          author_photo_url: photoUrl(p.author_photo_key as string | null),
          mine: p.guest_id === me.id,
          comments: byPost.get(p.id as number) ?? [],
        })),
      };
    },
  ],
  [
    "POST",
    "/posts",
    async (ctx) => {
      const me = requireMe(ctx);
      const b = await body<{ text?: string; media_key?: string }>(ctx.req);
      const media = await mediaRef(ctx, b.media_key);
      const t = text(b.text, "Tekst", 2000, !media);
      const p = await ctx.env.DB.prepare("INSERT INTO posts (guest_id, text, media_key, media_type, created_at) VALUES (?, ?, ?, ?, ?) RETURNING *")
        .bind(me.id, t, media?.key ?? null, media?.kind ?? null, now())
        .first<Record<string, unknown>>();
      return { post: { ...p, author: me.name, author_photo_url: photoUrl(me.photo_key), likes: 0, liked: false, pinned: false, mine: true, media_url: mediaUrl(media?.key ?? null), comments: [] } };
    },
  ],
  [
    "POST",
    "/posts/:id/like",
    async (ctx) => {
      const me = requireMe(ctx);
      const id = Number(ctx.params.id);
      const del = await ctx.env.DB.prepare("DELETE FROM post_likes WHERE post_id = ? AND guest_id = ?").bind(id, me.id).run();
      if (del.meta.changes === 0) {
        await ctx.env.DB.prepare("INSERT OR IGNORE INTO post_likes (post_id, guest_id) VALUES (?, ?)").bind(id, me.id).run();
      }
      const n = await ctx.env.DB.prepare("SELECT COUNT(*) AS n FROM post_likes WHERE post_id = ?").bind(id).first<{ n: number }>();
      return { liked: del.meta.changes === 0, likes: n?.n ?? 0 };
    },
  ],
  [
    "POST",
    "/posts/:id/pin",
    async (ctx) => {
      const me = requireMe(ctx);
      if (!me.is_host) throw new HttpError(403, "Bare for verten");
      const b = await body<{ pinned?: boolean }>(ctx.req);
      await ctx.env.DB.prepare("UPDATE posts SET pinned = ? WHERE id = ?").bind(b.pinned ? 1 : 0, Number(ctx.params.id)).run();
      return { ok: true };
    },
  ],
  [
    "DELETE",
    "/posts/:id",
    async (ctx) => {
      const me = requireMe(ctx);
      const p = await ctx.env.DB.prepare("SELECT guest_id, media_key FROM posts WHERE id = ?")
        .bind(Number(ctx.params.id))
        .first<{ guest_id: number; media_key: string | null }>();
      if (!p) throw new HttpError(404, "Fant ikke innlegget");
      if (p.guest_id !== me.id && !me.is_host) throw new HttpError(403, "Du kan bare slette dine egne innlegg");
      const id = Number(ctx.params.id);
      // Kommentarene slettes eksplisitt også, ikke bare via ON DELETE CASCADE.
      await ctx.env.DB.batch([
        ctx.env.DB.prepare("DELETE FROM post_comments WHERE post_id = ?").bind(id),
        ctx.env.DB.prepare("DELETE FROM post_likes WHERE post_id = ?").bind(id),
        ctx.env.DB.prepare("DELETE FROM posts WHERE id = ?").bind(id),
      ]);
      if (p.media_key) await deleteUnused(ctx, [p.media_key]);
      return { ok: true };
    },
  ],

  // ---------- kommentarer ----------
  [
    "POST",
    "/posts/:id/comments",
    async (ctx) => {
      const me = requireMe(ctx);
      const postId = Number(ctx.params.id);
      const post = await ctx.env.DB.prepare("SELECT id, guest_id, text FROM posts WHERE id = ?")
        .bind(postId)
        .first<{ id: number; guest_id: number; text: string }>();
      if (!post) throw new HttpError(404, "Fant ikke innlegget");
      const b = await body<{ text?: string }>(ctx.req);
      const t = text(b.text, "Kommentaren", MAX_COMMENT);
      const c = await ctx.env.DB.prepare("INSERT INTO post_comments (post_id, guest_id, text, created_at) VALUES (?, ?, ?, ?) RETURNING *")
        .bind(postId, me.id, t, now())
        .first<CommentRow>();
      if (post.guest_id !== me.id) {
        ctx.waitUntil(
          sendPush(
            ctx.env,
            [post.guest_id],
            { title: `${me.name.split(" ")[0]} kommenterte innlegget ditt`, body: t },
            { data: { tab: "wall", post_id: postId } },
          ),
        );
      }
      return { comment: publicComment({ ...c!, author: me.name, author_photo_key: me.photo_key }, me) };
    },
  ],
  [
    "DELETE",
    "/comments/:id",
    async (ctx) => {
      const me = requireMe(ctx);
      const c = await ctx.env.DB.prepare("SELECT guest_id FROM post_comments WHERE id = ?").bind(Number(ctx.params.id)).first<{ guest_id: number }>();
      if (!c) throw new HttpError(404, "Fant ikke kommentaren");
      if (c.guest_id !== me.id && !me.is_host) throw new HttpError(403, "Du kan bare slette dine egne kommentarer");
      await ctx.env.DB.prepare("DELETE FROM post_comments WHERE id = ?").bind(Number(ctx.params.id)).run();
      return { ok: true };
    },
  ],

  // ---------- minner ----------
  [
    "GET",
    "/memories",
    async (ctx) => {
      const me = requireMe(ctx);
      const r = await ctx.env.DB.prepare(
        "SELECT m.*, g.name AS author, g.photo_key AS author_photo_key FROM memories m JOIN guests g ON g.id = m.guest_id ORDER BY m.year IS NULL, m.year, m.created_at",
      ).all<Record<string, unknown>>();
      return {
        first_year: FIRST_YEAR,
        last_year: LAST_YEAR,
        memories: r.results.map((m) => ({
          ...m,
          media_url: mediaUrl(m.media_key as string | null),
          author_photo_url: photoUrl(m.author_photo_key as string | null),
          mine: m.guest_id === me.id,
        })),
      };
    },
  ],
  [
    "POST",
    "/memories",
    async (ctx) => {
      const me = requireMe(ctx);
      const b = await body<{ year?: number | null; text?: string; media_key?: string }>(ctx.req);
      // Uten årstall (null eller utelatt) er lov. Da vises minnet bare under «Alle».
      const year = b.year === undefined || b.year === null ? null : Number(b.year);
      if (year !== null && (!Number.isInteger(year) || year < FIRST_YEAR || year > LAST_YEAR))
        throw new HttpError(400, `Velg et år mellom ${FIRST_YEAR} og ${LAST_YEAR}, eller ingen årstall`);
      const media = await mediaRef(ctx, b.media_key);
      const t = text(b.text, "Tekst", 2000, !media);
      const m = await ctx.env.DB.prepare("INSERT INTO memories (guest_id, year, text, media_key, media_type, created_at) VALUES (?, ?, ?, ?, ?, ?) RETURNING *")
        .bind(me.id, year, t, media?.key ?? null, media?.kind ?? null, now())
        .first<Record<string, unknown>>();
      return { memory: { ...m, author: me.name, author_photo_url: photoUrl(me.photo_key), mine: true, media_url: mediaUrl(media?.key ?? null) } };
    },
  ],
  [
    "DELETE",
    "/memories/:id",
    async (ctx) => {
      const me = requireMe(ctx);
      const m = await ctx.env.DB.prepare("SELECT guest_id, media_key FROM memories WHERE id = ?")
        .bind(Number(ctx.params.id))
        .first<{ guest_id: number; media_key: string | null }>();
      if (!m) throw new HttpError(404, "Fant ikke minnet");
      if (m.guest_id !== me.id && !me.is_host) throw new HttpError(403, "Du kan bare slette dine egne minner");
      await ctx.env.DB.prepare("DELETE FROM memories WHERE id = ?").bind(Number(ctx.params.id)).run();
      if (m.media_key) await deleteUnused(ctx, [m.media_key]);
      return { ok: true };
    },
  ],
];

/**
 * GET /media/:key svarer med filen. Nøklene er tilfeldige (128 bit) og kan ikke gjettes,
 * så AsyncImage/AVPlayer kan hente dem uten innloggingshode. Støtter Range for video.
 */
export async function serveMedia(env: Ctx["env"], req: Request, key: string): Promise<Response> {
  if (!/^[0-9a-f]{32}\.(jpg|png|heic|mp4|mov)$/.test(key)) return new Response("Not found", { status: 404 });
  const range = req.headers.get("range");
  const m = range?.match(/^bytes=(\d+)-(\d*)$/);
  const obj = await env.MEDIA.get(key, m ? { range: { offset: Number(m[1]), length: m[2] ? Number(m[2]) - Number(m[1]) + 1 : undefined } } : undefined);
  if (!obj) return new Response("Not found", { status: 404 });
  const headers = new Headers({
    "content-type": obj.httpMetadata?.contentType ?? "application/octet-stream",
    "cache-control": "public, max-age=31536000, immutable",
    "accept-ranges": "bytes",
  });
  if (m && "range" in obj && obj.range) {
    const r = obj.range as { offset: number; length: number };
    headers.set("content-range", `bytes ${r.offset}-${r.offset + r.length - 1}/${obj.size}`);
    headers.set("content-length", String(r.length));
    return new Response(obj.body, { status: 206, headers });
  }
  headers.set("content-length", String(obj.size));
  return new Response(obj.body, { headers });
}
