# Fredrik 50 – iOS-app

SwiftUI-app for Fredriks 50-årsfest (lørdag 24. april kl. 17, Møllefossen Café).
Første prototype: alle skjermer med eksempeldata lagret på telefonen. Server, ekte push (APNs) og Spotify-synk kommer i neste steg.

- Bundle-ID: `no.fredrik50.app`, team `F2UZ6AQA9R`
- Gjestekoder ligger i backend (verten ser dem under Vert › Gjester og koder).

## Last opp til TestFlight (fra Mac)

TestFlight-bygget **må ha push-entitlementen** (`aps-environment = production`).
Arkiverer du bare med `CODE_SIGNING_ALLOWED=NO` og eksporterer, forsvinner den,
og bygget kommer ut uten push (slik det gikk med bygg 9). Signert arkivering
feiler derimot så lenge teamet ikke har registrerte enheter. Derfor gjør vi det
slik: arkiver usignert, ad-hoc-signer appen i arkivet med entitlements, sjekk at
push er med, og eksporter og last opp til slutt.

Øk `CURRENT_PROJECT_VERSION` (begge forekomstene i `project.pbxproj`) for hvert
nye bygg. Kjør alt fra `ios/`.

**1. Arkiver usignert**
```sh
cd ios
rm -rf /tmp/f50.xcarchive /tmp/f50-sjekk /tmp/f50-export
xcodebuild -project Fredrik50.xcodeproj -scheme Fredrik50 -configuration Release \
  -destination 'generic/platform=iOS' -archivePath /tmp/f50.xcarchive \
  DEVELOPMENT_TEAM=F2UZ6AQA9R CODE_SIGNING_ALLOWED=NO archive
```

**2. Ad-hoc-signer appen med entitlements for TestFlight**
```sh
cat > /tmp/f50-testflight.entitlements <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>aps-environment</key><string>production</string>
	<key>beta-reports-active</key><true/>
</dict>
</plist>
PLIST
APP=/tmp/f50.xcarchive/Products/Applications/Fredrik50.app
codesign --force --sign - --entitlements /tmp/f50-testflight.entitlements "$APP"
codesign -d --entitlements :- "$APP" 2>/dev/null | grep -A1 aps-environment
```
Siste linje skal vise `<string>production</string>`. `Fredrik50.entitlements` i
prosjektet har `development` og brukes bare ved kjøring fra Xcode.

**3. Eksporter lokalt og sjekk push før opplasting**
```sh
plutil -replace destination -string export ExportOptions.plist -o /tmp/f50-export-lokal.plist
xcodebuild -exportArchive -archivePath /tmp/f50.xcarchive \
  -exportOptionsPlist /tmp/f50-export-lokal.plist \
  -exportPath /tmp/f50-sjekk -allowProvisioningUpdates
mkdir -p /tmp/f50-sjekk/ipa && unzip -oq /tmp/f50-sjekk/Fredrik50.ipa -d /tmp/f50-sjekk/ipa
codesign -d --entitlements :- /tmp/f50-sjekk/ipa/Payload/Fredrik50.app 2>/dev/null \
  | grep -A1 aps-environment | grep -q '<string>production</string>' \
  && echo "OK: push er med" || echo "STOPP: aps-environment mangler, ikke last opp"
```
Står det **STOPP**, skal bygget ikke lastes opp. Gå tilbake til steg 2.

**4. Last opp til TestFlight**
```sh
xcodebuild -exportArchive -archivePath /tmp/f50.xcarchive -exportOptionsPlist ExportOptions.plist \
  -exportPath /tmp/f50-export -allowProvisioningUpdates
```
`ExportOptions.plist` har `destination = upload`, så dette laster rett opp til
App Store Connect. Bygget dukker opp i TestFlight etter at Apple har behandlet det.
