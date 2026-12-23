// Pushvarsler til iPhone via APNs med token-basert innlogging (.p8-nøkkel),
// samme oppsett som i Bub & Fred-golfappen. Uten APNS_*-hemmelighetene lagres
// enhetene, men ingen varsler sendes.

import { type Env, type Route, HttpError, body, now, requireMe } from "./util";

const b64url = (bytes: Uint8Array) => btoa(String.fromCharCode(...bytes)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
const b64urlText = (s: string) => b64url(new TextEncoder().encode(s));

/** Bare de siste seks tegnene av et enhets-token, så loggen kan kobles til databasen uten å lekke hele tokenet. */
export const tokenTail = (token: string) => `…${token.slice(-6)}`;

/** Én loggrad per hendelse, som JSON, så den kan søkes i Workers Logs. */
function logPush(event: string, fields: Record<string, unknown>) {
  console.log(JSON.stringify({ push: event, ...fields }));
}

let cachedJwt: { token: string; issuedAt: number; keyId: string } | null = null;

async function apnsJwt(env: Env): Promise<string> {
  const issuedAt = Math.floor(Date.now() / 1000);
  if (cachedJwt && cachedJwt.keyId === env.APNS_KEY_ID && issuedAt - cachedJwt.issuedAt < 50 * 60) return cachedJwt.token;
  const pem = env.APNS_KEY!.replace(/-----[^-]+-----/g, "").replace(/\s+/g, "");
  const der = Uint8Array.from(atob(pem), (c) => c.charCodeAt(0));
  const key = await crypto.subtle.importKey("pkcs8", der, { name: "ECDSA", namedCurve: "P-256" }, false, ["sign"]);
  const signed = `${b64urlText(JSON.stringify({ alg: "ES256", kid: env.APNS_KEY_ID }))}.${b64urlText(JSON.stringify({ iss: env.APNS_TEAM_ID, iat: issuedAt }))}`;
  const sig = new Uint8Array(await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, key, new TextEncoder().encode(signed)));
  cachedJwt = { token: `${signed}.${b64url(sig)}`, issuedAt, keyId: env.APNS_KEY_ID! };
  return cachedJwt.token;
}

export function pushConfigured(env: Env): boolean {
  return !!(env.APNS_KEY && env.APNS_KEY_ID && env.APNS_TEAM_ID && env.APNS_TOPIC);
}

/** Sender ett varsel til gjestenes enheter (null = alle). Ugyldige tokens slettes. */
export async function sendPush(
  env: Env,
  guestIds: number[] | null,
  alert: { title: string; body: string },
  opts: { important?: boolean; data?: Record<string, unknown> } = {},
) {
  if (!pushConfigured(env) || guestIds?.length === 0) return;
  const rows = guestIds
    ? await env.DB.prepare(`SELECT token, environment, guest_id FROM device_tokens WHERE guest_id IN (${guestIds.map(() => "?").join(",")})`)
        .bind(...guestIds)
        .all<{ token: string; environment: string; guest_id: number }>()
    : await env.DB.prepare("SELECT token, environment, guest_id FROM device_tokens").all<{ token: string; environment: string; guest_id: number }>();
  if (rows.results.length === 0) {
    logPush("send_none", { title: alert.title, guests: guestIds ?? "all" });
    return;
  }
  const jwt = await apnsJwt(env);
  const aps: Record<string, unknown> = { alert, sound: "default" };
  if (opts.important) aps["interruption-level"] = "time-sensitive";
  const payload = JSON.stringify({ aps, ...opts.data });
  let ok = 0;
  let failed = 0;
  await Promise.all(
    rows.results.map(async ({ token, environment, guest_id }) => {
      const host = environment === "sandbox" ? "api.sandbox.push.apple.com" : "api.push.apple.com";
      const res = await fetch(`https://${host}/3/device/${token}`, {
        method: "POST",
        headers: {
          authorization: `bearer ${jwt}`,
          "apns-topic": env.APNS_TOPIC!,
          "apns-push-type": "alert",
          "apns-priority": "10",
          "content-type": "application/json",
        },
        body: payload,
      });
      if (res.ok) {
        ok++;
        return;
      }
      failed++;
      const reason = await res.text();
      const info = { guest_id, environment, token: tokenTail(token), status: res.status, reason, title: alert.title };
      if (res.status === 410 || (res.status === 400 && reason.includes("BadDeviceToken"))) {
        await env.DB.prepare("DELETE FROM device_tokens WHERE token = ?").bind(token).run();
        logPush("token_deleted", info);
      } else {
        console.error(JSON.stringify({ push: "send_failed", ...info }));
      }
    }),
  );
  logPush("sent", { title: alert.title, devices: rows.results.length, ok, failed });
}

export async function hostIds(env: Env): Promise<number[]> {
  const r = await env.DB.prepare("SELECT id FROM guests WHERE is_host = 1").all<{ id: number }>();
  return r.results.map((x) => x.id);
}

export const pushRoutes: Route[] = [
  [
    "POST",
    "/devices",
    async (ctx) => {
      const me = requireMe(ctx);
      const b = await body<{ token?: string; environment?: string }>(ctx.req);
      const token = (b.token ?? "").trim().toLowerCase();
      if (!/^[0-9a-f]{32,200}$/.test(token)) {
        logPush("register_rejected", { guest_id: me.id, length: token.length });
        throw new HttpError(400, "Ugyldig enhets-token");
      }
      const environment = b.environment === "sandbox" ? "sandbox" : "production";
      const before = await ctx.env.DB.prepare("SELECT guest_id FROM device_tokens WHERE token = ?").bind(token).first<{ guest_id: number }>();
      await ctx.env.DB.prepare(
        `INSERT INTO device_tokens (token, guest_id, environment, updated_at) VALUES (?, ?, ?, ?)
         ON CONFLICT (token) DO UPDATE SET guest_id = excluded.guest_id, environment = excluded.environment, updated_at = excluded.updated_at`,
      )
        .bind(token, me.id, environment, now())
        .run();
      logPush("registered", {
        guest_id: me.id,
        environment,
        token: tokenTail(token),
        state: !before ? "new" : before.guest_id === me.id ? "refreshed" : `moved_from_${before.guest_id}`,
      });
      return { ok: true, push_enabled: pushConfigured(ctx.env) };
    },
  ],
];
