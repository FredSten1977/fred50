export interface Env {
  DB: D1Database;
  MEDIA: R2Bucket;
  /** Maks innloggingsforsøk per IP (wrangler.toml [[ratelimits]]). Mangler lokalt og i tester. */
  AUTH_LIMITER?: RateLimit;
  SPOTIFY_CLIENT_ID?: string;
  SPOTIFY_CLIENT_SECRET?: string;
  // Pushvarsler (APNs). Uten disse sendes ingen varsler.
  APNS_KEY?: string; // innholdet i AuthKey_XXXX.p8
  APNS_KEY_ID?: string;
  APNS_TEAM_ID?: string;
  APNS_TOPIC?: string;
}

export interface GuestRow {
  id: number;
  code: string;
  name: string;
  plus_one: number;
  is_host: number;
  is_toastmaster: number;
  rsvp: string;
  /** Vertens beskrivelse av gjesten (migrering 0009). */
  bio?: string;
  /** Profilbilde gjesten har lastet opp (migrering 0010). */
  photo_key?: string | null;
  /** Bygget gjesten sist brukte appen med (migrering 0025). */
  app_build?: number | null;
  created_at: string;
}

export class HttpError extends Error {
  constructor(
    readonly status: number,
    message: string,
  ) {
    super(message);
  }
}

export type Ctx = {
  env: Env;
  req: Request;
  url: URL;
  params: Record<string, string>;
  me: GuestRow | null;
  /** Jobb som får fullføre etter at svaret er sendt (f.eks. pushvarsler). */
  waitUntil: (p: Promise<unknown>) => void;
};
export type Handler = (ctx: Ctx) => Promise<unknown>;
export type Route = [method: string, path: string, handler: Handler];

export const now = () => new Date().toISOString().replace(/\.\d{3}Z$/, "Z");

export function newToken(bytes = 32): string {
  const b = crypto.getRandomValues(new Uint8Array(bytes));
  return Array.from(b, (x) => x.toString(16).padStart(2, "0")).join("");
}

export function json(data: unknown, status = 200): Response {
  return new Response(JSON.stringify(data), {
    status,
    headers: { "content-type": "application/json; charset=utf-8", "access-control-allow-origin": "*" },
  });
}

export async function body<T = Record<string, unknown>>(req: Request): Promise<T> {
  try {
    return (await req.json()) as T;
  } catch {
    throw new HttpError(400, "Ugyldig JSON");
  }
}

export function requireMe(ctx: Ctx): GuestRow {
  if (!ctx.me) throw new HttpError(401, "Du må logge inn");
  return ctx.me;
}

export function requireHost(ctx: Ctx): GuestRow {
  const me = requireMe(ctx);
  if (!me.is_host) throw new HttpError(403, "Bare for verten");
  return me;
}

export function text(v: unknown, field: string, max = 2000, required = true): string {
  const s = typeof v === "string" ? v.trim() : "";
  if (required && !s) throw new HttpError(400, `${field} mangler`);
  if (s.length > max) throw new HttpError(400, `${field} er for lang (maks ${max} tegn)`);
  return s;
}

export async function sessionGuest(env: Env, req: Request): Promise<GuestRow | null> {
  const auth = req.headers.get("authorization") ?? "";
  const token = auth.startsWith("Bearer ") ? auth.slice(7) : null;
  if (!token) return null;
  return env.DB.prepare("SELECT g.* FROM sessions s JOIN guests g ON g.id = s.guest_id WHERE s.token = ?").bind(token).first<GuestRow>();
}

/** Adressen til et profilbilde, eller null. Samme /media/-adresse som bilder i Wall. */
export const photoUrl = (key: string | null | undefined) => (key ? `/media/${key}` : null);

export function publicGuest(g: GuestRow, withCode = false) {
  return {
    id: g.id,
    name: g.name,
    plus_one: !!g.plus_one,
    is_host: !!g.is_host,
    is_toastmaster: !!g.is_toastmaster,
    rsvp: g.rsvp,
    bio: g.bio ?? "",
    photo_url: photoUrl(g.photo_key),
    ...(withCode ? { code: g.code } : {}),
  };
}

/** Maks forsøk per IP-adresse. Uten AUTH_LIMITER (lokalt og i tester) er det ingen grense. */
export async function rateLimit(ctx: Ctx, action: string): Promise<void> {
  const limiter = ctx.env.AUTH_LIMITER;
  if (!limiter) return;
  const ip = ctx.req.headers.get("cf-connecting-ip") ?? "ukjent";
  const { success } = await limiter.limit({ key: `${action}:${ip}` });
  if (!success) throw new HttpError(429, "For mange forsøk. Vent et minutt og prøv igjen.");
}
