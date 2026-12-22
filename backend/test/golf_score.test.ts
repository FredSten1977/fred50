import { beforeEach, describe, expect, it } from "vitest";
import { type TestApp, createApp } from "./helpers/worker";

// Lagscore og vinner av golf-repair. Viktigst: ingen score eller plassering kommer ut til
// deltakerne før verten kårer vinneren, og høyest poengsum vinner (delt seier ved likt).

const HOST = "5050";
const KARI = "2404";
const OLA = "1111";
const PER = "3333";

let app: TestApp;
const ids = () => {
  const r = app.sql.prepare("SELECT id, code FROM guests").all() as { id: number; code: string }[];
  return Object.fromEntries(r.map((x) => [x.code, x.id]));
};

beforeEach(() => {
  app = createApp();
  app.sql.exec(
    `INSERT INTO guests (code, name, created_at) VALUES ('${KARI}', 'Kari Nordmann', 'x'), ('${OLA}', 'Ola Hansen', 'x'), ('${PER}', 'Per Berg', 'x')`,
  );
});

/** Kari, Ola og Per har sagt ja og står på tre lag. */
async function setup() {
  const host = await app.login(HOST);
  const [kari, ola, per] = await Promise.all([KARI, OLA, PER].map((c) => app.login(c)));
  await app.call("POST", "/golf/admin/invitees", { token: host, body: { guest_ids: [ids()[KARI], ids()[OLA], ids()[PER]] } });
  await app.call("POST", "/golf/admin/send", { token: host });
  for (const t of [kari, ola, per]) await app.call("POST", "/golf/respond", { token: t, body: { answer: "accept", binding_confirmed: true } });
  await app.call("POST", "/golf/admin/teams", {
    token: host,
    body: {
      teams: [
        { id: 1, name: "Gipsen", guest_ids: [ids()[KARI]] },
        { id: 2, name: "", guest_ids: [ids()[OLA]] },
        { id: 3, name: "Krykkene", guest_ids: [ids()[PER]] },
      ],
    },
  });
  return { host, kari, ola, per };
}

const setScore = (host: string, team: number, score: unknown) => app.call("POST", `/golf/admin/scores/${team}`, { token: host, body: { score } });
const guest = async (token: string) => (await app.call("GET", "/golf", { token })).json.golf;

describe("lagscore", () => {
  it("bare verten kan føre score, og bare hele tall for lag som finnes", async () => {
    const { host, kari } = await setup();
    expect((await setScore(kari, 1, 100)).status).toBe(403);
    expect((await setScore(host, 7, 100)).status).toBe(404);
    expect((await setScore(host, 1, 10.5)).status).toBe(400);
    expect((await setScore(host, 1, "100")).status).toBe(400);
    expect((await setScore(host, 1, 100000)).status).toBe(400);
    expect((await app.call("POST", "/golf/admin/scores/1", { token: host, body: {} })).status).toBe(400);

    const r = (await setScore(host, 1, 98)).json.scores;
    expect(r.teams[0]).toMatchObject({ id: 1, name: "Gipsen", score: 98, rank: 1, winner: true });
    expect(r.teams.find((t: { id: number }) => t.id === 2)).toMatchObject({ name: "Lag 2", score: null, rank: null, winner: false });
    // Verten ser scoren også i golf-admin.
    expect((await app.call("GET", "/golf/admin", { token: host })).json.scores.winner_team_ids).toEqual([1]);
    // null fjerner scoren.
    expect((await setScore(host, 1, null)).json.scores.winner_team_ids).toEqual([]);
  });

  it("høyest poengsum vinner, og likt gir delt plass", async () => {
    const { host } = await setup();
    await setScore(host, 1, 101);
    await setScore(host, 2, 110);
    const r = (await setScore(host, 3, 110)).json.scores;
    expect(r.teams.map((t: { id: number; rank: number }) => [t.id, t.rank])).toEqual([[2, 1], [3, 1], [1, 3]]);
    expect(r.winner_team_ids).toEqual([2, 3]);
  });

  it("ingenting vises for deltakerne før vinneren er kåret", async () => {
    const { host, kari, ola } = await setup();
    await setScore(host, 1, 120);
    await setScore(host, 2, 95);
    const before = await guest(kari);
    expect(before.result).toBeUndefined();
    expect(JSON.stringify(before)).not.toMatch(/score|winner|120/);

    expect((await app.call("POST", "/golf/admin/winner", { token: kari, body: {} })).status).toBe(403);
    // En prøve varsler bare verten og viser ingenting.
    expect((await app.call("POST", "/golf/admin/winner", { token: host, body: { test: true } })).json.test).toBe(true);
    expect((await guest(kari)).result).toBeUndefined();

    const r = (await app.call("POST", "/golf/admin/winner", { token: host, body: {} })).json.scores;
    expect(r.announced_at).toBeTruthy();
    const res = (await guest(ola)).result;
    // Lag 3 har ingen score og vises ikke.
    expect(res.teams.map((t: { id: number }) => t.id)).toEqual([1, 2]);
    expect(res.winner_team_ids).toEqual([1]);
    expect(res.my_team_id).toBe(2);
    expect(res.teams[0].players.map((p: { name: string }) => p.name)).toEqual(["Kari Nordmann"]);

    // Trekkes tilbake: skjult igjen.
    await app.call("POST", "/golf/admin/winner", { token: host, body: { on: false } });
    expect((await guest(kari)).result).toBeUndefined();
  });

  it("kan ikke kåre vinner uten score", async () => {
    const { host } = await setup();
    expect((await app.call("POST", "/golf/admin/winner", { token: host, body: {} })).status).toBe(400);
  });
});
