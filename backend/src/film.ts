// Minnefilmen: alt med bilder, video og tekst fra appen, satt i tidsrekkefølge, så verten
// kan lage en film som oppsummerer alle minnene. Bare verten ser den.
//
// Rekkefølgen:
//   1. Minner med årstall, år for år (gjestens eget årstall vinner over bildets dato).
//   2. Minner uten årstall. Har bildet en opptaksdato (media_meta, migrering 0023), brukes året fra den.
//   3. Alt annet (hilsener, Wall, skademeldinger og lagbilder) etter når det skjedde: når bildet
//      eller videoen ble tatt, ellers når det ble delt. Hver måned blir et kapittel, og en dag
//      med mye (festen) blir et eget kapittel.
//
// Det som er slettet underveis (minnearkivet) er ikke med. Det ligger fortsatt i minneboken.
//
// Svaret har både kapitlene (oversikt) og en flat liste med «slides». Avspilleren i appen
// (GET /host/film/side) og skriptet som lager selve filmfilen (film/lag-film.py) bruker slides.

import { type MemoryBook, collectMemoryBook } from "./minnebok";
import { type Route, requireHost } from "./util";

type Row = Record<string, unknown>;

export type FilmMedia = { key: string; type: "image" | "video"; taken_at: string | null; duration: number | null };
export type FilmScene = {
  source: "memories" | "greetings" | "posts" | "golf_injuries" | "golf_team_photos";
  id: number;
  at: string | null; // tidspunktet scenen er sortert etter (ISO, UTC)
  year: number | null;
  who: string | null;
  text: string;
  media: FilmMedia[];
};
export type FilmChapter = { title: string; kind: "year" | "undated" | "period"; scenes: FilmScene[] };
export type FilmSlide =
  | { kind: "title"; title: string; subtitle: string; seconds: number }
  | { kind: "text"; text: string; who: string | null; seconds: number }
  | { kind: "image"; media_key: string; text: string; who: string | null; seconds: number }
  | { kind: "video"; media_key: string; text: string; who: string | null; seconds: number | null };
export type Film = { generated_at: string; chapters: FilmChapter[]; slides: FilmSlide[]; media: string[]; seconds: number };

/** Sekunder per bilde, og for en tittel. Tekst får tid etter lengden. */
export const IMAGE_SECONDS = 5;
export const TITLE_SECONDS = 3;
/** Lengre tekst enn dette vises på et eget tekstkort før bildet, ikke oppå det. */
export const MAX_CAPTION = 160;
/** En dag med minst så mange scener blir et eget kapittel. */
const DAY_CHAPTER_MIN = 5;

export const textSeconds = (t: string) => Math.min(12, Math.max(4, Math.round(3 + t.trim().split(/\s+/).length / 3)));

const oslo = (opts: Intl.DateTimeFormatOptions) => new Intl.DateTimeFormat("nb-NO", { timeZone: "Europe/Oslo", ...opts });
const dayFmt = oslo({ weekday: "long", day: "numeric", month: "long", year: "numeric" });
const monthFmt = oslo({ month: "long", year: "numeric" });
const dayKeyFmt = oslo({ year: "numeric", month: "2-digit", day: "2-digit" });
const cap = (s: string) => s.charAt(0).toUpperCase() + s.slice(1);

const str = (v: unknown) => (typeof v === "string" ? v : "");
const num = (v: unknown) => (typeof v === "number" ? v : null);
const validTime = (v: unknown) => (typeof v === "string" && !isNaN(new Date(v).getTime()) ? v : null);

export function buildFilm(book: MemoryBook): Film {
  const t = book.tables;
  const names = new Map<number, string>();
  for (const g of t.guests) names.set(g.id as number, String(g.name));
  const who = (id: unknown) => names.get(Number(id)) ?? null;
  const meta = new Map<string, Row>();
  for (const m of t.media_meta ?? []) meta.set(String(m.media_key), m);
  const media = (key: unknown, type: unknown): FilmMedia | null => {
    if (typeof key !== "string" || !key) return null;
    const m = meta.get(key);
    const video = type === "video" || /\.(mp4|mov)$/.test(key);
    return { key, type: video ? "video" : "image", taken_at: validTime(m?.taken_at), duration: num(m?.duration) };
  };
  const firstTaken = (ms: FilmMedia[]) => ms.map((m) => m.taken_at).filter((x): x is string => !!x).sort()[0] ?? null;
  const list = (...ms: (FilmMedia | null)[]) => ms.filter((m): m is FilmMedia => !!m);

  // 1 og 2: minnene.
  const byYear = new Map<number, FilmScene[]>();
  const undated: FilmScene[] = [];
  for (const m of t.memories) {
    const ms = list(media(m.media_key, m.media_type));
    const taken = firstTaken(ms);
    let year = num(m.year);
    if (year === null && taken) year = new Date(taken).getUTCFullYear();
    const scene: FilmScene = { source: "memories", id: m.id as number, at: taken ?? validTime(m.created_at), year, who: who(m.guest_id), text: str(m.text), media: ms };
    if (year === null) undated.push(scene);
    else byYear.set(year, [...(byYear.get(year) ?? []), scene]);
  }

  // 3: det som skjedde mens appen var i bruk.
  const timed: FilmScene[] = [];
  const gm = new Map<number, Row[]>();
  for (const r of t.greeting_media ?? []) gm.set(r.greeting_id as number, [...(gm.get(r.greeting_id as number) ?? []), r]);
  for (const g of t.greetings) {
    const ms = list(...(gm.get(g.id as number) ?? []).sort((a, b) => Number(a.position) - Number(b.position)).map((r) => media(r.media_key, r.media_type)));
    timed.push({ source: "greetings", id: g.id as number, at: validTime(g.created_at), year: null, who: who(g.guest_id), text: str(g.text), media: ms });
  }
  for (const p of t.posts) {
    const ms = list(media(p.media_key, p.media_type));
    timed.push({ source: "posts", id: p.id as number, at: firstTaken(ms) ?? validTime(p.created_at), year: null, who: who(p.guest_id), text: str(p.text), media: ms });
  }
  for (const i of t.golf_injuries ?? []) {
    const ms = list(media(i.media_key, i.media_type));
    const patient = who(i.patient_id);
    const text = [patient ? `Pasient: ${patient}` : "", str(i.caption)].filter(Boolean).join("\n");
    timed.push({ source: "golf_injuries", id: i.id as number, at: firstTaken(ms) ?? validTime(i.created_at), year: null, who: who(i.reporter_id), text, media: ms });
  }
  const teamName = new Map<number, string>();
  for (const tm of t.golf_teams ?? []) teamName.set(tm.id as number, str(tm.name) || `Lag ${tm.id}`);
  for (const p of t.golf_team_photos ?? []) {
    const ms = list(media(p.photo_key, "image"));
    const team = p.team_id as number;
    timed.push({ source: "golf_team_photos", id: team, at: firstTaken(ms) ?? validTime(p.updated_at), year: null, who: null, text: teamName.get(team) ?? `Lag ${team}`, media: ms });
  }

  const byAt = (a: FilmScene, b: FilmScene) => String(a.at ?? "").localeCompare(String(b.at ?? "")) || a.id - b.id;
  const chapters: FilmChapter[] = [];
  for (const year of [...byYear.keys()].sort((a, b) => a - b)) {
    chapters.push({ title: String(year), kind: "year", scenes: byYear.get(year)!.sort(byAt) });
  }
  if (undated.length) chapters.push({ title: "Uten årstall", kind: "undated", scenes: undated.sort(byAt) });

  timed.sort(byAt);
  const perDay = new Map<string, number>();
  for (const s of timed) if (s.at) perDay.set(dayKeyFmt.format(new Date(s.at)), (perDay.get(dayKeyFmt.format(new Date(s.at))) ?? 0) + 1);
  for (const s of timed) {
    let title = "Uten dato";
    if (s.at) {
      const d = new Date(s.at);
      title = (perDay.get(dayKeyFmt.format(d)) ?? 0) >= DAY_CHAPTER_MIN ? cap(dayFmt.format(d)) : cap(monthFmt.format(d));
    }
    const last = chapters[chapters.length - 1];
    if (last?.kind === "period" && last.title === title) last.scenes.push(s);
    else chapters.push({ title, kind: "period", scenes: [s] });
  }

  // Tom scene (verken tekst eller bilde) hoppes over.
  for (const c of chapters) c.scenes = c.scenes.filter((s) => s.text.trim() || s.media.length);
  const kept = chapters.filter((c) => c.scenes.length);

  const slides: FilmSlide[] = [];
  for (const c of kept) {
    const n = c.scenes.length;
    slides.push({ kind: "title", title: c.title, subtitle: n === 1 ? "1 minne" : `${n} minner`, seconds: TITLE_SECONDS });
    for (const s of c.scenes) {
      const text = s.text.trim();
      if (!s.media.length || text.length > MAX_CAPTION) slides.push({ kind: "text", text, who: s.who, seconds: textSeconds(text) });
      s.media.forEach((m, i) => {
        const caption = i === 0 && text.length <= MAX_CAPTION ? text : "";
        if (m.type === "video") slides.push({ kind: "video", media_key: m.key, text: caption, who: s.who, seconds: m.duration });
        else slides.push({ kind: "image", media_key: m.key, text: caption, who: s.who, seconds: IMAGE_SECONDS });
      });
    }
  }
  const mediaKeys = [...new Set(slides.flatMap((s) => ("media_key" in s ? [s.media_key] : [])))];
  // Video uten kjent lengde regnes som 15 sekunder i anslaget.
  const seconds = slides.reduce((sum, s) => sum + (s.seconds ?? 15), 0);
  return { generated_at: book.generated_at, chapters: kept, slides, media: mediaKeys, seconds };
}

// ---------- avspilleren ----------

/** JSON inne i <script>: «</» kan ikke stå der. */
const scriptJson = (v: unknown) => JSON.stringify(v).replace(/</g, "\\u003c");

export function renderFilmPage(film: Film, mediaBase: string): string {
  const mins = Math.round(film.seconds / 60);
  return `<!DOCTYPE html>
<html lang="nb">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<title>Fredrik 50 – minnefilm</title>
<style>
  * { box-sizing: border-box; }
  html, body { margin: 0; height: 100%; background: #000; color: #f4f0e8; font: 17px/1.45 -apple-system, BlinkMacSystemFont, "Helvetica Neue", Arial, sans-serif; overflow: hidden; }
  #stage { position: fixed; inset: 0; display: flex; align-items: center; justify-content: center; }
  .slide { position: absolute; inset: 0; display: flex; align-items: center; justify-content: center; opacity: 0; transition: opacity .8s ease; }
  .slide.on { opacity: 1; }
  .bg { position: absolute; inset: -40px; background-size: cover; background-position: center; filter: blur(30px) brightness(.45); }
  .slide img, .slide video { position: relative; max-width: 100%; max-height: 100%; object-fit: contain; }
  .slide img.kb { animation: kb var(--d, 5s) ease-out forwards; }
  @keyframes kb { from { transform: scale(1); } to { transform: scale(1.06); } }
  .title h1 { margin: 0; font: 700 clamp(48px, 14vw, 140px)/1 Georgia, "Times New Roman", serif; color: #f4f0e8; text-align: center; }
  .title p { margin: 12px 0 0; text-align: center; color: #c9bfae; letter-spacing: .08em; text-transform: uppercase; font-size: 14px; }
  .card { max-width: 760px; padding: 0 28px; text-align: center; font: 400 clamp(20px, 3.6vw, 34px)/1.4 Georgia, "Times New Roman", serif; white-space: pre-wrap; }
  .who { margin-top: 18px; font: 600 15px/1.3 -apple-system, sans-serif; color: #c9bfae; }
  .caption { position: absolute; left: 0; right: 0; bottom: 0; padding: 40px 24px calc(22px + env(safe-area-inset-bottom)); background: linear-gradient(transparent, rgba(0,0,0,.75)); text-align: center; white-space: pre-wrap; }
  .caption .who { margin-top: 6px; }
  #start { position: fixed; inset: 0; display: flex; flex-direction: column; align-items: center; justify-content: center; gap: 14px; background: #1c1712; z-index: 5; text-align: center; padding: 24px; }
  #start h1 { margin: 0; font: 700 40px/1.1 Georgia, serif; color: #f4f0e8; }
  #start p { margin: 0; color: #c9bfae; }
  #start button { margin-top: 10px; padding: 14px 30px; border-radius: 999px; border: 0; background: #8f0e0e; color: #fff; font: 600 18px -apple-system, sans-serif; }
  #bar { position: fixed; left: 0; right: 0; bottom: 0; height: 3px; background: rgba(255,255,255,.15); z-index: 4; }
  #bar div { height: 100%; width: 0; background: #8f0e0e; transition: width .4s; }
  #nav { position: fixed; top: calc(10px + env(safe-area-inset-top)); right: 12px; z-index: 4; display: flex; gap: 8px; opacity: .55; }
  #nav button { background: rgba(0,0,0,.5); color: #fff; border: 1px solid rgba(255,255,255,.3); border-radius: 999px; padding: 6px 12px; font-size: 14px; }
</style>
</head>
<body>
<div id="stage"></div>
<div id="bar"><div></div></div>
<div id="nav"><button id="prev" aria-label="Forrige">‹</button><button id="pause">Pause</button><button id="next" aria-label="Neste">›</button></div>
<div id="start">
  <h1>Fredrik 50</h1>
  <p>Minnefilm med ${film.slides.length} bilder, videoer og kort. Omtrent ${mins} ${mins === 1 ? "minutt" : "minutter"}.</p>
  <button id="go">Spill av</button>
</div>
<script type="application/json" id="film">${scriptJson(film.slides)}</script>
<script>
(() => {
  const slides = JSON.parse(document.getElementById("film").textContent);
  const base = ${scriptJson(mediaBase)};
  const stage = document.getElementById("stage");
  const bar = document.querySelector("#bar div");
  let i = -1, timer = null, paused = false, current = null;

  const el = (tag, cls, text) => { const e = document.createElement(tag); if (cls) e.className = cls; if (text) e.textContent = text; return e; };
  const caption = (s) => {
    if (!s.text && !s.who) return null;
    const c = el("div", "caption", s.text || "");
    if (s.who) c.appendChild(el("div", "who", s.who));
    return c;
  };

  function build(s) {
    const d = el("div", "slide " + s.kind);
    if (s.kind === "title") {
      const w = el("div"); w.appendChild(el("h1", "", s.title)); w.appendChild(el("p", "", s.subtitle)); d.appendChild(w);
    } else if (s.kind === "text") {
      const c = el("div", "card", s.text); if (s.who) c.appendChild(el("div", "who", s.who)); d.appendChild(c);
    } else {
      const src = base + s.media_key;
      const bg = el("div", "bg");
      if (s.kind === "image") {
        bg.style.backgroundImage = "url(" + JSON.stringify(src) + ")";
        d.appendChild(bg);
        const img = el("img", "kb"); img.src = src; img.alt = ""; img.style.setProperty("--d", s.seconds + "s"); d.appendChild(img);
      } else {
        d.appendChild(bg);
        const v = el("video"); v.src = src; v.playsInline = true; v.setAttribute("playsinline", ""); v.preload = "auto"; d.appendChild(v);
      }
      const c = caption(s); if (c) d.appendChild(c);
    }
    return d;
  }

  function show(n) {
    clearTimeout(timer);
    if (n < 0) n = 0;
    if (n >= slides.length) { bar.style.width = "100%"; return; }
    i = n;
    const s = slides[i];
    const next = build(s);
    stage.appendChild(next);
    requestAnimationFrame(() => next.classList.add("on"));
    if (current) { const old = current; old.classList.remove("on"); old.querySelector("video")?.pause(); setTimeout(() => old.remove(), 900); }
    current = next;
    bar.style.width = ((i + 1) / slides.length * 100) + "%";
    // Forhåndslast neste bilde.
    const nx = slides[i + 1]; if (nx && nx.kind === "image") { const p = new Image(); p.src = base + nx.media_key; }
    const v = next.querySelector("video");
    if (v) {
      v.onended = () => { if (!paused) show(i + 1); };
      v.onerror = () => { if (!paused) show(i + 1); };
      if (!paused) v.play().catch(() => {});
    } else if (!paused) {
      timer = setTimeout(() => show(i + 1), s.seconds * 1000);
    }
  }

  document.getElementById("go").onclick = () => {
    document.getElementById("start").remove();
    document.documentElement.requestFullscreen?.().catch(() => {});
    show(0);
  };
  document.getElementById("next").onclick = () => show(i + 1);
  document.getElementById("prev").onclick = () => show(i - 1);
  document.getElementById("pause").onclick = (e) => {
    paused = !paused;
    e.target.textContent = paused ? "Spill" : "Pause";
    const v = current?.querySelector("video");
    if (paused) { clearTimeout(timer); v?.pause(); }
    else if (v) v.play().catch(() => {});
    else show(i + 1);
  };
  document.addEventListener("keydown", (e) => {
    if (e.key === "ArrowRight") show(i + 1);
    else if (e.key === "ArrowLeft") show(i - 1);
    else if (e.key === " ") document.getElementById("pause").click();
  });
})();
</script>
</body>
</html>`;
}

export const filmRoutes: Route[] = [
  [
    "GET",
    "/host/film",
    async (ctx) => {
      requireHost(ctx);
      return buildFilm(await collectMemoryBook(ctx.env));
    },
  ],
  [
    "GET",
    "/host/film/side",
    async (ctx) => {
      requireHost(ctx);
      // ?offline=1 gir lenker til media/ ved siden av filen, som i den nedlastede minneboken.
      const base = ctx.url.searchParams.get("offline") === "1" ? "media/" : `${ctx.url.origin}/media/`;
      const html = renderFilmPage(buildFilm(await collectMemoryBook(ctx.env)), base);
      return new Response(html, { headers: { "content-type": "text/html; charset=utf-8", "cache-control": "no-store" } });
    },
  ],
];
