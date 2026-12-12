#!/usr/bin/env bash
# Bygger Fredrik 50 og laster opp til TestFlight, med push (aps-environment) garantert med.
#
# Bruk (fra Mac, i repoet):  ios/last-opp-testflight.sh
#   --bare-sjekk   bygg, signer og sjekk .ipa, men ikke last opp
#
# Hvorfor: arkivering med CODE_SIGNING_ALLOWED=NO gir en app uten entitlements,
# og da kommer TestFlight-bygget ut uten push (bygg 9 og 18). Signert arkivering
# feiler fordi teamet ikke har registrerte enheter. Derfor: arkiver usignert,
# ad hoc-signer appen i arkivet med push-entitlements, eksporter lokalt, sjekk at
# .ipa har aps-environment=production, og last opp først da. Mangler push,
# stopper skriptet med feilkode og ingenting lastes opp.
set -euo pipefail

TEAM=F2UZ6AQA9R
IOS_DIR="$(cd "$(dirname "$0")" && pwd)"
ARBEID="${F50_ARBEID:-/tmp/f50-tf}"
ARKIV="$ARBEID/Fredrik50.xcarchive"
APP="$ARKIV/Products/Applications/Fredrik50.app"
ENT="$ARBEID/testflight.entitlements"
SJEKK="$ARBEID/sjekk"
OPPLAST="$ARBEID/opplasting"

BARE_SJEKK=0
[[ "${1:-}" == "--bare-sjekk" ]] && BARE_SJEKK=1

stopp() { echo "STOPP: $*" >&2; echo "Bygget er IKKE lastet opp." >&2; exit 1; }

# Leser aps-environment fra signaturen til en .app (tom streng hvis den mangler).
aps_env() {
  codesign -d --entitlements :- "$1" 2>/dev/null \
    | plutil -extract aps-environment raw -o - - 2>/dev/null || true
}

cd "$IOS_DIR"
BYGG=$(grep -o 'CURRENT_PROJECT_VERSION = [0-9]*' Fredrik50.xcodeproj/project.pbxproj | awk '{print $3}' | sort -u)
VERSJON=$(grep -o 'MARKETING_VERSION = [0-9.]*' Fredrik50.xcodeproj/project.pbxproj | awk '{print $3}' | sort -u)
[[ $(wc -l <<<"$BYGG") -eq 1 ]] || stopp "CURRENT_PROJECT_VERSION er ikke lik i Debug og Release: $BYGG"
echo "==> Fredrik 50 versjon $VERSJON, bygg $BYGG"

rm -rf "$ARBEID" && mkdir -p "$ARBEID"

echo "==> 1/5 Arkiverer usignert"
xcodebuild -project Fredrik50.xcodeproj -scheme Fredrik50 -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$ARKIV" \
  DEVELOPMENT_TEAM="$TEAM" CODE_SIGNING_ALLOWED=NO archive -quiet
[[ -d "$APP" ]] || stopp "fant ikke $APP etter arkivering"

echo "==> 2/5 Ad hoc-signerer appen med push-entitlements"
# Fredrik50.entitlements har 'development' (for kjøring fra Xcode). TestFlight trenger 'production'.
cp Fredrik50/Fredrik50.entitlements "$ENT"
plutil -replace aps-environment -string production "$ENT"
plutil -replace beta-reports-active -bool YES "$ENT"
codesign --force --sign - --entitlements "$ENT" "$APP"
[[ "$(aps_env "$APP")" == "production" ]] || stopp "appen i arkivet mangler aps-environment etter signering"

echo "==> 3/5 Eksporterer lokalt for å sjekke .ipa"
plutil -replace destination -string export ExportOptions.plist -o "$ARBEID/export-lokal.plist"
xcodebuild -exportArchive -archivePath "$ARKIV" -exportOptionsPlist "$ARBEID/export-lokal.plist" \
  -exportPath "$SJEKK" -allowProvisioningUpdates -quiet
IPA="$SJEKK/Fredrik50.ipa"
[[ -f "$IPA" ]] || stopp "eksporten laget ingen .ipa"

echo "==> 4/5 Sjekker push og byggnummer i .ipa"
mkdir -p "$SJEKK/ipa" && unzip -oq "$IPA" -d "$SJEKK/ipa"
IPA_APP="$SJEKK/ipa/Payload/Fredrik50.app"
IPA_APS=$(aps_env "$IPA_APP")
[[ "$IPA_APS" == "production" ]] || stopp "aps-environment i .ipa er '${IPA_APS:-mangler}', ikke 'production'. Bygget ville ikke fått push."
IPA_BYGG=$(plutil -extract CFBundleVersion raw -o - "$IPA_APP/Info.plist")
[[ "$IPA_BYGG" == "$BYGG" ]] || stopp "byggnummer i .ipa er $IPA_BYGG, ventet $BYGG"
echo "OK: push er med (aps-environment=production), bygg $IPA_BYGG"

if [[ $BARE_SJEKK -eq 1 ]]; then
  echo "==> --bare-sjekk: hopper over opplasting. Sjekket .ipa: $IPA"
  exit 0
fi

echo "==> 5/5 Laster opp til App Store Connect"
xcodebuild -exportArchive -archivePath "$ARKIV" -exportOptionsPlist ExportOptions.plist \
  -exportPath "$OPPLAST" -allowProvisioningUpdates -quiet
echo "==> Ferdig: versjon $VERSJON bygg $BYGG er lastet opp med push. Dukker opp i TestFlight om 5–15 minutter."
