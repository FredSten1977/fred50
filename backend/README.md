# Fredrik 50 – API (Cloudflare Worker)

TypeScript-Worker med D1 (`fred50`) og R2 (`fred50-media`). Deployes automatisk ved merge til main.

```bash
npm ci
npm run dev          # lokalt, med .dev.vars (se .dev.vars.example)
npm run typecheck && npm test
```

| Endepunkt | Hva |
|---|---|
| `POST /login` `{code}` | Firesifret kode → token (lagres i appen, så gjesten er logget inn videre) |
| `POST /rsvp` | `coming` / `declined` (avmelding krever melding til Fredrik) |
| `GET /spotify/search?q=` | Ekte Spotify-låter (bare enkeltlåter) |
| `GET /soundcloud/search?q=` | DJ-sett fra SoundCloud (når gjesten har valgt DJ set) |
| `GET/POST /songs`, `POST /songs/:id/decision` | Forslag (`spotify_id` eller `soundcloud_urn`) → verten legger i `early`, `late`, `dj` eller avviser. SoundCloud-sett kan bare legges i `dj` |
| `POST /soundcloud/connect`, `GET /soundcloud/status`, `POST /soundcloud/sync` | Verten kobler til SoundCloud. Godkjente DJ-sett legges i «Fred50 DJ-sett», som lages automatisk |
| `POST /media` | Rå bilde/video (JPEG, PNG, HEIC, MP4, MOV) → `key` |
| `GET/POST /posts`, `POST /posts/:id/like` | Wall med tekst, bilde og video |
| `GET/POST /memories` | Minner med bilde, tekst og år gjesten velger (1976–2027) |
| `GET/POST /messages` | Melding fra gjest til vert |
| `GET/POST/DELETE /greetings/mine` | Gjestens egen hilsen til Fredrik |
| `GET /greetings` | Hilsenboken (bare verten) |
| `POST /messages/:id/reply` | Verten svarer på en melding (push til gjesten) |
| `POST /messages/replies/seen` | Gjesten har sett svarene fra verten |
| `GET/POST /broadcasts` | Beskjed fra verten til alle (push) |
| `GET/POST/DELETE /guests` | Verten lager gjester, som får hver sin kode |
| `POST /devices` | Registrerer iPhonen for push |

Push bruker APNs-nøkkelen «Fredrik 50 push» (ID i wrangler.toml). Innholdet i .p8-filen ligger som GitHub-hemmeligheten `APNS_KEY`.

## SoundCloud (DJ-sett)

SoundCloud gir bare API-nøkler til kontoer med Artist Pro.

1. Lag en app på soundcloud.com/you/apps med Redirect URI
   `https://fred50-api.pintoholding.workers.dev/soundcloud/callback`.
2. Client ID inn i `SOUNDCLOUD_CLIENT_ID` i wrangler.toml (ikke hemmelig).
3. Client Secret som GitHub-hemmeligheten `SOUNDCLOUD_CLIENT_SECRET`. Deploy kopierer den til Workeren.
4. Verten kobler til sin SoundCloud-konto fra appen (`POST /soundcloud/connect`).
