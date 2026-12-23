import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { sendPush } from "../src/push";
import { type TestApp, createApp } from "./helpers/worker";

const HOST = "5050";
const KARI = "2404";
const GOOD = "ab".repeat(32);
const GONE = "cd".repeat(32);

let app: TestApp;
let logs: string[];
beforeEach(async () => {
  const { generateKeyPairSync } = await import("node:crypto");
  const pem = generateKeyPairSync("ec", { namedCurve: "P-256" }).privateKey.export({ type: "pkcs8", format: "pem" }).toString();
  app = createApp({ APNS_KEY: pem, APNS_KEY_ID: "K", APNS_TEAM_ID: "T", APNS_TOPIC: "no.test" });
  app.sql.exec(`INSERT INTO guests (code, name, plus_one, created_at) VALUES ('${KARI}', 'Kari Nordmann', 1, 'x')`);
  logs = [];
  const keep = (...a: unknown[]) => void logs.push(a.map(String).join(" "));
  vi.spyOn(console, "log").mockImplementation(keep);
  vi.spyOn(console, "error").mockImplementation(keep);
});
afterEach(() => vi.restoreAllMocks());

const events = () => logs.map((l) => JSON.parse(l));

describe("logging av push-tokens", () => {
  it("logger registrering uten hele tokenet", async () => {
    const kari = await app.login(KARI);
    await app.call("POST", "/devices", { token: kari, body: { token: GOOD, environment: "production" } });
    await app.call("POST", "/devices", { token: kari, body: { token: GOOD, environment: "production" } });
    const host = await app.login(HOST);
    await app.call("POST", "/devices", { token: host, body: { token: GOOD, environment: "production" } });
    expect(events().map((e) => [e.push, e.state, e.token])).toEqual([
      ["registered", "new", "…ababab"],
      ["registered", "refreshed", "…ababab"],
      ["registered", expect.stringMatching(/^moved_from_\d+$/), "…ababab"],
    ]);
    expect(logs.join("\n")).not.toContain(GOOD);
  });

  it("logger ugyldige tokens som avvises", async () => {
    const kari = await app.login(KARI);
    expect((await app.call("POST", "/devices", { token: kari, body: { token: "xyz" } })).status).toBe(400);
    expect(events()[0]).toMatchObject({ push: "register_rejected", length: 3 });
  });

  it("logger sletting og andre feil fra Apple, og en oppsummering", async () => {
    const kari = await app.login(KARI);
    const host = await app.login(HOST);
    await app.call("POST", "/devices", { token: kari, body: { token: GOOD, environment: "production" } });
    await app.call("POST", "/devices", { token: host, body: { token: GONE, environment: "production" } });
    vi.stubGlobal(
      "fetch",
      vi.fn(async (url: string) =>
        url.endsWith(GONE) ? new Response('{"reason":"Unregistered"}', { status: 410 }) : new Response(""),
      ),
    );
    logs.length = 0;
    await sendPush(app.env, null, { title: "Hei", body: "Test" });
    const e = events();
    expect(e).toContainEqual(expect.objectContaining({ push: "token_deleted", status: 410, token: "…cdcdcd", reason: '{"reason":"Unregistered"}' }));
    expect(e).toContainEqual({ push: "sent", title: "Hei", devices: 2, ok: 1, failed: 1 });
    expect(logs.join("\n")).not.toContain(GONE);
    expect(app.sql.prepare("SELECT count(*) AS n FROM device_tokens").get()).toEqual({ n: 1 });

    vi.stubGlobal("fetch", vi.fn(async () => new Response('{"reason":"DeviceTokenNotForTopic"}', { status: 400 })));
    logs.length = 0;
    await sendPush(app.env, null, { title: "Hei", body: "Test" });
    expect(events()).toContainEqual(expect.objectContaining({ push: "send_failed", status: 400, reason: '{"reason":"DeviceTokenNotForTopic"}' }));
    expect(app.sql.prepare("SELECT count(*) AS n FROM device_tokens").get()).toEqual({ n: 1 });
  });
});
