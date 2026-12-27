# AlUmmahNowApple

تطبيقات الأمة الآن الأصلية لأجهزة آبل، مكتوبة بـ Swift وSwiftUI: تطبيق المشاهدة لآيفون وآيباد وApple TV وMac، وتطبيق الاستوديو لآيفون وآيباد وMac. لا توجد بناءات عامة للتحميل بعد: تخرج الإصدارات من وسوم على main إلى TestFlight، ويُرفق استوديو Mac بصفحة الإصدارات.

Al Ummah Now's native Apple apps in Swift and SwiftUI: the viewer for iPhone, iPad, Apple TV and Mac, and Studio for creators on iPhone, iPad and Mac, plus a staff-only Admin app for iPhone, iPad and Mac. Everything that must behave the same on every platform (API client, sign-in, uploads, telemetry) comes from [AlUmmahNowCore](https://github.com/Al-Ummah-Now/AlUmmahNowCore) as a Swift package.

- Site: [www.alummahnow.net](https://www.alummahnow.net) · Developer site: [alummahnow.dev](https://alummahnow.dev)
- Plan: [`docs/PLAN.md`](docs/PLAN.md) · Releasing: [`docs/RELEASING.md`](docs/RELEASING.md) · Owner inputs: [`docs/OWNER_INPUTS.md`](docs/OWNER_INPUTS.md)

## What it builds

| App | Scheme | Platforms | Distribution |
|---|---|---|---|
| Al Ummah Now (viewer) | `ViewerIOS` | iPhone, iPad | App Store / TestFlight |
| Al Ummah Now TV | `ViewerTV` | Apple TV | App Store / TestFlight (tvOS) |
| Al Ummah Now for Mac | `ViewerMac` | macOS | Mac App Store / TestFlight for Mac |
| Al Ummah Now Studio | `StudioIOS` | iPhone, iPad | App Store / TestFlight |
| Al Ummah Now Studio for Mac | `StudioMac` | macOS | Mac App Store / TestFlight for Mac |
| Al Ummah Now Admin (staff only) | `AdminIOS`, `AdminMac` | iPhone, iPad, macOS | TestFlight internal only, never public |

Minimum OS: iOS and tvOS 17, macOS 14. Every app has a Debug and QA configuration that talks to the QA environment (bundle ids with a `.qa` suffix, installed side by side) and a Release configuration for production.

## Downloads

There are **no public downloads yet**. The [releases page](https://github.com/Al-Ummah-Now/AlUmmahNowApple/releases) holds what's new in each version and the signed update key list that the apps check, not app builds.

When a `vX.Y.Z` tag (optionally `-N` for a rebuild) is pushed on `main`, `release.yml` does this:

- **Viewer for iPhone and iPad, Apple TV and Mac, and Studio for iPhone, iPad and Mac**: archived and uploaded to App Store Connect for TestFlight. Without the secrets these are unsigned archives kept as workflow artifacts only.
- Store listings (texts in `store/apple/` and freshly generated screenshots) are uploaded to App Store Connect for the apps named in the repository variable `APPLE_LISTINGS`. A listing whose version is in review is skipped with a notice. CI never submits anything for App Review; that stays a button in App Store Connect.

Nothing is signed, notarised or uploaded by hand. `workflow_dispatch` builds the same matrix from any branch and never uploads or releases.

## Features

**Viewer (iPhone, iPad, Apple TV, Mac)**. The viewer runs as a guest: there is no sign-in, like, subscribe or save in it yet.

- Home with a hero and rails of videos, and a live rail when something is on air. English and Arabic with mirrored right-to-left layout, light and dark themes, Dynamic Type up to the largest accessibility sizes.
- Watch page: AVKit HLS playback with a quality menu, playback speed, skip controls, WebVTT subtitles drawn as an overlay, with the reciter credit on Quran captions; chapters; copy link and share; report a video or a channel; block a channel, with the blocked list in Settings.
- Live: the list of live and upcoming streams with an event filter, a live stream with the chat beside it (block a chat user), and premieres with a countdown in the interface's digits.
- Picture in Picture, AirPlay, Now Playing information and remote commands, and background audio on iPhone and iPad.
- Settings: switch language without relaunching, theme, blocked list, and a diagnostics switch (consent-gated crash and performance reports through Core).
- Apple TV: a focus-driven 10-foot home and player, a live page, and a way to report a stream that opens a QR code page on another device. Mac: a video opens in its own window.
- Universal links: `videos.alummahnow.net/{en,ar}/video/<id>` and `/shorts/<id>` open the watch page in the signed QA and Release builds.

**Studio (iPhone, iPad, Mac)**

- Sign in through Al Ummah Now Auth in the system browser (PKCE), several accounts with a switcher, a channel picker that lists only the channels you can upload to, sign-out that asks first, and account deletion with a typed confirmation. A creator-terms gate pauses uploads until the terms are accepted.
- Upload: a batch with values set for all (title, description, category, language, visibility, playlists, tags), stall detection with retry, and an Arabic right-to-left form. On Mac, every rung of the server's ladder can be pre-encoded on the computer (VideoToolbox) and uploaded as fMP4 HLS through Core; otherwise the server encodes as usual.
- Content: search that suggests your own videos, edit one video, bulk edit, bulk schedule, delete, and Recently deleted with restore. Held comments can be reviewed with a report.
- Live: go live from this device's camera, or from OBS or another encoder; the camera is asked for on that page only.
- Analytics: a daily chart and a table, with KPI tiles. Create (on the Mac: Upload and Live) and Analytics follow the account's tier features and are hidden when off.
- Editor: an edit decision list from Core, a custom AppKit timeline with a Metal preview on Mac and a clip picker on iPhone and iPad, previewed and exported through AVFoundation, with an encode queue on Mac.
- App Attest on writes from Studio for iPhone and iPad, once videos admin turns attestation on.
- Diagnostics, light and dark, right-to-left and Dynamic Type throughout.

**Admin (iPhone, iPad, Mac; staff only)**: sign in with SSO and a staff check, a device unlock (Face ID or passcode) on open, the review queue sorted by deadline with seniors seeing escalations first, approve, reject with a reason and escalate, each with undo; sensitive media blurred until an audited *Show*, and media that is only ever streamed, never stored. Review alerts arrive by push (Open and Claim actions only) once the server side sends them.

## Build, run and test

Needs a Mac with Xcode (CI uses Xcode 27.1 on the `xcode-27` runner image and the iOS/tvOS 27.0 simulators), [XcodeGen](https://github.com/yonaskolb/XcodeGen) (CI pins 2.45.3 with `scripts/install-xcodegen.sh`) and SwiftLint (CI pins 0.65.1). The `.xcodeproj` is not committed; it is generated from `project.yml`.

```sh
brew install xcodegen
make generate            # AlUmmahNow.xcodeproj for Al Ummah Now; BRAND=<id> for another brand (docs/BRANDS.md)
open AlUmmahNow.xcworkspace
```

The same commands CI runs (`ci.yml`); `make` calls `scripts/ci.sh`, the one entry point CI and local runs share:

```sh
make check-generate      # make generate + a package resolve leave committed files unchanged
make lint                 # swiftlint --strict + swift-format lint
make test-ios             # viewer unit, snapshot and UI tests on iPhone; test-ipad, test-tvos, test-mac for the others
make build-all            # Studio: StudioIOS on the simulator, StudioMac on macOS
make test-admin           # Admin on iPhone; test-admin-ipad and test-admin-mac for the others
make check-brands         # brand files are current; no brand name or domain outside brands/
make check-store          # store listings, privacy and age-rating answers, release-version script
python3 -B -m unittest discover -s scripts -p test_scan_live_qa.py
scripts/sync-fanous.sh --check                       # vendored theme registry matches fanous.lock
python3 scripts/check-store-metadata.py && python3 scripts/test-store-metadata.py
scripts/test-release-version.sh && for f in scripts/*.sh; do bash -n "$f"; done
```

`make screenshots` (or `make screenshots APP=viewer-ios`) records every app's App Store screenshots from the real screens on fixture data, in en-US and ar-SA. UI tests run with `-AUNUseFixtures YES` and never touch a server. A live QA pass (`scripts/ci.sh live-qa`, real sign-in, upload and manage against the QA environment) runs only on `main` and by hand, with its results kept private.

`QAReadCheckTests` asks QA every read the apps' services make and fails when an answer cannot be read or a seeded list is empty. It runs on `main`, before every release, and by hand (`gh workflow run ci.yml --ref <branch> -f review_frames=qa-reads`). A new read must be added to it, or to `NOT_CHECKED` in `scripts/qa_reads.py` with the reason; `scripts/test_qa_reads.py` fails a pull request that forgets.

Snapshot references come from CI's toolchain; record new ones under the same Xcode version (see `docs/PLAN.md`).

## Layout

```
project.yml                 XcodeGen source of truth: targets, schemes, configs, Info.plist keys
brands/                     brands.json (from the monorepo) and, per brand: names, hosts, app IDs, OAuth clients, icons
Configs/                    QA.xcconfig and Prod.xcconfig: what every brand shares per environment
Apps/                       thin app targets: ViewerIOS, ViewerTV, ViewerMac, StudioIOS, StudioMac, AdminIOS, AdminMac
Packages/
  AUNBrand/                 the brand the app was built for (Brand.json)
  AUNCoreBridge/            models, service protocols, fixtures, links, updates, telemetry contracts
  AUNCoreKit/               the aun-core adapters: accounts (Keychain), search, media engines, telemetry, the update check
  AUNDesign/                Fanous tokens, L10n (en, ar), settings, shared components
  AUNPlayer/                AVKit player controller, surfaces, WebVTT overlay, Now Playing
  AUNFeatures/              viewer screens and view-models (home, watch, live, TV, Mac)
  AUNStudioWidgets/         Studio's widgets: what they show, how it is read, and their views
  AUNWidgetParts/           what every app's widgets are drawn with: ground, text sizes, charts
  AUNAdminWidgets/          the Admin app's widgets: what they show and their views
  AUNStudio/                Studio: sign-in, upload, content, analytics, editor, encode queue, live interface
  AUNAdmin/                 the staff review app
UITests/                    XCUITests and store screenshot drivers per app, with recorded snapshots
store/apple/                App Store listings (en-US, ar-SA), privacy and age-rating answers, apps.json
scripts/                    ci.sh, release.sh, admin-release.sh, screenshots.sh, check-store-metadata.py, sync-fanous.sh
art/app-icons/              the owner's art the icons are cropped from
docs/                       PLAN, RELEASING, APP-UPDATES, OWNER_INPUTS, design, research, security
```

Dependency direction: apps → features → player and design → core bridge. Every core call goes through a protocol in `AUNCoreBridge`, so the Rust XCFramework replaces a native implementation without touching features.

## Releases

Releases are tag-triggered from `main` only; `docs/RELEASING.md` has every detail.

- `vX.Y.Z[-N]` on `main` → `release.yml`: `verify` (the tag is on `main`; version and build number come from the tag, `v1.2.3` → build `1020300`), then `build` for every scheme in Release and QA, then `publish` (the GitHub release with the Studio for Mac files and `SHA256SUMS.txt`) and `listings`. Nothing fails because a secret is missing: that step builds unsigned or is skipped with a notice.
- `admin-vX.Y.Z` on `main` → `admin-release.yml`: the Admin app for iPhone, iPad and Mac, uploaded to App Store Connect for internal testing only. It never appears on GitHub Releases or as an artifact, because this repository is public.
- Version and build numbers are computed by `scripts/release-version.sh`; `release.sh` fails if the archived app does not carry exactly those.
- `screenshots.yml` (by hand) produces the App Store screenshots as artifacts.

Owner inputs that unlock signing, TestFlight, listings, universal links and App Attest are listed in `docs/RELEASING.md` and `docs/OWNER_INPUTS.md`. None of them are in this repository.

## Connections

- **[AlUmmahNowCore](https://github.com/Al-Ummah-Now/AlUmmahNowCore)**: the Rust core as the Swift package `AunCore` (`alummahnowcore` in `Package.resolved`), wrapped by `AUNCoreKit`.
- **AlUmmahNow** (api-videos): the catalog, live, TUS upload and attestation endpoints.
- **AlUmmahNowAuth**: the OAuth 2 + PKCE issuer for Studio and Admin sign-in.
- **AlUmmahNowAndroid** and **AlUmmahNowDesktop**: the sibling native apps, built from the same spec in the AlUmmahNow monorepo and the same player behaviour rules in Core.
- The Fanous theme registry is vendored from AlUmmahNow at the commit in `fanous.lock`.

## Licence

There is no licence file in the repository, so the code is not licensed for reuse. Security reports go through GitHub's private vulnerability reporting; see [`SECURITY.md`](SECURITY.md).

## Links

- Al Ummah Now: [www.alummahnow.net](https://www.alummahnow.net) and [videos.alummahnow.net](https://videos.alummahnow.net)
- How it is built: [alummahnow.dev](https://alummahnow.dev)
- Documentation for every repository: [AlUmmahNowWiki](https://github.com/Al-Ummah-Now/AlUmmahNowWiki)
