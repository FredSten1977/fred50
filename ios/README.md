# Fredrik 50 – iOS-app

SwiftUI-app for Fredriks 50-årsfest (lørdag 24. april kl. 17, Møllefossen Café).
Første prototype: alle skjermer med eksempeldata lagret på telefonen. Server, ekte push (APNs) og Spotify-synk kommer i neste steg.

- Bundle-ID: `no.fredrik50.app`, team `F2UZ6AQA9R`
- Gjestekoder ligger i backend (verten ser dem under Vert › Gjester og koder).

## Last opp til TestFlight (fra Mac)

Bruk alltid skriptet. Det sørger for at push er med, og stopper før opplasting
hvis det ikke er det:

```sh
ios/last-opp-testflight.sh              # bygg, sjekk push og last opp
ios/last-opp-testflight.sh --bare-sjekk # bygg og sjekk, uten opplasting
```

Før du kjører det: øk `CURRENT_PROJECT_VERSION` (begge forekomstene i
`project.pbxproj`) til et nytt byggnummer, og commit det på branchen som skal
testes.

**Hvorfor ikke bare `xcodebuild archive` + `-exportArchive`?** Arkivering med
`CODE_SIGNING_ALLOWED=NO` gir en app uten entitlements, og da forsvinner
`aps-environment` i det ferdige bygget. Slik ble bygg 9 og bygg 18 laget uten
push. Signert arkivering feiler så lenge teamet ikke har registrerte enheter.
Skriptet gjør derfor dette:

1. Arkiverer usignert (team `F2UZ6AQA9R`).
2. Ad hoc-signerer `Fredrik50.app` i arkivet med entitlements der
   `aps-environment = production` (prosjektets `Fredrik50.entitlements` har
   `development`, som bare brukes ved kjøring fra Xcode).
3. Eksporterer lokalt til en `.ipa`.
4. Sjekker at `.ipa` har `aps-environment = production` og riktig byggnummer.
   Hvis ikke, stopper skriptet med feilkode og laster **ikke** opp.
5. Eksporterer med `ExportOptions.plist` (`destination = upload`), som laster
   opp til App Store Connect.

Står det `STOPP:` i utskriften, er ingenting lastet opp.
