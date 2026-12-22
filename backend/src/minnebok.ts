// Minneboken: alt gjestene har fylt inn i appen, samlet for verten etter festen og golf-repair.
// Bare verten ser den. Den finnes som JSON (til nedlasting i appen) og som én HTML-side som
// appen viser, og som også kan lagres sammen med bildene og videoene og åpnes uten appen.
// Det som er slettet eller skrevet om underveis, ligger i minnearkivet (migrering 0021).

import { type Ctx, type Env, type Route, requireHost } from "./util";

const MEDIA_KEY = /^[0-9a-f]{32}\.(jpg|png|heic|mp4|mov)$/;
const isVideo = (key: string) => /\.(mp4|mov)$/.test(key);

/**
 * Tabellene i minneboken. Noen finnes bare når grenen deres er deployet (taler, lagscore),
 * så en tabell som mangler gir bare en tom liste. Innlogging, pushnøkler og Spotify er ikke med.
 */
const TABLES = [
  "guests",
  "greetings",
  "greeting_media",
  "posts",
  "post_comments",
  "post_likes",
  "memories",
  "speeches",
  "messages",
  "songs",
  "broadcasts",
  "golf_info",
  "golf_invites",
  "golf_journals",
  "golf_injuries",
  "golf_condition",
  "golf_teams",
  "golf_team_members",
  "golf_team_photos",
  "golf_team_scores",
  "golf_discharges",
  "golf_blodprove",
  "memory_archive",
  "media_meta",
] as const;

type Row = Record<string, unknown>;
export type MemoryBook = { generated_at: string; tables: Record<string, Row[]>; media: string[] };

/**
 * Sletter filene fra R2, men bare de som ikke brukes noe annet sted (Wall, Minner, profilbilder,
 * skademeldinger, lagbilder eller en hilsen) og som ikke ligger i minnearkivet. En gjest kan
 * ellers legge ved en annens fil og slette den, og verten skal kunne se alt i etterkant.
 */
export async function deleteUnused(ctx: Ctx, keys: string[]) {
  for (const key of keys) {
    const used = await ctx.env.DB.prepare(
      `SELECT EXISTS (SELECT 1 FROM greeting_media WHERE media_key = ?1)
           OR EXISTS (SELECT 1 FROM posts WHERE media_key = ?1)
           OR EXISTS (SELECT 1 FROM memories WHERE media_key = ?1)
           OR EXISTS (SELECT 1 FROM guests WHERE photo_key = ?1)
           OR EXISTS (SELECT 1 FROM golf_injuries WHERE media_key = ?1)
           OR EXISTS (SELECT 1 FROM golf_team_photos WHERE photo_key = ?1)
           OR EXISTS (SELECT 1 FROM memory_archive WHERE instr(data, ?1) > 0) AS used`,
    )
      .bind(key)
      .first<{ used: number }>();
    if (!used?.used) await ctx.env.MEDIA.delete(key);
  }
}

/** Legger bilder og videoer som tas ut av noe (uten at raden slettes) i minnearkivet. */
export async function archiveMedia(ctx: Ctx, source: string, sourceId: number, guestId: number, media: { media_key: string; media_type: string }[]) {
  if (media.length === 0) return;
  await ctx.env.DB.batch(
    media.map((m) =>
      ctx.env.DB.prepare("INSERT INTO memory_archive (source, source_id, event, data) VALUES (?, ?, 'removed', ?)").bind(
        source,
        sourceId,
        JSON.stringify({ guest_id: guestId, ...m }),
      ),
    ),
  );
}

export async function collectMemoryBook(env: Env): Promise<MemoryBook> {
  const tables: Record<string, Row[]> = {};
  for (const t of TABLES) {
    try {
      tables[t] = (await env.DB.prepare(`SELECT * FROM ${t}`).all<Row>()).results;
    } catch {
      tables[t] = []; // tabellen finnes ikke i denne databasen
    }
  }
  // Innloggingskoden hører ikke hjemme i en fil som kan deles videre.
  tables.guests = tables.guests.map(({ code: _code, ...g }) => g);
  tables.memory_archive = tables.memory_archive.map((a) => {
    let data: Row = {};
    try {
      data = JSON.parse(String(a.data));
    } catch {
      /* ugyldig JSON blir tom */
    }
    delete data.code;
    return { ...a, data };
  });

  const media = new Set<string>();
  const scan = (v: unknown) => {
    if (typeof v === "string") {
      if (MEDIA_KEY.test(v)) media.add(v);
    } else if (Array.isArray(v)) v.forEach(scan);
    else if (v && typeof v === "object") Object.values(v).forEach(scan);
  };
  scan(tables);
  return { generated_at: new Date().toISOString().replace(/\.\d{3}Z$/, "Z"), tables, media: [...media].sort() };
}

// ---------- HTML ----------

const esc = (v: unknown) =>
  String(v ?? "")
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;")
    .replace(/'/g, "&#39;");

const dateFmt = new Intl.DateTimeFormat("nb-NO", { timeZone: "Europe/Oslo", day: "numeric", month: "short", year: "numeric", hour: "2-digit", minute: "2-digit" });
function when(v: unknown): string {
  if (typeof v !== "string" || !v) return "";
  const d = new Date(v);
  return isNaN(d.getTime()) ? "" : dateFmt.format(d);
}
const byTime = (k: string) => (a: Row, b: Row) => String(a[k] ?? "").localeCompare(String(b[k] ?? ""));

const RSVP: Record<string, string> = { coming: "Kommer", declined: "Kan ikke", pending: "Har ikke svart", maybe: "Kanskje" };
const PART: Record<string, string> = { starter: "Forrett", main: "Hovedrett", dessert: "Dessert", late: "Senere på kvelden" };
const SPEECH_STATUS: Record<string, string> = { pending: "Venter", approved: "På kjøreplanen", declined: "Ikke med" };
const SONG_STATUS: Record<string, string> = { pending: "Venter", approved: "Godkjent", rejected: "Avslått", removed: "Fjernet" };
const INVITE: Record<string, string> = { selected: "Valgt ut", invited: "Innkalt", accepted: "Innlagt", declined: "Takket nei" };
const SOURCE: Record<string, string> = {
  guests: "Gjest",
  posts: "Innlegg i Wall",
  post_comments: "Kommentar i Wall",
  memories: "Minne",
  messages: "Melding til deg",
  songs: "Musikkønske",
  greetings: "Hilsen",
  greeting_media: "Bilde eller video fra en hilsen",
  speeches: "Tale",
  golf_invites: "Golf-innkalling",
  golf_journals: "Journal",
  golf_injuries: "Skademelding",
  golf_condition: "Dagsform",
  golf_discharges: "Friskmelding",
  golf_team_photos: "Lagbilde",
  golf_blodprove: "Blodprøve",
};
const EVENT: Record<string, string> = { deleted: "slettet", replaced: "skrevet om eller byttet", removed: "tatt ut" };

/** Feltene som vises for en arkivert rad, i denne rekkefølgen. Resten er ider og flagg. */
const ARCHIVE_FIELDS: [string, string][] = [
  ["name", "Navn"],
  ["bio", "Om gjesten"],
  ["rsvp", "Svar"],
  ["title", "Tittel"],
  ["artist", "Artist"],
  ["year", "År"],
  ["text", "Tekst"],
  ["caption", "Tekst"],
  ["reply", "Ditt svar"],
  ["relation", "Hvem"],
  ["co_speakers", "Sammen med"],
  ["note", "Notat"],
  ["diagnosis", "Diagnose"],
  ["prognosis", "Prognose"],
  ["treatment", "Behandling"],
  ["score", "Dagsform"],
  ["guess", "Gjettet promille"],
  ["measured", "Målt promille"],
  ["status", "Status"],
];

/** Promille lagres i hundredeler (87 = 0,87 ‰). */
const promille = (v: unknown) => (typeof v === "number" ? `${(v / 100).toFixed(2).replace(".", ",")} ‰` : "");

export function renderMemoryBook(book: MemoryBook, mediaBase: string): string {
  const t = book.tables;
  const names = new Map<number, string>();
  for (const a of t.memory_archive) {
    const d = a.data as Row;
    if (a.source === "guests" && typeof d.id === "number" && typeof d.name === "string") names.set(d.id, d.name);
  }
  for (const g of t.guests) names.set(g.id as number, String(g.name));
  const who = (id: unknown) => esc(names.get(Number(id)) ?? "Ukjent gjest");
  const removedGuests = new Set(t.memory_archive.filter((a) => a.source === "guests" && a.event === "deleted").map((a) => Number(a.source_id)));

  const media = (key: unknown) => {
    if (typeof key !== "string" || !MEDIA_KEY.test(key)) return "";
    const src = esc(mediaBase + key);
    return isVideo(key)
      ? `<video controls playsinline preload="metadata" src="${src}"></video>`
      : `<a href="${src}"><img loading="lazy" src="${src}" alt=""></a>`;
  };
  const gallery = (keys: unknown[]) => {
    const items = keys.map(media).filter(Boolean);
    return items.length ? `<div class="media">${items.join("")}</div>` : "";
  };
  const para = (v: unknown) => (v ? `<p class="text">${esc(v)}</p>` : "");
  const meta = (...parts: string[]) => `<div class="meta">${parts.filter(Boolean).join(" · ")}</div>`;
  const avatar = (id: unknown) => {
    const g = t.guests.find((x) => x.id === id);
    return g?.photo_key ? `<img class="avatar" src="${esc(mediaBase + g.photo_key)}" alt="">` : "";
  };

  const sections: { id: string; title: string; count: number; html: string }[] = [];
  const section = (id: string, title: string, items: string[], intro = "") => {
    if (items.length) sections.push({ id, title, count: items.length, html: intro + items.join("") });
  };

  // Gjestene
  section(
    "gjester",
    "Gjestene",
    [...t.guests]
      .sort((a, b) => Number(b.is_host) - Number(a.is_host) || String(a.name).localeCompare(String(b.name), "nb"))
      .map(
        (g) => `<article class="card guest">
          ${g.photo_key ? `<img class="portrait" src="${esc(mediaBase + g.photo_key)}" alt="">` : ""}
          <div><h3>${esc(g.name)}</h3>
          ${meta(g.is_host ? "Verten" : esc(RSVP[String(g.rsvp)] ?? g.rsvp), g.plus_one ? "med følge" : "", g.is_toastmaster ? "toastmaster" : "")}
          ${para(g.bio)}</div></article>`,
      ),
  );

  // Hilsenboken
  const gMedia = new Map<number, Row[]>();
  for (const m of [...t.greeting_media].sort((a, b) => Number(a.position) - Number(b.position))) {
    const list = gMedia.get(Number(m.greeting_id)) ?? [];
    list.push(m);
    gMedia.set(Number(m.greeting_id), list);
  }
  section(
    "hilsener",
    "Hilsenboken",
    [...t.greetings].sort(byTime("created_at")).map(
      (g) => `<article class="card">
        <h3>${avatar(g.guest_id)}${who(g.guest_id)}</h3>
        ${meta(when(g.created_at), g.updated_at !== g.created_at ? `skrevet om ${when(g.updated_at)}` : "")}
        ${para(g.text)}${gallery((gMedia.get(Number(g.id)) ?? []).map((m) => m.media_key))}</article>`,
    ),
  );

  // Wall
  const likes = new Map<number, string[]>();
  for (const l of t.post_likes) likes.set(Number(l.post_id), [...(likes.get(Number(l.post_id)) ?? []), names.get(Number(l.guest_id)) ?? "?"]);
  const comments = new Map<number, Row[]>();
  for (const c of [...t.post_comments].sort(byTime("created_at"))) comments.set(Number(c.post_id), [...(comments.get(Number(c.post_id)) ?? []), c]);
  section(
    "wall",
    "Wall",
    [...t.posts].sort(byTime("created_at")).map((p) => {
      const l = likes.get(Number(p.id)) ?? [];
      const c = comments.get(Number(p.id)) ?? [];
      return `<article class="card">
        <h3>${avatar(p.guest_id)}${who(p.guest_id)}</h3>
        ${meta(when(p.created_at), p.pinned ? "festet" : "", l.length ? `${l.length} ♥ fra ${esc(l.join(", "))}` : "")}
        ${para(p.text)}${gallery([p.media_key])}
        ${c.length ? `<ul class="comments">${c.map((x) => `<li><b>${who(x.guest_id)}</b> ${esc(x.text)} <span class="meta">${when(x.created_at)}</span></li>`).join("")}</ul>` : ""}
      </article>`;
    }),
  );

  // Minner
  section(
    "minner",
    "Minner",
    [...t.memories]
      .sort((a, b) => (a.year == null ? 1 : 0) - (b.year == null ? 1 : 0) || Number(a.year) - Number(b.year) || byTime("created_at")(a, b))
      .map(
        (m) => `<article class="card">
        <h3>${m.year != null ? `<span class="year">${esc(m.year)}</span> ` : ""}${who(m.guest_id)}</h3>
        ${meta(when(m.created_at))}${para(m.text)}${gallery([m.media_key])}</article>`,
      ),
  );

  // Taler
  section(
    "taler",
    "Taler",
    [...t.speeches]
      .sort((a, b) => (a.position == null ? 1 : 0) - (b.position == null ? 1 : 0) || Number(a.position) - Number(b.position) || byTime("created_at")(a, b))
      .map(
        (s) => `<article class="card">
        <h3>${who(s.guest_id)}${s.co_speakers ? ` og ${esc(s.co_speakers)}` : ""}</h3>
        ${meta(esc(SPEECH_STATUS[String(s.status)] ?? s.status), esc(PART[String(s.part)] ?? s.part), s.minutes ? `${esc(s.minutes)} min` : "", s.started_at ? `holdt ${when(s.started_at)}` : "")}
        ${s.relation ? `<p class="text"><i>${esc(s.relation)}</i></p>` : ""}${para(s.note)}
        ${s.reply ? `<p class="reply">Svar fra toastmaster: ${esc(s.reply)}</p>` : ""}</article>`,
      ),
  );

  // Meldinger til verten
  section(
    "meldinger",
    "Meldinger til deg",
    [...t.messages].sort(byTime("created_at")).map(
      (m) => `<article class="card">
        <h3>${who(m.guest_id)}</h3>${meta(when(m.created_at), m.kind === "decline" ? "kan ikke komme" : "")}
        ${para(m.text)}${m.reply ? `<p class="reply">Ditt svar: ${esc(m.reply)}</p>` : ""}</article>`,
    ),
  );

  // Musikkønsker
  section(
    "musikk",
    "Musikkønsker",
    [...t.songs].sort(byTime("created_at")).map(
      (s) => `<article class="card row">
        ${s.image_url && /^https:\/\//.test(String(s.image_url)) ? `<img class="cover" src="${esc(s.image_url)}" alt="">` : ""}
        <div><h3>${esc(s.title)}</h3>${meta(esc(s.artist), `ønsket av ${who(s.guest_id)}`, esc(SONG_STATUS[String(s.status)] ?? s.status), s.list ? esc(s.list) : "")}</div></article>`,
    ),
  );

  // Beskjeder fra verten
  section(
    "beskjeder",
    "Beskjeder du sendte",
    [...t.broadcasts].sort(byTime("created_at")).map(
      (b) => `<article class="card"><h3>${esc(b.title)}</h3>${meta(when(b.created_at), b.important ? "viktig" : "")}${para(b.body)}</article>`,
    ),
  );

  // ---------- Golf-repair ----------
  const golf: string[] = [];
  const invites = [...t.golf_invites].sort((a, b) => String(names.get(Number(a.guest_id))).localeCompare(String(names.get(Number(b.guest_id))), "nb"));
  if (invites.length) {
    golf.push(
      `<h3 class="sub">Pasientene</h3><ul class="list">${invites
        .map((i) => `<li><b>${who(i.guest_id)}</b> ${meta(esc(INVITE[String(i.status)] ?? i.status), i.responded_at ? when(i.responded_at) : "")}</li>`)
        .join("")}</ul>`,
    );
  }
  const journals = t.golf_journals.filter((j) => j.diagnosis || j.prognosis || j.treatment);
  if (journals.length) {
    golf.push(
      `<h3 class="sub">Journaler</h3>` +
        journals
          .map(
            (j) => `<article class="card"><h3>${who(j.guest_id)}</h3>
            ${j.diagnosis ? `<p class="text"><b>Diagnose:</b> ${esc(j.diagnosis)}</p>` : ""}
            ${j.prognosis ? `<p class="text"><b>Prognose:</b> ${esc(j.prognosis)}</p>` : ""}
            ${j.treatment ? `<p class="text"><b>Behandling:</b> ${esc(j.treatment)}</p>` : ""}</article>`,
          )
          .join(""),
    );
  }
  if (t.golf_injuries.length) {
    golf.push(
      `<h3 class="sub">Skademeldinger</h3>` +
        [...t.golf_injuries]
          .sort(byTime("created_at"))
          .map(
            (x) => `<article class="card"><h3>${x.patient_id ? who(x.patient_id) : "Ukjent pasient"}</h3>
            ${meta(`meldt av ${who(x.reporter_id)}`, when(x.created_at))}${para(x.caption)}${gallery([x.media_key])}</article>`,
          )
          .join(""),
    );
  }
  if (t.golf_condition.length) {
    golf.push(
      `<h3 class="sub">Dagsform</h3><ul class="list">${[...t.golf_condition]
        .sort((a, b) => Number(b.score) - Number(a.score))
        .map((c) => `<li><b>${who(c.guest_id)}</b> ${esc(c.score)} av 10 ${meta(when(c.updated_at))}</li>`)
        .join("")}</ul>`,
    );
  }
  if (t.golf_blodprove.length) {
    golf.push(
      `<h3 class="sub">Blodprøven</h3>` +
        [...t.golf_blodprove]
          .sort((a, b) => Number(b.measured ?? -1) - Number(a.measured ?? -1))
          .map(
            (b) => `<article class="card"><h3>${who(b.guest_id)}</h3><ul class="facts">
            ${b.measured != null ? `<li>Målt: <b>${promille(b.measured)}</b></li>` : ""}
            ${b.guess != null ? `<li>Gjettet selv: ${promille(b.guess)}</li>` : ""}
            ${b.bet_on != null ? `<li>Tippet at ${who(b.bet_on)} ville blåse høyest</li>` : ""}
            ${b.sleep_hours != null ? `<li>Søvn natten før: ${esc(b.sleep_hours)} timer</li>` : ""}
            ${b.headache != null ? `<li>Hodepine: ${esc(b.headache)} av 5</li>` : ""}
            ${b.way_home ? `<li>Kom seg hjem: ${esc(b.way_home)}</li>` : ""}
            ${b.last_drink ? `<li>Siste drink: ${esc(b.last_drink)}</li>` : ""}</ul></article>`,
          )
          .join(""),
    );
  }
  if (t.golf_teams.length) {
    const score = new Map(t.golf_team_scores.map((s) => [Number(s.team_id), s.score]));
    const photo = new Map(t.golf_team_photos.map((p) => [Number(p.team_id), p.photo_key]));
    golf.push(
      `<h3 class="sub">Lagene</h3>` +
        [...t.golf_teams]
          .sort((a, b) => Number(a.id) - Number(b.id))
          .map((team) => {
            const members = t.golf_team_members.filter((m) => m.team_id === team.id).map((m) => who(m.guest_id));
            const s = score.get(Number(team.id));
            return `<article class="card"><h3>${esc(team.name || `Lag ${team.id}`)}</h3>
              ${meta(members.join(", "), s != null ? `${esc(s)} poeng` : "")}${gallery([photo.get(Number(team.id))])}</article>`;
          })
          .join(""),
    );
  }
  if (t.golf_discharges.length) {
    golf.push(
      `<h3 class="sub">Friskmeldinger</h3>` +
        t.golf_discharges
          .map((d) => `<article class="card"><h3>${who(d.guest_id)}</h3>${d.title ? `<p class="text"><b>${esc(d.title)}</b></p>` : ""}${para(d.note)}</article>`)
          .join(""),
    );
  }
  if (golf.length) sections.push({ id: "golf", title: "Golf-repair", count: t.golf_invites.length, html: golf.join("") });

  // Slettet eller skrevet om underveis
  section(
    "arkiv",
    "Slettet eller endret underveis",
    [...t.memory_archive]
      .filter((a) => !(a.source === "greeting_media" && a.event === "deleted")) // står allerede i hilsenen
      .sort(byTime("archived_at"))
      .map((a) => {
        const d = a.data as Row;
        const owner = d.guest_id ?? d.reporter_id ?? (a.source === "guests" ? d.id : undefined);
        const fields = ARCHIVE_FIELDS.filter(([k]) => d[k] !== undefined && d[k] !== null && d[k] !== "").map(([k, label]) => {
          const v = k === "guess" || k === "measured" ? promille(d[k]) : d[k];
          return `<li><b>${label}:</b> ${esc(v)}</li>`;
        });
        const keys = [d.media_key, d.photo_key, ...(Array.isArray(d.media) ? (d.media as Row[]).map((m) => m.media_key) : [])];
        return `<article class="card archived">
          <h3>${
            a.source === "greetings" && a.event === "replaced"
              ? "Tidligere versjon av hilsenen"
              : `${esc(SOURCE[String(a.source)] ?? a.source)} ${esc(EVENT[String(a.event)] ?? a.event)}`
          }</h3>
          ${meta(owner != null ? who(owner) : "", when(a.archived_at))}
          ${fields.length ? `<ul class="facts">${fields.join("")}</ul>` : ""}${gallery(keys)}</article>`;
      }),
    `<p class="intro">Alt som er slettet, byttet ut eller skrevet om, enten av gjesten selv eller av deg. Gjestene ser ikke dette.${
      removedGuests.size ? ` Fjernede gjester: ${[...removedGuests].map(who).join(", ")}.` : ""
    }</p>`,
  );

  const nav = sections.map((s) => `<a href="#${s.id}">${esc(s.title)} <span>${s.count}</span></a>`).join("");
  return `<!DOCTYPE html>
<html lang="nb">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Fredrik 50 – minnebok</title>
<style>
  :root { --red: #8f0e0e; --ink: #2f3a2c; --muted: #6f6a5c; --cream: #f4f0e8; --card: #fbf9f5; --line: #e0d5c3; }
  * { box-sizing: border-box; }
  body { margin: 0; font: 16px/1.5 -apple-system, BlinkMacSystemFont, "Helvetica Neue", Arial, sans-serif; color: var(--ink); background: var(--cream); }
  header { padding: 40px 20px 24px; text-align: center; }
  header h1 { margin: 0; font: 700 34px/1.1 Georgia, "Times New Roman", serif; color: var(--red); }
  header p { margin: 8px 0 0; color: var(--muted); }
  nav { display: flex; flex-wrap: wrap; gap: 8px; justify-content: center; padding: 0 16px 16px; }
  nav a { padding: 6px 12px; border-radius: 999px; background: var(--card); border: 1px solid var(--line); color: var(--ink); text-decoration: none; font-size: 14px; }
  nav a span { color: var(--muted); }
  main { max-width: 760px; margin: 0 auto; padding: 0 16px 60px; }
  section { margin-top: 32px; }
  h2 { font: 700 26px/1.2 Georgia, "Times New Roman", serif; color: var(--red); border-bottom: 2px solid var(--line); padding-bottom: 6px; }
  h3 { margin: 0 0 4px; font-size: 17px; display: flex; align-items: center; gap: 8px; }
  h3.sub { margin: 24px 0 8px; font-size: 19px; }
  .card { background: var(--card); border: 1px solid var(--line); border-radius: 14px; padding: 14px 16px; margin: 10px 0; }
  .card.row, .card.guest { display: flex; gap: 14px; align-items: flex-start; }
  .card.archived { background: #ece5d8; }
  .meta { color: var(--muted); font-size: 13px; }
  .text { white-space: pre-wrap; margin: 8px 0 0; }
  .reply { margin: 8px 0 0; padding: 8px 12px; border-left: 3px solid var(--red); background: var(--cream); white-space: pre-wrap; }
  .intro { color: var(--muted); }
  .year { color: var(--red); }
  .avatar { width: 28px; height: 28px; border-radius: 50%; object-fit: cover; }
  .portrait { width: 72px; height: 72px; border-radius: 50%; object-fit: cover; flex: none; }
  .cover { width: 56px; height: 56px; border-radius: 8px; flex: none; }
  .media { display: grid; grid-template-columns: repeat(auto-fill, minmax(200px, 1fr)); gap: 8px; margin-top: 10px; }
  .media img, .media video { width: 100%; border-radius: 10px; display: block; background: #000; }
  .media img { aspect-ratio: auto; }
  .comments, .list, .facts { margin: 8px 0 0; padding-left: 18px; }
  .comments li, .list li, .facts li { margin: 4px 0; }
  .facts li { white-space: pre-wrap; }
  .list .meta { display: inline; }
  footer { text-align: center; color: var(--muted); font-size: 13px; padding: 20px; }
</style>
</head>
<body>
<header>
  <h1>Fredrik 50</h1>
  <p>Minnebok med alt gjestene skrev, delte og fant på. Laget ${esc(when(book.generated_at))}.</p>
</header>
<nav>${nav}</nav>
<main>
${sections.map((s) => `<section id="${s.id}"><h2>${esc(s.title)}</h2>${s.html}</section>`).join("\n")}
</main>
<footer>${book.media.length === 1 ? "1 bilde eller video" : `${book.media.length} bilder og videoer`}</footer>
</body>
</html>`;
}

export const memoryBookRoutes: Route[] = [
  [
    "GET",
    "/host/minnebok",
    async (ctx) => {
      requireHost(ctx);
      return collectMemoryBook(ctx.env);
    },
  ],
  [
    "GET",
    "/host/minnebok/side",
    async (ctx) => {
      requireHost(ctx);
      // ?offline=1 gir lenker til media/ ved siden av filen, slik nedlastingen i appen lagrer dem.
      const base = ctx.url.searchParams.get("offline") === "1" ? "media/" : `${ctx.url.origin}/media/`;
      const html = renderMemoryBook(await collectMemoryBook(ctx.env), base);
      return new Response(html, { headers: { "content-type": "text/html; charset=utf-8", "cache-control": "no-store" } });
    },
  ],
];
