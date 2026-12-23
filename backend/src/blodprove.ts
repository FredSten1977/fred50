import { type Ctx, type Env, type GuestRow, type Route, HttpError, body, now, photoUrl, requireHost, requireMe, text } from "./util";

/**
 * Blodprøven søndag morgen (golf-repair), en del av legevakten.
 *
 * 1. Når legevakten har åpnet, svarer hver pasient på noen spørsmål om formen og får en
 *    foreløpig laboratorierapport med en spøkefull diagnose. Her står ingenting om promille.
 * 2. Ved bussdøra åpner verten gjetningen. Først da får pasientene feltet der de gjetter sin
 *    egen promille fra lørdagen. Verten lar dem blåse og taster inn målingen.
 * 3. Verten viser resultatene. Da får alle fasiten: gjetning mot måling, hvem som gjettet
 *    nærmest, og «resepten» til de tre med høyest måling (en fordel i konkurransen).
 *
 * Tippingen: mens gjetningen er åpen, tipper hver deltaker hvem andre som får høyest måling.
 * Tipset låses når verten taster inn den første målingen. Riktig vinner gir 2 mulligans,
 * riktig andreplass 1. Likt resultat: alle som deler høyeste måling, regnes som vinnere, og
 * andreplass er den nest høyeste målingen. Ingen ser andres tips før resultatene vises.
 *
 * Hemmelighold styres her, ikke i appen: før gjetningen er åpnet, har svaret til en pasient
 * ingen felt om promille eller måling, og resepten og målingene kommer ikke med før
 * resultatene vises. Slik vet ingen at det blir blåsing, og ingen drikker for å vinne.
 * Ren moro: appen regner aldri ut en promille, og den sier aldri noe om hvem som kan kjøre.
 *
 * Tilgang: bare de som har sagt ja. Skjemaet krever at legevakten er åpen, gjetningen at verten
 * har åpnet den. Verten kan gjøre alt når som helst, så han kan teste før søndagen.
 */

export const WAY_HOME = [
  { key: "gikk", label: "Gikk" },
  { key: "taxi", label: "Taxi" },
  { key: "fulgt", label: "Ble fulgt hjem" },
  { key: "husker_ikke", label: "Husker ikke" },
] as const;

export const LAST_DRINK = [
  { key: "vann", label: "Vann" },
  { key: "ol", label: "Øl" },
  { key: "vin", label: "Vin" },
  { key: "drink", label: "Drink" },
  { key: "shot", label: "Shot" },
  { key: "blatt", label: "Noe blått" },
  { key: "vet_ikke", label: "Vet ikke" },
] as const;

const label = (list: readonly { key: string; label: string }[], key: string | null) => list.find((x) => x.key === key)?.label ?? null;

type SampleRow = {
  guest_id: number;
  name: string;
  photo_key: string | null;
  score: number | null;
  guess: number | null;
  sleep_hours: number | null;
  headache: number | null;
  way_home: string | null;
  last_drink: string | null;
  answered_at: string | null;
  measured: number | null;
  measured_at: string | null;
  bet_on: number | null;
};
type StateRow = { guess_open_at: string | null; revealed_at: string | null; prize_1: string; prize_2: string; prize_3: string };

const pm = (cp: number | null) => (cp === null ? null : cp / 100);
const fmt = (cp: number) => (cp / 100).toFixed(2).replace(".", ",");

async function state(env: Env): Promise<StateRow> {
  return (await env.DB.prepare("SELECT guess_open_at, revealed_at, prize_1, prize_2, prize_3 FROM golf_blodprove_state WHERE id = 1").first<StateRow>())!;
}

/** Alle pasienter (som akuttlisten): de som har sagt ja, pluss verten hvis han har tatt prøve. */
async function samples(env: Env): Promise<SampleRow[]> {
  const r = await env.DB.prepare(
    `SELECT g.id AS guest_id, g.name, g.photo_key, c.score, b.guess, b.sleep_hours, b.headache, b.way_home,
            b.last_drink, b.answered_at, b.measured, b.measured_at, b.bet_on
     FROM guests g
     LEFT JOIN golf_invites i ON i.guest_id = g.id
     LEFT JOIN golf_condition c ON c.guest_id = g.id
     LEFT JOIN golf_blodprove b ON b.guest_id = g.id
     WHERE i.status = 'accepted' OR (g.is_host = 1 AND b.guest_id IS NOT NULL)
     ORDER BY g.name`,
  ).all<SampleRow>();
  return r.results;
}

// ---------- Laboratorierapporten ----------

type LabValue = { name: string; value: string; ref: string; flag: "H" | "L" | "!!" | null };
type Diagnosis = { title: string; text: string };

/** Spøkefulle «analyser» av svarene. Ingen av dem er en promille. */
function labValues(s: SampleRow): LabValue[] {
  const out: LabValue[] = [];
  if (s.sleep_hours !== null) {
    const debt = Math.max(0, 8 - s.sleep_hours);
    out.push({ name: "Søvnunderskudd", value: `${debt} t`, ref: "0 t", flag: debt >= 4 ? "!!" : debt > 0 ? "H" : null });
  }
  if (s.headache !== null) {
    out.push({ name: "Hodetrykk (subjektivt)", value: `${s.headache}/5`, ref: "1/5", flag: s.headache >= 4 ? "!!" : s.headache > 1 ? "H" : null });
  }
  if (s.score !== null) {
    out.push({ name: "Dagsform", value: `${s.score}/10`, ref: "7–10", flag: s.score <= 3 ? "!!" : s.score < 7 ? "L" : null });
  }
  const home: Record<string, [string, LabValue["flag"]]> = {
    gikk: ["Moderat (gikk)", null],
    taxi: ["Ok (taxi)", null],
    fulgt: ["Trygg, men pinlig", "L"],
    husker_ikke: ["Ikke påvisbar", "!!"],
  };
  if (s.way_home && home[s.way_home]) {
    out.push({ name: "Hjemreise-orientering", value: home[s.way_home][0], ref: "Husker veien", flag: home[s.way_home][1] });
  }
  const drink: Record<string, [string, LabValue["flag"]]> = {
    vann: ["Vann (mistenkelig)", "L"],
    ol: ["Øl", null],
    vin: ["Vin", null],
    drink: ["Drink", "H"],
    shot: ["Shot", "H"],
    blatt: ["Blått, ukjent opphav", "!!"],
    vet_ikke: ["Ikke identifisert", "!!"],
  };
  if (s.last_drink && drink[s.last_drink]) {
    out.push({ name: "Siste dråpe", value: drink[s.last_drink][0], ref: "Vann", flag: drink[s.last_drink][1] });
  }
  if (s.guess !== null) {
    out.push({ name: "Selvrapportert promille", value: `${fmt(s.guess)} ‰ (gjetning)`, ref: "Avventer fasit", flag: null });
  }
  return out;
}

/** Foreløpig diagnose ut fra svarene. Første regel som passer, vinner. */
function preliminary(s: SampleRow): Diagnosis {
  const h = s.headache ?? 0;
  const sleep = s.sleep_hours ?? 8;
  if (s.way_home === "husker_ikke") {
    return { title: "Retrograd hukommelsestap, lørdagstypen", text: "Pasienten mangler data mellom dessert og frokost. Vitner bør oppsøkes, men helst ikke i dag." };
  }
  if (s.last_drink === "blatt") {
    return { title: "Blå tunge-syndrom", text: "Ukjent blå væske er påvist. Laboratoriet har bedt om at baren ikke kontaktes." };
  }
  if (h >= 4 && sleep <= 4) {
    return { title: "Akutt festrelatert utmattelse", text: "Pasienten ble observert i nær kontakt med en bar over lengre tid. Behandling: vann, mørke og ingen spørsmål." };
  }
  if (s.guess !== null && s.guess <= 20 && h >= 3) {
    return { title: "Benektelse, grad 3", text: "Pasienten oppgir lav promille og høyt hodetrykk. Tallene snakker ikke sammen. Det gjør ikke pasienten heller." };
  }
  if (s.guess !== null && s.guess >= 150) {
    return { title: "Optimistisk selvdiagnose", text: "Pasienten er stolt av lørdagen. Laboratoriet er bekymret, men imponert." };
  }
  if (s.last_drink === "vann" && h <= 2) {
    return { title: "Mistenkelig frisk", text: "Pasienten må ha gått hjem før talene. Saken undersøkes nærmere." };
  }
  if (h >= 3) {
    return { title: "Ukomplisert søndag", text: "Pasienten vil overleve. Prognosen for de første hullene er usikker." };
  }
  return { title: "Lett lørdagsrest", text: "Ingen funn som laboratoriet tør å nevne høyt. Pasienten anbefales kaffe." };
}

type Result = {
  id: number;
  name: string;
  photo_url: string | null;
  guess: number | null;
  measured: number | null;
  /** Hvor langt unna gjetningen var, i promille. */
  miss: number | null;
  /** 1–3 for de tre med høyest måling. */
  prescription_rank: number | null;
  prescription: string | null;
  closest: boolean;
  diagnosis: Diagnosis;
};

/** Fasiten: hvem gjettet nærmest, og de tre med høyest måling får resepten. */
function results(rows: SampleRow[], st: StateRow): Result[] {
  const measured = rows.filter((r) => r.measured !== null);
  const guessed = measured.filter((r) => r.guess !== null);
  const bestMiss = guessed.length ? Math.min(...guessed.map((r) => Math.abs(r.guess! - r.measured!))) : null;
  // Høyest måling først. Likt: den som ble målt først, står først.
  const top = [...measured].sort((a, b) => b.measured! - a.measured! || (a.measured_at ?? "").localeCompare(b.measured_at ?? "")).slice(0, 3);
  const prizes = [st.prize_1, st.prize_2, st.prize_3];

  const out = measured.map((r): Result => {
    const miss = r.guess === null ? null : Math.abs(r.guess - r.measured!);
    const rank = top.findIndex((t) => t.guest_id === r.guest_id);
    const closest = miss !== null && miss === bestMiss;
    return {
      id: r.guest_id,
      name: r.name,
      photo_url: photoUrl(r.photo_key),
      guess: pm(r.guess),
      measured: pm(r.measured),
      miss: pm(miss),
      prescription_rank: rank >= 0 ? rank + 1 : null,
      prescription: rank >= 0 ? prizes[rank] : null,
      closest,
      diagnosis: final(r, rank, closest),
    };
  });
  // Nærmest først; de som ikke gjettet, nederst.
  return out.sort((a, b) => (a.miss ?? 99) - (b.miss ?? 99) || a.name.localeCompare(b.name, "nb"));
}

/** Mulligans for tipping: riktig vinner og riktig andreplass. */
export const BET_PRIZES = [2, 1] as const;

type BetResult = {
  id: number;
  name: string;
  photo_url: string | null;
  bet_on_id: number;
  bet_on_name: string;
  /** Plassen til den man tippet på (1 = høyest måling), eller null om ikke målt. */
  bet_on_place: number | null;
  mulligans: number;
};

type MulliganTotal = { id: number; name: string; photo_url: string | null; prescription: number; bet: number; total: number };

/**
 * Plass etter måling. Likt teller som samme plass, og neste ulike måling får neste plass
 * (0,9, 0,9 og 0,7 gir plass 1, 1 og 2).
 */
function places(rows: SampleRow[]): Map<number, number> {
  const levels = [...new Set(rows.filter((r) => r.measured !== null).map((r) => r.measured!))].sort((a, b) => b - a);
  return new Map(rows.filter((r) => r.measured !== null).map((r) => [r.guest_id, levels.indexOf(r.measured!) + 1]));
}

/** Tallet i en resept som «3 mulligans». 0 om resepten er noe annet. */
const mulligansIn = (prize: string | null) => Number(prize?.match(/(\d+)\s*mulligan/i)?.[1] ?? 0);

function betResults(rows: SampleRow[]): BetResult[] {
  const byId = new Map(rows.map((r) => [r.guest_id, r]));
  const place = places(rows);
  return rows
    .filter((r) => r.bet_on !== null && byId.has(r.bet_on))
    .map((r) => {
      const p = place.get(r.bet_on!) ?? null;
      return {
        id: r.guest_id,
        name: r.name,
        photo_url: photoUrl(r.photo_key),
        bet_on_id: r.bet_on!,
        bet_on_name: byId.get(r.bet_on!)!.name,
        bet_on_place: p,
        mulligans: p !== null && p <= BET_PRIZES.length ? BET_PRIZES[p - 1] : 0,
      };
    })
    .sort((a, b) => b.mulligans - a.mulligans || a.name.localeCompare(b.name, "nb"));
}

/** Samlet antall mulligans per person: resepten pluss tippingen. Bare de som har fått noe. */
function mulliganTotals(rows: SampleRow[], res: Result[], bets: BetResult[]): MulliganTotal[] {
  return rows
    .map((r) => {
      const prescription = mulligansIn(res.find((x) => x.id === r.guest_id)?.prescription ?? null);
      const bet = bets.find((b) => b.id === r.guest_id)?.mulligans ?? 0;
      return { id: r.guest_id, name: r.name, photo_url: photoUrl(r.photo_key), prescription, bet, total: prescription + bet };
    })
    .filter((m) => m.total > 0)
    .sort((a, b) => b.total - a.total || a.name.localeCompare(b.name, "nb"));
}

/** Tippingen er åpen mens gjetningen er åpen, til den første målingen er tastet inn. */
const betLocked = (rows: SampleRow[], st: StateRow) => !!st.revealed_at || rows.some((r) => r.measured !== null);

function final(r: SampleRow, rank: number, closest: boolean): Diagnosis {
  if (rank === 0) return { title: "Laboratoriets rekordholder", text: "Prøven er sendt til videre analyse. Pasienten får resept på fordel i dagens konkurranse." };
  if (rank > 0) return { title: "Resept utskrevet", text: "Pasienten havnet på pallen hos laboratoriet og får en fordel i dagens konkurranse." };
  if (closest) return { title: "Klinisk selvinnsikt", text: "Pasienten kjenner seg selv bedre enn laboratoriet gjør. Sjelden og rørende." };
  if (r.guess === null) return { title: "Nektet å samarbeide", text: "Pasienten ville ikke gjette. Laboratoriet noterer det i journalen." };
  const d = r.guess - r.measured!;
  if (d < -30) return { title: "Underrapportering", text: "Pasienten anslo betydelig mindre enn laboratoriet fant. Klassisk." };
  if (d > 30) return { title: "Overdriver, som vanlig", text: "Pasienten trodde lørdagen var villere enn den var. Laboratoriet ber om nøkternhet i historiene." };
  return { title: "Godt anslag", text: "Pasienten var nær, men ikke nærmest. Laboratoriet gir terningkast fire." };
}

const DISCLAIMER = "Rapporten er tull og har ingen medisinsk verdi.";

function report(s: SampleRow, revealed: Result | null) {
  return {
    ...(s.guess !== null ? { guess: pm(s.guess) } : {}),
    sleep_hours: s.sleep_hours,
    headache: s.headache,
    way_home: s.way_home,
    way_home_label: label(WAY_HOME, s.way_home),
    last_drink: s.last_drink,
    last_drink_label: label(LAST_DRINK, s.last_drink),
    answered_at: s.answered_at,
    lab: labValues(s),
    diagnosis: revealed?.diagnosis ?? preliminary(s),
    ...(revealed ? { result: revealed } : {}),
    disclaimer: DISCLAIMER,
  };
}

/**
 * Til legevakten for en pasient. Feltene om promille (guess_open, results) kommer bare med når
 * verten har åpnet gjetningen eller vist resultatene, så appen kan ikke røpe noe før det.
 */
export async function guestBlodprove(env: Env, me: GuestRow) {
  const st = await state(env);
  const rows = await samples(env);
  const revealed = !!st.revealed_at;
  const res = revealed ? results(rows, st) : null;
  const mine = rows.find((r) => r.guest_id === me.id && (r.answered_at || r.guess !== null));
  const measured = (mine?.measured ?? null) !== null;
  const meRow = rows.find((r) => r.guest_id === me.id);
  const betTarget = meRow?.bet_on != null ? rows.find((r) => r.guest_id === meRow.bet_on) : undefined;
  const betOpen = !!st.guess_open_at && !betLocked(rows, st);
  const bets = revealed ? betResults(rows) : [];
  return {
    taken: rows.filter((r) => r.answered_at).length,
    patients: rows.length,
    options: { way_home: WAY_HOME, last_drink: LAST_DRINK },
    mine: mine ? report(mine, res?.find((r) => r.id === me.id) ?? null) : null,
    ...(st.guess_open_at || revealed ? { guess_open: !revealed && !measured } : {}),
    ...(st.guess_open_at || revealed
      ? {
          bet: betTarget ? { id: betTarget.guest_id, name: betTarget.name, photo_url: photoUrl(betTarget.photo_key) } : null,
          bet_open: betOpen,
          bet_prizes: BET_PRIZES,
        }
      : {}),
    ...(betOpen
      ? { bet_options: rows.filter((r) => r.guest_id !== me.id).map((r) => ({ id: r.guest_id, name: r.name, photo_url: photoUrl(r.photo_key) })) }
      : {}),
    ...(revealed ? { revealed: true, results: res, bets, mulligans: mulliganTotals(rows, res!, bets) } : {}),
  };
}

/** Til vertens side: alt, også målingene og resepten, og en forhåndsvisning av fasiten. */
export async function hostBlodprove(env: Env) {
  const st = await state(env);
  const rows = await samples(env);
  const res = results(rows, st);
  const bets = betResults(rows);
  return {
    guess_open_at: st.guess_open_at,
    revealed_at: st.revealed_at,
    prizes: [st.prize_1, st.prize_2, st.prize_3],
    samples: rows.map((r) => ({
      id: r.guest_id,
      name: r.name,
      photo_url: photoUrl(r.photo_key),
      answered_at: r.answered_at,
      guess: pm(r.guess),
      measured: pm(r.measured),
      measured_at: r.measured_at,
      bet_on_id: r.bet_on,
      bet_on_name: rows.find((x) => x.guest_id === r.bet_on)?.name ?? null,
    })),
    results: res,
    bet_locked: betLocked(rows, st),
    bets,
    mulligans: mulliganTotals(rows, res, bets),
  };
}

// ---------- Ruter ----------

/** Promille fra appen (tall, f.eks. 0.85) til hundredeler. null er lov når `nullable`. */
function promille(v: unknown, field: string, nullable = false): number | null {
  if (v === null && nullable) return null;
  if (typeof v !== "number" || !Number.isFinite(v) || v < 0 || v > 5) throw new HttpError(400, `${field} må være et tall fra 0 til 5`);
  return Math.round(v * 100);
}

function int(v: unknown, field: string, min: number, max: number): number {
  if (typeof v !== "number" || !Number.isInteger(v) || v < min || v > max) throw new HttpError(400, `${field} må være et heltall fra ${min} til ${max}`);
  return v;
}

function choice(v: unknown, list: readonly { key: string }[], field: string): string {
  if (typeof v !== "string" || !list.some((x) => x.key === v)) throw new HttpError(400, `Ugyldig ${field}`);
  return v;
}

async function legevaktOpen(env: Env): Promise<boolean> {
  const o = await env.DB.prepare("SELECT opens_at FROM golf_legevakt WHERE id = 1").first<string>("opens_at");
  return !!o && Date.parse(o) <= Date.now();
}

async function isAccepted(env: Env, guestId: number): Promise<boolean> {
  return (await env.DB.prepare("SELECT status FROM golf_invites WHERE guest_id = ?").bind(guestId).first<string>("status")) === "accepted";
}

export const blodproveRoutes: Route[] = [
  [
    "POST",
    "/golf/blodprove",
    async (ctx: Ctx) => {
      // Skjemaet om formen. Kan endres til resultatene er vist.
      const me = requireMe(ctx);
      const env = ctx.env;
      if (!me.is_host) {
        if (!(await isAccepted(env, me.id))) throw new HttpError(404, "Fant ikke siden");
        if (!(await legevaktOpen(env))) throw new HttpError(409, "Legevakten er ikke åpen ennå");
      }
      if ((await state(env)).revealed_at) throw new HttpError(409, "Prøven er allerede analysert");
      const b = await body<Record<string, unknown>>(ctx.req);
      const sleep = int(b.sleep_hours, "Søvn", 0, 14);
      const headache = int(b.headache, "Hodepinen", 1, 5);
      const wayHome = choice(b.way_home, WAY_HOME, "svar om hjemturen");
      const lastDrink = choice(b.last_drink, LAST_DRINK, "svar om siste drink");
      await env.DB.prepare(
        `INSERT INTO golf_blodprove (guest_id, sleep_hours, headache, way_home, last_drink, answered_at)
         VALUES (?1, ?2, ?3, ?4, ?5, ?6)
         ON CONFLICT (guest_id) DO UPDATE SET sleep_hours = ?2, headache = ?3, way_home = ?4, last_drink = ?5, answered_at = ?6`,
      )
        .bind(me.id, sleep, headache, wayHome, lastDrink, now())
        .run();
      return { blodprove: await guestBlodprove(env, me) };
    },
  ],
  [
    "POST",
    "/golf/blodprove/guess",
    async (ctx: Ctx) => {
      // Gjetningen ved bussdøra. Bare når verten har åpnet den, og bare til du har blåst.
      const me = requireMe(ctx);
      const env = ctx.env;
      if (!me.is_host && !(await isAccepted(env, me.id))) throw new HttpError(404, "Fant ikke siden");
      const st = await state(env);
      if (!me.is_host && !st.guess_open_at) throw new HttpError(409, "Ikke åpen ennå");
      const existing = await env.DB.prepare("SELECT measured FROM golf_blodprove WHERE guest_id = ?").bind(me.id).first<{ measured: number | null }>();
      if (st.revealed_at || (existing && existing.measured !== null)) throw new HttpError(409, "Prøven er allerede analysert");
      const guess = promille((await body<{ guess?: unknown }>(ctx.req)).guess, "Gjetningen");
      await env.DB.prepare(
        `INSERT INTO golf_blodprove (guest_id, guess) VALUES (?1, ?2) ON CONFLICT (guest_id) DO UPDATE SET guess = ?2`,
      )
        .bind(me.id, guess)
        .run();
      return { blodprove: await guestBlodprove(env, me) };
    },
  ],
  [
    "POST",
    "/golf/blodprove/bet",
    async (ctx: Ctx) => {
      // Tipset: hvem andre får høyest måling? Bare mens gjetningen er åpen, og før første måling.
      // guest_id null fjerner tipset.
      const me = requireMe(ctx);
      const env = ctx.env;
      if (!me.is_host && !(await isAccepted(env, me.id))) throw new HttpError(404, "Fant ikke siden");
      const st = await state(env);
      if (!me.is_host && !st.guess_open_at) throw new HttpError(409, "Ikke åpen ennå");
      const rows = await samples(env);
      if (betLocked(rows, st)) throw new HttpError(409, "Tippingen er låst. Målingene har startet.");
      const b = await body<{ guest_id?: unknown }>(ctx.req);
      const target = b.guest_id ?? null;
      if (target !== null) {
        if (typeof target !== "number" || !Number.isInteger(target)) throw new HttpError(400, "Velg en deltaker");
        if (target === me.id) throw new HttpError(400, "Du kan ikke tippe på deg selv");
        if (!rows.some((r) => r.guest_id === target)) throw new HttpError(404, "Fant ikke deltakeren");
      }
      await env.DB.prepare(
        `INSERT INTO golf_blodprove (guest_id, bet_on, bet_at) VALUES (?1, ?2, ?3)
         ON CONFLICT (guest_id) DO UPDATE SET bet_on = ?2, bet_at = ?3`,
      )
        .bind(me.id, target, target === null ? null : now())
        .run();
      return { blodprove: await guestBlodprove(env, me) };
    },
  ],
  [
    "POST",
    "/golf/admin/blodprove/:guestId/measure",
    async (ctx) => {
      // Verten taster inn målingen ved bussdøra. null fjerner den (feiltasting).
      requireHost(ctx);
      const id = Number(ctx.params.guestId);
      const g = await ctx.env.DB.prepare("SELECT id, is_host FROM guests WHERE id = ?").bind(id).first<{ id: number; is_host: number }>();
      if (!g || (!g.is_host && !(await isAccepted(ctx.env, id)))) throw new HttpError(404, "Fant ikke pasienten");
      const b = await body<{ measured?: unknown }>(ctx.req);
      const m = promille(b.measured ?? null, "Målingen", true);
      await ctx.env.DB.prepare(
        `INSERT INTO golf_blodprove (guest_id, measured, measured_at) VALUES (?1, ?2, ?3)
         ON CONFLICT (guest_id) DO UPDATE SET measured = ?2, measured_at = ?3`,
      )
        .bind(id, m, m === null ? null : now())
        .run();
      return { blodprove: await hostBlodprove(ctx.env) };
    },
  ],
  [
    "POST",
    "/golf/admin/blodprove/guessing",
    async (ctx) => {
      // Åpne (eller lukke) gjetningen ved bussdøra. Før dette ser pasientene ingenting om promille.
      requireHost(ctx);
      const b = await body<{ open?: unknown }>(ctx.req);
      if (typeof b.open !== "boolean") throw new HttpError(400, "open må være true eller false");
      await ctx.env.DB.prepare("UPDATE golf_blodprove_state SET guess_open_at = ? WHERE id = 1").bind(b.open ? now() : null).run();
      return { blodprove: await hostBlodprove(ctx.env) };
    },
  ],
  [
    "POST",
    "/golf/admin/blodprove/reveal",
    async (ctx) => {
      // Vis (eller skjul igjen) resultatene for pasientene.
      requireHost(ctx);
      const b = await body<{ revealed?: unknown }>(ctx.req);
      if (typeof b.revealed !== "boolean") throw new HttpError(400, "revealed må være true eller false");
      await ctx.env.DB.prepare("UPDATE golf_blodprove_state SET revealed_at = ? WHERE id = 1").bind(b.revealed ? now() : null).run();
      return { blodprove: await hostBlodprove(ctx.env) };
    },
  ],
  [
    "POST",
    "/golf/admin/blodprove/prizes",
    async (ctx) => {
      // Teksten i resepten til de tre med høyest måling.
      requireHost(ctx);
      const b = await body<{ prizes?: unknown }>(ctx.req);
      if (!Array.isArray(b.prizes) || b.prizes.length !== 3) throw new HttpError(400, "Skriv tre resepter");
      const p = b.prizes.map((x, i) => text(x, `Resept ${i + 1}`, 120));
      await ctx.env.DB.prepare("UPDATE golf_blodprove_state SET prize_1 = ?, prize_2 = ?, prize_3 = ? WHERE id = 1").bind(...p).run();
      return { blodprove: await hostBlodprove(ctx.env) };
    },
  ],
];
