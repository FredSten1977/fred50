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
| `GET/POST /songs`, `POST /songs/:id/decision` | Forslag → verten legger i `early`, `late`, `dj` eller avviser |
| `POST /media` | Rå bilde/video (JPEG, PNG, HEIC, MP4, MOV) → `key` |
| `GET/POST /posts`, `POST /posts/:id/like` | Wall med tekst, bilde og video |
| `GET/POST /memories` | Minner med bilde, tekst og år gjesten velger (1976–2027) |
| `GET/POST /messages` | Melding fra gjest til vert |
| `GET/POST/DELETE /greetings/mine` | Gjestens egen hilsen til Fredrik |
| `GET /greetings` | Hilsenboken (bare verten) |
| `POST /messages/:id/reply` | Verten svarer på en melding (push til gjesten) |
| `POST /messages/replies/seen` | Gjesten har sett svarene fra verten |
| `GET/POST/DELETE /greetings/mine` | Gjestens egen hilsen til Fredrik |
| `GET /greetings` | Hilsenboken (bare verten) |
| `GET/POST /broadcasts` | Beskjed fra verten til alle (push) |
| `GET/POST/DELETE /guests` | Verten lager gjester, som får hver sin kode |
| `POST /devices` | Registrerer iPhonen for push |
| `GET/POST /speeches`, `DELETE /speeches/:id` | «Hold en tale»: gjesten melder seg på eller trekker seg |
| `POST /speeches/:id/decision`, `/:id/edit`, `/speeches/order` | Toastmaster godkjenner, endrer tid og setter rekkefølgen |
| `POST /speeches/next`, `/stop`, `/reset` | Festkvelden: start neste tale, stopp, eller nullstill etter prøvekjøring |
| `POST /guests/:id/toastmaster` | Verten velger toastmaster |

Hvem som taler, er en overraskelse: gjestene ser bare sin egen påmelding og hvem som taler akkurat nå. Verten ser navn og antall. Toastmaster ser alt.

Push bruker APNs-nøkkelen «Fredrik 50 push» (ID i wrangler.toml). Innholdet i .p8-filen ligger som GitHub-hemmeligheten `APNS_KEY`.
