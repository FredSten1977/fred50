import { beforeEach, describe, expect, it } from "vitest";
import { type TestApp, createApp } from "./helpers/worker";

// Blodprøven søndag (golf-repair). Viktigst: ingenting om promille, måling eller resepten
// kommer ut til pasientene før verten har åpnet gjetningen eller vist resultatene.

const HOST = "5050";
const KARI = "2404";
const OLA = "1111";
const PER = "3333";

let app: TestApp;
const ids = () => {
  const r = app.sql.prepare("SELECT id, code FROM guests").all() as { id: number; code: string }[];
  return Object.fromEntries(r.map((x) => [x.code, x.id]));
};
const openLegevakt = () => app.sql.exec("UPDATE golf_legevakt SET opens_at = '2020-01-01T00:00:00Z'");
const FORM = { sleep_hours: 3, headache: 4, way_home: "taxi", last_drink: "drink" };

beforeEach(() => {
  app = createApp();
  app.sql.exec(
    `INSERT INTO guests (code, name, created_at) VALUES ('${KARI}', 'Kari Nordmann', 'x'), ('${OLA}', 'Ola Hansen', 'x'), ('${PER}', 'Per Berg', 'x')`,
  );
});

/** Kari, Ola og Per har sagt ja. */
async function team() {
  const host = await app.login(HOST);
  const [kari, ola, per] = await Promise.all([KARI, OLA, PER].map((c) => app.login(c)));
  await app.call("POST", "/golf/admin/invitees", { token: host, body: { guest_ids: [ids()[KARI], ids()[OLA], ids()[PER]] } });
  await app.call("POST", "/golf/admin/send", { token: host });
  for (const t of [kari, ola, per]) await app.call("POST", "/golf/respond", { token: t, body: { answer: "accept", binding_confirmed: true } });
  return { host, kari, ola, per };
}

const guestView = async (token: string) => (await app.call("GET", "/golf", { token })).json.golf.legevakt.blodprove;
const measure = (host: string, code: string, measured: number | null) =>
  app.call("POST", `/golf/admin/blodprove/${ids()[code]}/measure`, { token: host, body: { measured } });

/** Alle nøkler og tekster i et svar, så vi kan sjekke at ingenting røper noe. */
const leaks = (v: unknown) => /promille|guess|measure|prize|resept|mulligan|result|reveal|bet|tipp|‰/i.test(JSON.stringify(v));

describe("blodprøven", () => {
  it("skjemaet krever åpen legevakt og ja, og røper ingenting om promille", async () => {
    const { kari } = await team();
    app.sql.exec(`INSERT INTO guests (code, name, created_at) VALUES ('9999', 'Utenfor', 'x')`);
    const outsider = await app.login("9999");
    expect((await app.call("POST", "/golf/blodprove", { token: kari, body: FORM })).status).toBe(409);
    openLegevakt();
    expect((await app.call("POST", "/golf/blodprove", { token: outsider, body: FORM })).status).toBe(404);
    expect((await app.call("POST", "/golf/blodprove", { token: kari, body: { ...FORM, headache: 6 } })).status).toBe(400);
    expect((await app.call("POST", "/golf/blodprove", { token: kari, body: { ...FORM, way_home: "fly" } })).status).toBe(400);

    const before = await guestView(kari);
    expect(before).toMatchObject({ taken: 0, patients: 3, mine: null });
    expect(leaks(before)).toBe(false);

    const r = (await app.call("POST", "/golf/blodprove", { token: kari, body: FORM })).json.blodprove;
    expect(r.taken).toBe(1);
    expect(r.mine.diagnosis.title).toBe("Akutt festrelatert utmattelse");
    expect(r.mine.lab.map((l: { name: string }) => l.name)).toContain("Søvnunderskudd");
    expect(leaks(r)).toBe(false);
    // Gjetningen er stengt til verten åpner den ved bussdøra.
    expect((await app.call("POST", "/golf/blodprove/guess", { token: kari, body: { guess: 0.5 } })).status).toBe(409);
    expect(leaks(await guestView(kari))).toBe(false);
  });

  it("verten åpner gjetningen, taster målingen, og ingenting vises før han viser det", async () => {
    const { host, kari, ola, per } = await team();
    openLegevakt();
    // Verten tar ikke del i konkurransen her, men kan se alt hele tiden.
    expect((await app.call("POST", "/golf/admin/blodprove/guessing", { token: kari, body: { open: true } })).status).toBe(403);
    await app.call("POST", "/golf/admin/blodprove/guessing", { token: host, body: { open: true } });

    // Nå ser de feltet, selv uten at legevakten er åpen (verten styrer).
    expect((await guestView(kari)).guess_open).toBe(true);
    expect((await app.call("POST", "/golf/blodprove/guess", { token: kari, body: { guess: 6 } })).status).toBe(400);
    for (const [t, g] of [[kari, 0.8], [ola, 0.3], [per, 1.5]] as const) {
      expect((await app.call("POST", "/golf/blodprove/guess", { token: t, body: { guess: g } })).status).toBe(200);
    }
    await measure(host, KARI, 0.75);
    await measure(host, OLA, 1.2);
    const admin = (await measure(host, PER, 0.42)).json.blodprove;
    expect(admin.samples.find((s: { name: string }) => s.name === "Ola Hansen")).toMatchObject({ guess: 0.3, measured: 1.2 });

    // Etter blåsing er gjetningen låst.
    expect((await app.call("POST", "/golf/blodprove/guess", { token: kari, body: { guess: 0.75 } })).status).toBe(409);
    // Før verten viser resultatene: ingen målinger, ingen resept, ingen resultater.
    const hidden = await guestView(kari);
    expect(hidden.mine.guess).toBe(0.8);
    expect(hidden.guess_open).toBe(false);
    expect(hidden.results).toBeUndefined();
    expect(JSON.stringify(hidden)).not.toMatch(/measured":\s*0|mulligan|resept|0[.,]75/i);
    expect(JSON.stringify((await app.call("GET", "/golf", { token: ola })).json)).not.toMatch(/mulligan|1\.2|1,2/);

    await app.call("POST", "/golf/admin/blodprove/prizes", { token: host, body: { prizes: ["Fri drop", "Ett ekstra slag", "Velg tee"] } });
    await app.call("POST", "/golf/admin/blodprove/reveal", { token: host, body: { revealed: true } });
    const shown = await guestView(per);
    expect(shown.revealed).toBe(true);
    // Nærmest først: Kari bommet med 0,05.
    expect(shown.results.map((r: { name: string; miss: number; closest: boolean }) => [r.name, r.miss, r.closest])).toEqual([
      ["Kari Nordmann", 0.05, true],
      ["Ola Hansen", 0.9, false],
      ["Per Berg", 1.08, false],
    ]);
    // De tre med høyest måling får resepten: Ola, Kari, Per.
    const rx = Object.fromEntries(shown.results.map((r: { name: string; prescription: string }) => [r.name, r.prescription]));
    expect(rx).toEqual({ "Ola Hansen": "Fri drop", "Kari Nordmann": "Ett ekstra slag", "Per Berg": "Velg tee" });
    expect(shown.mine.result.diagnosis.title).toBe("Resept utskrevet");
    expect((await guestView(ola)).mine.diagnosis.title).toBe("Laboratoriets rekordholder");
    expect(JSON.stringify(shown)).not.toMatch(/kjør/i);

    // Verten kan skjule igjen (f.eks. etter testing).
    await app.call("POST", "/golf/admin/blodprove/reveal", { token: host, body: { revealed: false } });
    expect((await guestView(per)).results).toBeUndefined();
  });

  it("verten kan rette en feiltasting, og bare pasienter kan måles", async () => {
    const { host } = await team();
    app.sql.exec(`INSERT INTO guests (code, name, created_at) VALUES ('9999', 'Utenfor', 'x')`);
    expect((await measure(host, "9999", 0.5)).status).toBe(404);
    expect((await measure(host, KARI, 9)).status).toBe(400);
    await measure(host, KARI, 0.5);
    const r = (await measure(host, KARI, null)).json.blodprove;
    expect(r.samples.find((s: { name: string }) => s.name === "Kari Nordmann")).toMatchObject({ measured: null, measured_at: null });
    expect(r.results).toEqual([]);
    expect(r.prizes).toEqual(["3 mulligans", "2 mulligans", "1 mulligan"]);
  });

  describe("tippingen", () => {
    const bet = (token: string, code: string | null) =>
      app.call("POST", "/golf/blodprove/bet", { token, body: { guest_id: code === null ? null : ids()[code] } });

    it("er skjult og stengt til verten åpner gjetningen, og man kan ikke tippe seg selv", async () => {
      const { host, kari } = await team();
      openLegevakt();
      expect((await bet(kari, OLA)).status).toBe(409);
      expect(leaks(await guestView(kari))).toBe(false);

      await app.call("POST", "/golf/admin/blodprove/guessing", { token: host, body: { open: true } });
      const open = await guestView(kari);
      expect(open).toMatchObject({ bet: null, bet_open: true, bet_prizes: [2, 1] });
      expect(open.bet_options.map((o: { name: string }) => o.name)).toEqual(["Ola Hansen", "Per Berg"]);
      expect((await bet(kari, KARI)).status).toBe(400);
      expect((await app.call("POST", "/golf/blodprove/bet", { token: kari, body: { guest_id: 99999 } })).status).toBe(404);
      const r = (await bet(kari, OLA)).json.blodprove;
      expect(r.bet).toMatchObject({ name: "Ola Hansen" });
      // Kan ombestemme seg og angre.
      expect((await bet(kari, PER)).json.blodprove.bet.name).toBe("Per Berg");
      expect((await bet(kari, null)).json.blodprove.bet).toBeNull();
    });

    it("låses ved første måling, er hemmelig til resultatene vises, og gir 2 og 1 mulligan", async () => {
      const { host, kari, ola, per } = await team();
      openLegevakt();
      await app.call("POST", "/golf/admin/blodprove/guessing", { token: host, body: { open: true } });
      await bet(kari, OLA); // Ola blir nummer én: 2 mulligans
      await bet(ola, KARI); // Kari blir nummer to: 1 mulligan
      await bet(per, KARI);

      await measure(host, OLA, 1.2);
      expect((await bet(per, OLA)).status).toBe(409);
      const locked = await guestView(per);
      expect(locked.bet_open).toBe(false);
      expect(locked.bet_options).toBeUndefined();
      expect(locked.bet.name).toBe("Kari Nordmann");
      await measure(host, KARI, 0.75);
      await measure(host, PER, 0.42);

      // Ingen ser andres tips eller utfallet før resultatene vises.
      const hidden = JSON.stringify(await guestView(kari));
      expect(hidden).not.toMatch(/mulligan|bets/i);
      expect(hidden).not.toMatch(/Per Berg.*bet/);

      const admin = (await app.call("GET", "/golf/admin", { token: host })).json.blodprove;
      expect(admin.bet_locked).toBe(true);
      expect(admin.samples.find((s: { name: string }) => s.name === "Per Berg").bet_on_name).toBe("Kari Nordmann");

      await app.call("POST", "/golf/admin/blodprove/reveal", { token: host, body: { revealed: true } });
      const shown = await guestView(per);
      expect(shown.bets.map((b: { name: string; bet_on_place: number; mulligans: number }) => [b.name, b.bet_on_place, b.mulligans])).toEqual([
        ["Kari Nordmann", 1, 2],
        ["Ola Hansen", 2, 1],
        ["Per Berg", 2, 1],
      ]);
      // Samlet: resepten (3, 2, 1 mulligan) pluss tippingen.
      expect(shown.mulligans.map((m: { name: string; prescription: number; bet: number; total: number }) => [m.name, m.prescription, m.bet, m.total])).toEqual([
        ["Kari Nordmann", 2, 2, 4],
        ["Ola Hansen", 3, 1, 4],
        ["Per Berg", 1, 1, 2],
      ]);
      expect(JSON.stringify(shown)).not.toMatch(/kjør/i);
    });

    it("likt resultat: alle med høyest måling er vinnere, neste måling er andreplass", async () => {
      const { host, kari, ola, per } = await team();
      openLegevakt();
      await app.call("POST", "/golf/admin/blodprove/guessing", { token: host, body: { open: true } });
      await bet(kari, OLA);
      await bet(ola, PER);
      await bet(per, KARI);
      await measure(host, KARI, 0.9);
      await measure(host, OLA, 0.9);
      await measure(host, PER, 0.5);
      const b = (await app.call("GET", "/golf/admin", { token: host })).json.blodprove.bets;
      expect(b.map((x: { name: string; mulligans: number }) => [x.name, x.mulligans])).toEqual([
        ["Kari Nordmann", 2],
        ["Per Berg", 2],
        ["Ola Hansen", 1],
      ]);
    });
  });
});
