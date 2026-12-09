# Slik jobber vi (Fredrik 50)

Samme arbeidsflyt som i Bub & Fred-golfappen.

Kort versjon: **main er alltid klar til å deployes.** All endring går via en
kort gren og en pull request som Fred ser over. Én ting per PR.

## Flyten

1. **Hent siste main**
   ```bash
   git switch main && git pull
   ```
2. **Lag en gren for én ting**
   ```bash
   git switch -c feature/spotify-sok   # ny funksjon
   git switch -c fix/meny-i-wall            # bugfiks
   ```
3. **Commit ofte, push tidlig**, og åpne PR-en som *draft* med en gang hvis
   du vil ha tidlige innspill.
4. **Fyll ut PR-malen** og kryss av for typen endring.
5. **CI må bli grønn** (bygger iOS-appen og kjører backend-testene).
6. **Fred ser over og godkjenner.**
7. **Squash merge** til main. Grenen slettes automatisk.
8. **Backend deployes automatisk** til Cloudflare når main endres under
   `backend/`.

Prøv å holde en PR liten nok til at den kan ses over på 10 minutter, og
merge innen en dag eller to. Store ting deles opp, gjerne bak et flagg.

## Navn på grener

| Prefiks     | Brukes til                                   | Eksempel                   |
|-------------|----------------------------------------------|----------------------------|
| `feature/`  | Ny funksjonalitet                            | `feature/minner-bilder`    |
| `fix/`      | Retting av feil                              | `fix/meny-i-wall`          |
| `chore/`    | Oppdatering av avhengigheter, CI, opprydding | `chore/oppgrader-wrangler` |
| `docs/`     | Kun dokumentasjon                            | `docs/oppsett-cloudflare`  |

Grener som Claude lager heter `claude/...`. De følger de samme reglene:
én ting per PR, og PR-malen sier om det er feature eller fiks.

**Aldri bland bugfiks og feature i samme gren.** Finner du en feil mens du
lager en feature: lag en egen `fix/`-gren fra main, få den merget, og
oppdater feature-grenen din med `git pull origin main`.

## PR-titler

Start tittelen med typen, så blir historikken på main lesbar:

- `feat: Spotify-søk i låtforslag`
- `fix: Menyen forsvinner i Wall`
- `chore: Oppgrader wrangler til 4.x`

## Database (D1-migreringer)

- Nye migreringer i `backend/migrations/` får **neste ledige nummer**.
  Har to PR-er samme nummer, må den som merges sist bytte nummer.
- En migrering som er merget til main er allerede kjørt i produksjon.
  Den endres aldri; lag heller en ny.
- Migreringer må tåle eksisterende data (f.eks. `ALTER TABLE ... ADD COLUMN`
  med standardverdi, ikke `DROP`).

## Lokalt oppsett

Se [ios/README.md](ios/README.md) for appen. Backend kjøres med
`cd backend && npm run dev`. Før du pusher:

```bash
cd backend && npm run typecheck && npm test
```

## Utgivelser

- **Backend:** deployes automatisk ved merge til main
  (`.github/workflows/deploy-backend.yml`). Kan også startes manuelt under
  *Actions › Deploy backend › Run workflow*.
- **Test i TestFlight før merge:** se «Samlet test-deploy» under.
- **iOS:** bygges og sjekkes på hver PR. Opplasting til TestFlight gjøres fra
  Macen, se [ios/README.md](ios/README.md). Hvert bygg får nytt byggnummer.

## Samlet test-deploy (backend som testes før merge)

Det finnes bare én produksjons-backend. Deployer du én gren for seg, overskriver
den alt som andre grener har deployet før merge (slik tale-backenden forsvant
9. desember). Derfor:

1. **Deploy aldri en feature- eller fix-gren direkte.** Bruk den felles grenen
   `deploy/samlet-test`.
2. Oppdater den med siste main og *alle* backend-grener som er under test
   (åpne backend-PR-er Fred tester i TestFlight), pluss din egen:
   ```bash
   git fetch origin
   git switch -C deploy/samlet-test origin/deploy/samlet-test   # finnes den ikke: origin/main
   git merge origin/main
   git merge origin/feature/min-backend-gren   # én merge per gren som testes
   cd backend && npm run typecheck && npm test
   git push origin deploy/samlet-test
   ```
   Løs konflikter i grenen (typisk importer og ruter i `backend/src/index.ts`),
   ikke i feature-grenene.
3. Start deploy med Freds ok: *Actions › Deploy backend › Run workflow* med
   gren `deploy/samlet-test` (eller
   `gh api -X POST repos/fredsten1977/fred50/actions/workflows/deploy-backend.yml/dispatches -f ref=deploy/samlet-test`).
4. Skriv i PR-en at den er med i samlet test-deploy.
5. Når en PR er merget til main, deployes main automatisk. Main mangler da de
   andre grenene som er under test, så kjør steg 2 og 3 på nytt rett etter
   hver merge til main som rører `backend/`.
6. Migreringer fra grener under test kjører i produksjon før merge. De må
   derfor tåle at grenen aldri merges, og nummeret skal ikke endres etterpå
   (D1 husker migreringer på filnavn).

iOS-bygg til TestFlight lages på samme måte fra en `build/bygg-N`-gren som
merger alle app-grenene som testes.

## Engangsoppsett (repo-eier)

### Cloudflare-tilgang for nye utviklere
Cloudflare-dashbordet › *Manage Account › Members › Invite*. Gi rollen
**Workers Platform Admin** (dekker Workers, D1 og R2, men ikke fakturering
eller DNS). Del aldri passord eller API-nøkler.

### Hemmeligheter for automatisk deploy
1. Cloudflare › *My Profile › API Tokens › Create Token* › malen
   **Edit Cloudflare Workers**. Legg til tillatelsen *Account › D1 › Edit*.
   Begrens den til kontoen deres.
2. GitHub-repoet › *Settings › Secrets and variables › Actions* ›
   *New repository secret*:
   - `CLOUDFLARE_API_TOKEN`: tokenet fra steg 1
   - `CLOUDFLARE_ACCOUNT_ID` (valgfri): trengs bare hvis tokenet har
     tilgang til flere kontoer

### Beskyttelse av main
Foreløpig er main ikke teknisk låst (det krever GitHub Pro på et privat
repo), så reglene over følges på ære og samvittighet: **aldri push rett til
main**. Oppgraderer vi senere, settes dette opp under
*Settings › Rules › Rulesets › New branch ruleset* for `main`:
- Restrict deletions, Block force pushes
- Require a pull request before merging, 1 approval, dismiss stale approvals
- Require status checks to pass: `Backend`, `iOS`
- Allowed merge methods: Squash

*Settings › General*: slå av merge commits og rebase merging, slå på
*Automatically delete head branches*.
