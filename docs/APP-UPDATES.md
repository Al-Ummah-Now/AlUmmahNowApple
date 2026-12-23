# App updates on Apple platforms (APPUPD-10): plan

Spec: wiki `epics/AUN-APP-UPDATES-app-updates.md` §4.1.1, §7, §9, §12. A1 is built (no caller yet); the rest is planned.

## What each app does

| App | Source | Update does |
|---|---|---|
| Viewer (iPhone, iPad, Apple TV, Mac), Studio (iPhone, iPad, Mac) | `appstore`, `testflight` | Opens its store. Never downloads code |
| Admin (iPhone, iPad, Mac) | `testflight` | Opens TestFlight |

Studio for Mac moved to the Mac App Store on 2026-12-23. Its earlier plan (Sparkle and a `direct` download) is dropped: an
app from the Mac App Store may not update itself (review guideline 2.4.5(vii)).

## Pull requests, in order

1. **A1, the check.** `AUNCoreBridge`: `UpdateChecking`, the answer, the states and the install source
   (`AppTransaction`). Store builds decide in plain Swift, without linking aun-core into the viewer apps; the version
   rules run the shared cases in AlUmmahNowCore `spec/app-updates/versions.json`. `AUNCoreKit`: aun-core `0.4.0-rc.7`
   and an `UpdateChecker` adapter, made for the dropped direct download, with the Apple root key and key list compiled in.
   Off unless the server's `enabled` is true.
2. **A2, the notice.** Bar, forced screen and (Studio for Mac) Settings → Updates: en + ar, ٠–٩, light and dark, RTL; a
   focusable row on Apple TV. Screenshots for the audit.
3. **A3, release.**
   - `admin-release.yml`: `app-release.json`, its signature, the key list and `index.json` to the private release bucket
     (K10 write access). Without K10 the step says so and the release goes on.

## Conflicts

#97, #98 and #99 change `Localizable.strings`, `StudioBootstrap`, `Services`, `SharedViews`, `ViewerRootIOS/Mac` and
`TVViews`. A1 adds new files only (plus one line in `StudioBootstrap` and `Package.swift`). A2 starts after those three
merge. #34 to #43 also touch Studio; A2 rebases on whichever is in.
