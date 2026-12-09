# Fredrik 50 – iOS-app

SwiftUI-app for Fredriks 50-årsfest (lørdag 24. april kl. 17, Møllefossen Café).
Første prototype: alle skjermer med eksempeldata lagret på telefonen. Server, ekte push (APNs) og Spotify-synk kommer i neste steg.

- Bundle-ID: `no.fredrik50.app`, team `F2UZ6AQA9R`
- Gjestekoder ligger i backend (verten ser dem under Vert › Gjester og koder).

## Last opp til TestFlight (fra Mac)
```sh
cd ios
xcodebuild -project Fredrik50.xcodeproj -scheme Fredrik50 -configuration Release \
  -destination 'generic/platform=iOS' -archivePath /tmp/f50.xcarchive \
  DEVELOPMENT_TEAM=F2UZ6AQA9R CODE_SIGNING_ALLOWED=NO archive
xcodebuild -exportArchive -archivePath /tmp/f50.xcarchive -exportOptionsPlist ExportOptions.plist \
  -exportPath /tmp/f50-export -allowProvisioningUpdates
```
Øk `CURRENT_PROJECT_VERSION` for hvert nye bygg.
