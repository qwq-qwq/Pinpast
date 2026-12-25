# Changelog

Versions follow `MAJOR.MINOR.PATCH`; a `vX.Y.Z` tag starts a release. The section for the tagged version goes into the GitHub Release and the Sparkle update window, so list items are written on a single line.

## 1.5.0 - 2026-12-25

### Added
- Photos library chooser in Settings: Pinpast finds the library in the Pictures folder under any name, and a library kept elsewhere, such as on an external disk, can be picked with Choose…
- The country counter on the Countries tab counts out of the world's 195 countries by default (the 193 UN member states plus the Vatican and Palestine); Settings switches it back to Europe's 44.
- Distances in kilometers or miles: Automatic in Settings follows the measurement system of macOS.
- The Help menu links to the website, the privacy note, the source code, and the issue tracker.

### Changed
- Pinpast is now open source under the MIT license: https://github.com/qwq-qwq/Pinpast
- The "Photos library not found" message points to the library chooser in Settings.

## 1.4.0 - 2026-12-25

### Added
- Distance traveled for each trip: kilometers on the right of every row in the Trips list, and Distance in place of the Trips counter when a trip is open. It is the sum of straight lines between photos, from the last photo before the trip to the first one after it, so the way from home and back is included; trips without photos have no distance.

## 1.3.1 - 2026-10-19

### Fixed
- The year picker in the toolbar shows the selected period again instead of an empty button with only its arrows.

## 1.3.0 - 2026-09-19

### Added
- Step buttons next to Play, and the Left and Right arrow keys: one photo back or forward, with the playback paused.

### Changed
- Previews are kept in memory and the next five photos of the chronology are loaded before they are shown, so playback no longer waits for the library and going back over photos you have seen is instant.
- Stepping between neighbouring photos in the map callout shows a photo you have already opened without loading it again.

## 1.2.0 - 2026-09-15

### Changed
- New app icon, “Crossroads in axonometry”: an isometric city block almost the color of the background, a route trace that turns at the crossing, and a pink dot for the last photo. Below 40 px the city is dropped and the trace keeps three dots.
- The landing page uses the same mark and the pink accent.
- Release notes and the GitHub Release text are in English.

## 1.1.0 - 2026-09-14

### Added
- Place focus: right-click the map (the nearest photo's city or country, or a 5, 25, or 100 km circle) or use the context menu of a row in the Countries, Cities, and Places lists. The timeline, heat map, summary, map, and chronology show only photos from that place; the period is selected as usual.
- A focus chip with a close button in the sidebar; with a focus active, the trip list keeps only trips that pass through the selected place.
- The debug window snapshot accepts `-PinpastScope` (country, city, place, circle).
- This changelog: the version section is published in the GitHub Release and in the Sparkle feed.

### Changed
- With a place focus active, the route between stays and the European countries counter are hidden. If the current period has no photos from the place, the period resets to all years.
- Home, stays, and trips are still computed from all photos: the focus does not change how movement is analyzed.

## 1.0.0 - 2026-09-14

First release: a travel map built from the geotags of your photos in Photos. Points colored by distance from home, a heat map of days, a scratch map of countries, a chronology with the photo and a clock face, trips and stays, trips without photos from `manual.json`, and automatic updates via Sparkle.
