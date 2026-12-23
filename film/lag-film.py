#!/usr/bin/env python3
"""
Lager minnefilmen (MP4, 1080p) fra den nedlastede minneboken.

1. I appen: Vert > Minnebok > «Last ned alt med bilder og video». Send zip-filen til Macen
   og pakk den ut. Mappen har film.json og media/.
2. Installer ffmpeg én gang:  brew install ffmpeg
3. Kjør:
     python3 film/lag-film.py "~/Downloads/Fredrik 50 minnebok"
   eller med musikk under hele filmen (lyden fra videoene blir liggende over):
     python3 film/lag-film.py "~/Downloads/Fredrik 50 minnebok" --musikk sang.mp3

Filmen havner i samme mappe som minnefilm.mp4. Rekkefølgen og tekstene kommer fra film.json,
som serveren lager (backend/src/film.ts): minnene år for år, så resten etter når det skjedde.
Vil du klippe selv, kan du heller dra minnefilm.mp4 inn i iMovie.

Bare Python 3 og ffmpeg trengs. Ingen andre pakker.
"""

import argparse
import json
import os
import shutil
import subprocess
import sys
import tempfile
import textwrap
from pathlib import Path

W, H, FPS = 1920, 1080, 30
FADE = 0.5
CREAM = "0xf4f0e8"
MUTED = "0xc9bfae"
DARK = "0x1c1712"

FONTS_SERIF = [
    "/System/Library/Fonts/Supplemental/Georgia.ttf",
    "/Library/Fonts/Georgia.ttf",
    "/usr/share/fonts/truetype/dejavu/DejaVuSerif.ttf",
]
FONTS_SANS = [
    "/System/Library/Fonts/Supplemental/Arial.ttf",
    "/System/Library/Fonts/Helvetica.ttc",
    "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
]


def find_font(candidates):
    for f in candidates:
        if os.path.exists(f):
            return f
    try:
        out = subprocess.run(["fc-match", "-f", "%{file}", "serif"], capture_output=True, text=True).stdout.strip()
        if out:
            return out
    except FileNotFoundError:
        pass
    sys.exit("Fant ingen skrift. Oppgi en med --skrift /sti/til/skrift.ttf")


def esc(v):
    """Verdi i et ffmpeg-filter (sti til skrift eller tekstfil)."""
    return str(v).replace("\\", "\\\\").replace(":", "\\:").replace("'", "\\'").replace(",", "\\,")


def run(cmd):
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode != 0:
        sys.stderr.write(r.stderr[-3000:])
        raise RuntimeError("ffmpeg feilet")


def has_audio(path):
    r = subprocess.run(
        ["ffprobe", "-v", "error", "-select_streams", "a", "-show_entries", "stream=index", "-of", "csv=p=0", str(path)],
        capture_output=True, text=True,
    )
    return bool(r.stdout.strip())


def duration(path):
    r = subprocess.run(
        ["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", str(path)],
        capture_output=True, text=True,
    )
    try:
        return float(r.stdout.strip())
    except ValueError:
        return 0.0


class Renderer:
    def __init__(self, work, serif, sans):
        self.work = work
        self.serif = serif
        self.sans = sans
        self.n = 0

    def textfile(self, text):
        self.n += 1
        p = self.work / f"t{self.n}.txt"
        p.write_text(text, encoding="utf-8")
        return p

    def lines(self, text, width):
        out = []
        for para in text.strip().splitlines():
            out.extend(textwrap.wrap(para, width) or [""])
        return out

    def centered(self, lines, font, size, color, y_center, line_h=None, box=False):
        """Én drawtext per linje, så hver linje blir sentrert."""
        line_h = line_h or int(size * 1.35)
        top = y_center - len(lines) * line_h / 2
        parts = []
        for i, line in enumerate(lines):
            if not line.strip():
                continue
            tf = self.textfile(line)
            extra = ":box=1:boxcolor=black@0.55:boxborderw=14" if box else ""
            parts.append(
                f"drawtext=fontfile='{esc(font)}':textfile='{esc(tf)}':expansion=none:fontsize={size}:"
                f"fontcolor={color}:x=(w-text_w)/2:y={int(top + i * line_h)}{extra}"
            )
        return parts

    def caption(self, text, who, until=None):
        """Tekst nederst på et bilde eller en video."""
        lines = self.lines(text, 60)[:4] if text else []
        parts = []
        bottom = H - 70
        if who:
            parts += self.centered([who], self.sans, 30, MUTED, bottom, box=True)
            bottom -= 58
        if lines:
            parts += self.centered(lines, self.serif, 44, CREAM, bottom - (len(lines) - 1) * 30, line_h=60, box=True)
        if until is not None:
            parts = [p + f":enable='lt(t,{until})'" for p in parts]
        return parts

    def fades(self, dur):
        return [f"fade=t=in:st=0:d={FADE}", f"fade=t=out:st={max(0, dur - FADE):.2f}:d={FADE}"]

    def encode(self, inputs, vfilter, afilter, dur, out):
        cmd = ["ffmpeg", "-y", "-v", "error", *inputs, "-filter_complex", f"{vfilter};{afilter}", "-map", "[v]", "-map", "[a]"]
        cmd += ["-t", f"{dur:.2f}", "-r", str(FPS), "-c:v", "libx264", "-preset", "veryfast", "-crf", "19", "-pix_fmt", "yuv420p"]
        cmd += ["-c:a", "aac", "-b:a", "192k", "-ar", "48000", "-ac", "2", str(out)]
        run(cmd)

    def silence(self, dur):
        return f"anullsrc=r=48000:cl=stereo,atrim=0:{dur:.2f}[a]"

    def card(self, parts, dur, out):
        v = f"color=c={DARK}:s={W}x{H}:r={FPS}:d={dur:.2f}," + ",".join(parts + self.fades(dur)) + ",format=yuv420p[v]"
        self.encode([], v, self.silence(dur), dur, out)

    def title(self, s, out):
        dur = float(s["seconds"])
        parts = self.centered([s["title"]], self.serif, 150, CREAM, H / 2 - 30)
        parts += self.centered([s["subtitle"].upper()], self.sans, 34, MUTED, H / 2 + 90)
        self.card(parts, dur, out)

    def text(self, s, out):
        dur = float(s["seconds"])
        lines = self.lines(s["text"], 46)[:12]
        parts = self.centered(lines, self.serif, 52, CREAM, H / 2 - 30, line_h=72)
        if s.get("who"):
            parts += self.centered([s["who"]], self.sans, 32, MUTED, H / 2 + len(lines) * 36 + 40)
        self.card(parts, dur, out)

    def image(self, s, path, out):
        dur = float(s["seconds"])
        # Uskarp kopi av bildet bak, så stående bilder fyller skjermen. Uskarpheten lages i lav oppløsning.
        v = (
            f"[0:v]split=2[b][f];"
            f"[b]scale={W // 4}:{H // 4}:force_original_aspect_ratio=increase,crop={W // 4}:{H // 4},boxblur=12,"
            f"scale={W}:{H},eq=brightness=-0.25[bg];"
            f"[f]scale={W}:{H}:force_original_aspect_ratio=decrease[fg];"
            f"[bg][fg]overlay=(W-w)/2:(H-h)/2," + ",".join(self.caption(s.get("text", ""), s.get("who")) + self.fades(dur))
            + ",fps=30,format=yuv420p[v]"
        )
        self.encode(["-loop", "1", "-t", f"{dur:.2f}", "-i", str(path)], v, self.silence(dur), dur, out)

    def video(self, s, path, out):
        dur = duration(path) or float(s.get("seconds") or 10)
        caption = self.caption(s.get("text", ""), s.get("who"), until=6)
        v = (
            f"[0:v]scale={W}:{H}:force_original_aspect_ratio=decrease,pad={W}:{H}:(ow-iw)/2:(oh-ih)/2:color=black,setsar=1,"
            + ",".join(caption + self.fades(dur)) + ",fps=30,format=yuv420p[v]"
        )
        v = v.replace(",,", ",")
        if has_audio(path):
            a = f"[0:a]aresample=48000,aformat=channel_layouts=stereo,afade=t=in:d={FADE},afade=t=out:st={max(0, dur - FADE):.2f}:d={FADE},apad[a]"
        else:
            a = self.silence(dur)
        self.encode(["-i", str(path)], v, a, dur, out)


def main():
    ap = argparse.ArgumentParser(description="Lager minnefilmen fra den nedlastede minneboken.")
    ap.add_argument("mappe", help="Den utpakkede minnebok-mappen (med film.json og media/)")
    ap.add_argument("--ut", help="Filnavn for filmen (standard: minnefilm.mp4 i mappen)")
    ap.add_argument("--musikk", help="Lydfil som spilles under hele filmen")
    ap.add_argument("--musikkvolum", type=float, default=0.25, help="Volum på musikken, 0–1 (standard 0.25)")
    ap.add_argument("--skrift", help="Skrift (.ttf) for tekst, hvis standard mangler")
    args = ap.parse_args()

    if not shutil.which("ffmpeg"):
        sys.exit("Fant ikke ffmpeg. Installer med:  brew install ffmpeg")
    folder = Path(os.path.expanduser(args.mappe))
    manifest = folder / "film.json"
    if not manifest.exists():
        sys.exit(f"Fant ikke {manifest}. Last ned minneboken på nytt fra appen.")
    film = json.loads(manifest.read_text(encoding="utf-8"))
    slides = film["slides"]
    out_file = Path(os.path.expanduser(args.ut)) if args.ut else folder / "minnefilm.mp4"

    serif = args.skrift or find_font(FONTS_SERIF)
    sans = args.skrift or find_font(FONTS_SANS)
    with tempfile.TemporaryDirectory(prefix="minnefilm-") as tmp:
        work = Path(tmp)
        r = Renderer(work, serif, sans)
        parts = []
        skipped = 0
        for i, s in enumerate(slides):
            out = work / f"del{i:04d}.mp4"
            print(f"\r{i + 1} av {len(slides)} …", end="", flush=True)
            try:
                if s["kind"] == "title":
                    r.title(s, out)
                elif s["kind"] == "text":
                    r.text(s, out)
                else:
                    path = folder / "media" / s["media_key"]
                    if not path.exists():
                        skipped += 1
                        continue
                    (r.video if s["kind"] == "video" else r.image)(s, path, out)
            except RuntimeError:
                print(f"\nHoppet over {s.get('media_key') or s['kind']} (ffmpeg klarte den ikke).")
                skipped += 1
                continue
            parts.append(out)
        print()
        if not parts:
            sys.exit("Ingenting å lage film av.")

        listing = work / "deler.txt"
        listing.write_text("".join(f"file '{p}'\n" for p in parts), encoding="utf-8")
        joined = work / "samlet.mp4"
        run(["ffmpeg", "-y", "-v", "error", "-f", "concat", "-safe", "0", "-i", str(listing), "-c", "copy", str(joined)])

        if args.musikk:
            total = duration(joined)
            vol = max(0.0, min(1.0, args.musikkvolum))
            run([
                "ffmpeg", "-y", "-v", "error", "-i", str(joined), "-stream_loop", "-1", "-i", os.path.expanduser(args.musikk),
                "-filter_complex",
                f"[1:a]volume={vol},afade=t=out:st={max(0, total - 4):.2f}:d=4,atrim=0:{total:.2f}[m];"
                f"[0:a][m]amix=inputs=2:duration=first:normalize=0[a]",
                "-map", "0:v", "-map", "[a]", "-c:v", "copy", "-c:a", "aac", "-b:a", "192k", str(out_file),
            ])
        else:
            shutil.move(str(joined), out_file)

    mins = duration(out_file) / 60
    print(f"Ferdig: {out_file} ({mins:.1f} min)" + (f". {skipped} fil(er) manglet eller feilet." if skipped else ""))


if __name__ == "__main__":
    main()
