# Pinpast

A macOS app that turns the geotags of your Photos library into a map of where you have been: where home was each year,
which trips you took, how many countries you have visited, and a replay of any trip photo by photo.
Everything is computed on your Mac and nothing leaves it.

- Download: <https://pinpast.perek.rest> (macOS 15 or later, signed with a Developer ID, notarized, updates itself).
- Privacy note: <https://pinpast.perek.rest/privacy.html>.
- Problems and questions: [Issues](https://github.com/qwq-qwq/Pinpast/issues).

## Why it asks for Full Disk Access

Pinpast reads the geotags straight from the Photos library database, and macOS lets only apps with Full Disk Access
open that file (System Settings → Privacy & Security → Full Disk Access → Pinpast). That is a lot to ask, which is why the
source is public. What the app does with the access:

- It copies one file, `database/Photos.sqlite` inside the library package, reads coordinates, dates, and places from the copy,
  and deletes the copy. The code is in `Pinpast/App/Storage.swift` and `Pinpast/Data/PhotosExtractor.swift`.
- It never writes to the Photos library and does not read the images. Previews come from Photos through PhotoKit.
- The only network connections are Apple Maps tiles (MapKit) and the update feed at `https://pinpast.perek.rest/appcast.xml` (Sparkle).
  There is no account, no server, no analytics, and no crash reporting.
- Release builds are made by `.github/workflows/release.yml` from a `vX.Y.Z` tag.

## How the data is refreshed

The **Refresh Data** button in Settings (⌘,) or File → **Refresh Data from Photos** (⌘R):

1. copies the Photos library database (`database/Photos.sqlite` inside the library package) with a SQLite backup snapshot,
   so the copy is consistent even while Photos is running; if Photos holds an exclusive lock, the database files are copied instead;
2. extracts coordinates, dates, time zones, places from the reverse geocoding done by Photos, the source of each photo,
   who added it to a shared library, and the photo identifier;
3. saves the result to `~/Library/Application Support/Pinpast/library.json` and deletes the copy.

Progress is shown under the window title and in Settings, along with the date of the last refresh.
The analysis needs free disk space about the size of the database.

The library is found automatically: `~/Pictures/Photos Library.photoslibrary`, and if there is none, any `.photoslibrary` package
in `~/Pictures` (of several, the one whose database changed last). A library somewhere else (an external disk, another folder)
is picked with **Choose…** in Settings; **Reset** goes back to the automatic search. Photo previews come from PhotoKit,
which serves only the System Photo Library.

## What is on the map

The modes are switched above the map:

- **Points**: colored by distance from that year's home: home (under 30 km), region (30-300), nearby (300-1,500), far (over 1,500).
- **Heat map**: density of days, not photos. A photo weighs 1 / the number of photos taken that day; the scale is logarithmic.
- **Countries**: a scratch map. Visited countries in political-map colors (the Natural Earth MAPCOLOR7 index, so neighbours differ),
  the rest under "foil". The counter on the Countries tab is "N of 195 countries" (the 193 UN member states plus the Vatican
  and Palestine) or, if you switch it in Settings, "N of 44 European countries" (the UN geoscheme).
- **Chronology**: the photos of the period appear in the order they were taken, with a fading trail behind the current one.
  Space plays and pauses, the slider scrubs, the arrow keys step one photo. Speed: **Auto** (the period in about a minute)
  or from 1 photo every 5 seconds to 1,000 photos a second. A clock face shows the local time of the photo.
  The photo panel can be dragged anywhere on the map and resized; its position and size are remembered.

The base map is switched in the top right corner of the map: **Physical**, **Satellite**, and **Political**.

Clicking a point opens a callout: preview, date and local time, place, source, and distance from home. If several photos are
under the click, the arrows flip through up to 200 nearest ones in the order they were taken. **Open in Photos** or a double-click
on the preview shows the photo in Photos. The first click makes macOS ask for access to the Photos library (previews, read-only),
and the first **Open in Photos** asks for permission to control Photos.

The timeline at the bottom shows days with photos by week; dragging selects a period, and a year can also be picked in the toolbar.
The sidebar has the **Trips**, **Countries**, and **Cities** tabs (ranked by days) and **Places** (by photos). Clicking a trip opens
its period, and the "‹ 2025" button above the title (or ⌘[) goes back to the period the trip was opened from.
Right-clicking the map or a row in the lists focuses everything on one place.

## How things are calculated

- **Home** is found separately for each year: the grid cell of about 5 km with the most days with photos; a year with fewer than
  15 days in its best cell uses the overall home.
- **Stay**: consecutive photos within 25 km of a running center. **Trip**: a chain of stays more than 30 km from home, at least
  3 photos; a day out without a night away closer than 100 km is not a trip.
- **Trip distance** (the kilometers on the right in the Trips list and **Distance** for an open trip): the sum of straight lines
  between photos, from the last photo before the trip to the first one after it, so the way from home and back is included.
  Moves shorter than 300 m are skipped as geotag scatter. By road it is more; trips without photos have no distance.
- **Only my photos** (on by default, switched in Settings): taken by your own camera and not added by another participant
  of a shared iCloud library.
- **Distances** are shown in kilometers or miles: **Automatic** in Settings follows the measurement system of macOS, and the
  calculations always use kilometers, so in miles the thresholds read as rounded values (30 km is "19 mi").
- **Geotag glitches are hidden**: the photo's time zone differs from its longitude by more than 4.5 hours; a short stay
  (under a day, up to 150 photos) that would need travel faster than 900 km/h over more than 300 km; the `notThere` rules of `manual.json`.

The asset selection follows osxphotos: the trash and unselected burst frames are left out.
The thresholds are at the top of `Pinpast/Analysis/Movement.swift`.

## Trips without photos: manual.json

`~/Library/Application Support/Pinpast/manual.json` is edited by hand (File → **Open Trips Without Photos (manual.json)**);
the app rereads it when the window becomes active, or on demand with **Reload manual.json** (⇧⌘R).

- `visits`: a country (ISO code), `year` or `from`/`to` (YYYY-MM-DD), `days` for the whole trip, and places with coordinates
  (`lat`, `lon`); places can have `days` and `note`. They appear on the scratch map, in the lists, and on the map as hollow rings;
  they are not part of the timeline, the heat map, or the chronology.
- `notThere`: where you have definitely never been. A country, a region as Photos names it (`region`, for example `Luhansk`),
  and `from`/`to`.

## Building

Open `Pinpast.xcodeproj` in Xcode 26; the deployment target is macOS 15. The stack is SwiftUI, MapKit, Swift Charts, PhotoKit, and SQLite3;
the only external dependency is Sparkle 2.9.6 (Swift Package Manager). Code comments are in Russian.

```bash
xcodebuild -project Pinpast.xcodeproj -scheme Pinpast -configuration Debug build
```

Country polygons: Natural Earth 1:50m (public domain), `Pinpast/Resources/countries.geojson`.
The PNG files of the app icon in `Pinpast/Assets.xcassets/AppIcon.appiconset` are rebuilt by `swift scripts/GenerateIcons.swift`
run from the repository root.

## Releases and updates

A `vX.Y.Z` tag starts `.github/workflows/release.yml`: a Release archive, export signed with a Developer ID, a DMG, notarization,
the Sparkle feed at `https://pinpast.perek.rest/appcast.xml` (the DMG goes to `downloads/`, plus `Pinpast-latest.dmg`), and a GitHub Release.
`CFBundleVersion` is the workflow run number, so Sparkle always sees the version grow. Release notes come from `CHANGELOG.md`.

The Release configuration is signed manually with a Developer ID Application certificate: with automatic signing the archive
step in CI asks for a development certificate and fails on the account's certificate limit.

Updates: Sparkle, the **Check for Updates…** item in the Pinpast menu. The feed address and the public key are in `Info.plist`
in the repository root (not in the sources folder: the synchronized group would copy it as a resource).
The private key is kept outside the repository, in the `SPARKLE_ED25519_PRIVATE_KEY` secret.

Repository secrets: `APPLE_TEAM_ID`, `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_API_KEY_P8` (base64), `MACOS_DEVELOPER_ID_CERT_P12` (base64),
`MACOS_DEVELOPER_ID_CERT_PASSWORD`, `MACOS_KEYCHAIN_PASSWORD`, `SPARKLE_ED25519_PRIVATE_KEY`, `GARAGE_S3_ACCESS_KEY`, `GARAGE_S3_SECRET_KEY`.
No provisioning profile is needed: Pinpast uses no iCloud or other capabilities that require one.

Build Release locally before tagging: sometimes Debug builds while Release fails on type checking.

The landing page `pinpast.perek.rest` lives in `web/html` and is deployed by the `Jenkinsfile`; details are in `web/README.md` (in Russian).

## License

[MIT](LICENSE)
