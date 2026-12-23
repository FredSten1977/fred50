import { beforeEach, describe, expect, it } from "vitest";
import { type TestApp, createApp } from "./helpers/worker";

const HOST = "5050";
const KARI = "2404";

let app: TestApp;
beforeEach(() => {
  app = createApp();
  app.sql.exec(`INSERT INTO guests (code, name, plus_one, created_at) VALUES ('${KARI}', 'Kari Nordmann', 0, 'x')`);
});

async function token(code: string) {
  return (await app.call("POST", "/login", { body: { code } })).json.token as string;
}
const build = (n: number) => ({ "x-app-build": String(n) });

describe("eldste tillatte bygg", () => {
  it("er av som standard, og kan leses uten innlogging", async () => {
    const r = await app.call("GET", "/app/version");
    expect(r.status).toBe(200);
    expect(r.json).toEqual({ min_build: null, testflight_url: "https://testflight.apple.com/join/bbCuApZf" });
  });

  it("bare verten kan sette grensen", async () => {
    const kari = await token(KARI);
    expect((await app.call("POST", "/app/min-build", { token: kari, body: { min_build: 35 }, headers: build(35) })).status).toBe(403);
    expect((await app.call("POST", "/app/min-build", { body: { min_build: 35 } })).status).toBe(401);
    expect((await app.call("GET", "/app/builds", { token: kari })).status).toBe(403);
  });

  it("verten setter og skrur av grensen", async () => {
    const host = await token(HOST);
    const r = await app.call("POST", "/app/min-build", { token: host, body: { min_build: 35 }, headers: build(36) });
    expect(r.status).toBe(200);
    expect((await app.call("GET", "/app/version")).json.min_build).toBe(35);
    expect((await app.call("POST", "/app/min-build", { token: host, body: { min_build: null } })).json.min_build).toBeNull();
    expect((await app.call("GET", "/app/version")).json.min_build).toBeNull();
  });

  it("verten kan ikke sperre seg selv ute", async () => {
    const host = await token(HOST);
    const tooNew = await app.call("POST", "/app/min-build", { token: host, body: { min_build: 40 }, headers: build(35) });
    expect(tooNew.status).toBe(400);
    expect(tooNew.json.error).toContain("bygg 35");
    // Uten byggnummer (gammelt bygg) kan grensen ikke settes.
    expect((await app.call("POST", "/app/min-build", { token: host, body: { min_build: 35 } })).status).toBe(400);
    expect((await app.call("POST", "/app/min-build", { token: host, body: { min_build: "35" }, headers: build(35) })).status).toBe(400);
    expect((await app.call("GET", "/app/version")).json.min_build).toBeNull();
  });

  it("husker hvilket bygg gjestene bruker", async () => {
    const kari = await token(KARI);
    await app.call("GET", "/me", { token: kari, headers: build(35) });
    const host = await token(HOST);
    const r = await app.call("GET", "/app/builds", { token: host, headers: build(36) });
    expect(r.json.my_build).toBe(36);
    const k = r.json.guests.find((g: { name: string }) => g.name === "Kari Nordmann");
    expect(k.app_build).toBe(35);
    expect(r.json.guests.some((g: { app_build: number | null }) => g.app_build === null)).toBe(true);
    // Verten er ikke med i listen.
    expect(r.json.guests.every((g: { name: string }) => !g.name.startsWith("Fredrik"))).toBe(true);
  });
});
