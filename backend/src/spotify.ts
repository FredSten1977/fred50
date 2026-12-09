// Søk etter enkeltlåter i Spotify (Client Credentials). Bare låter, aldri album.

import { type Env, type Route, HttpError, requireMe } from "./util";

let cached: { token: string; expires: number } | null = null;

async function appToken(env: Env): Promise<string> {
  if (!env.SPOTIFY_CLIENT_ID || !env.SPOTIFY_CLIENT_SECRET) throw new HttpError(503, "Spotify-søk er ikke satt opp ennå");
  if (cached && cached.expires > Date.now() + 60_000) return cached.token;
  const res = await fetch("https://accounts.spotify.com/api/token", {
    method: "POST",
    headers: {
      authorization: `Basic ${btoa(`${env.SPOTIFY_CLIENT_ID}:${env.SPOTIFY_CLIENT_SECRET}`)}`,
      "content-type": "application/x-www-form-urlencoded",
    },
    body: "grant_type=client_credentials",
  });
  if (!res.ok) throw new HttpError(502, "Fikk ikke kontakt med Spotify");
  const j = (await res.json()) as { access_token: string; expires_in: number };
  cached = { token: j.access_token, expires: Date.now() + j.expires_in * 1000 };
  return cached.token;
}

export interface Track {
  spotify_id: string;
  title: string;
  artist: string;
  album: string;
  image_url: string | null;
  duration_ms: number;
  url: string;
}

interface SpotifyTrack {
  id: string;
  name: string;
  duration_ms: number;
  artists: { name: string }[];
  album: { name: string; images: { url: string; width: number }[] };
  external_urls: { spotify: string };
}

export function toTrack(t: SpotifyTrack): Track {
  const images = [...(t.album.images ?? [])].sort((a, b) => a.width - b.width);
  return {
    spotify_id: t.id,
    title: t.name,
    artist: t.artists.map((a) => a.name).join(", "),
    album: t.album.name,
    image_url: (images.find((i) => i.width >= 200) ?? images.at(-1))?.url ?? null,
    duration_ms: t.duration_ms,
    url: t.external_urls.spotify,
  };
}

export async function searchTracks(env: Env, q: string): Promise<Track[]> {
  const token = await appToken(env);
  const url = `https://api.spotify.com/v1/search?type=track&market=NO&limit=10&q=${encodeURIComponent(q)}`;
  const res = await fetch(url, { headers: { authorization: `Bearer ${token}` } });
  if (!res.ok) throw new HttpError(502, "Spotify-søket feilet");
  const j = (await res.json()) as { tracks: { items: SpotifyTrack[] } };
  return j.tracks.items.map(toTrack);
}

/** Henter én låt, så et forslag alltid er en ekte Spotify-låt. */
export async function getTrack(env: Env, id: string): Promise<Track> {
  if (!/^[A-Za-z0-9]{22}$/.test(id)) throw new HttpError(400, "Ugyldig Spotify-ID");
  const token = await appToken(env);
  const res = await fetch(`https://api.spotify.com/v1/tracks/${id}?market=NO`, { headers: { authorization: `Bearer ${token}` } });
  if (res.status === 404 || res.status === 400) throw new HttpError(404, "Fant ikke låten på Spotify");
  if (!res.ok) throw new HttpError(502, "Fikk ikke kontakt med Spotify");
  return toTrack((await res.json()) as SpotifyTrack);
}

export const spotifyRoutes: Route[] = [
  [
    "GET",
    "/spotify/search",
    async (ctx) => {
      requireMe(ctx);
      const q = (ctx.url.searchParams.get("q") ?? "").trim();
      if (q.length < 2) return { tracks: [] };
      return { tracks: await searchTracks(ctx.env, q.slice(0, 100)) };
    },
  ],
];
