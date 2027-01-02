# Releasing the apps

**Rule:** release builds are made, signed and uploaded **only by CI** (`.github/workflows/release.yml`) from a
`vX.Y.Z` tag (optionally `-N` for a rebuild of the same version) on a commit on `main`. Nobody signs or
uploads by hand, and nothing is ever submitted for App Review by CI.

```sh
git fetch origin && git tag -a v0.1.0 -m "v0.1.0" origin/main && git push origin v0.1.0
```

The iOS and Mac release workflows use Xcode 27.1 (27A9275) on the GitHub `xcode-27` image. Each job selects
`XCODE_VERSION` and logs `xcodebuild -version`. iOS store screenshots (the release `listings` job and Store
screenshots) and the iOS simulator test jobs use Xcode 27.2 and the iOS 27.2 simulator: 27.0 wedges on slow runners.
ViewerTV release, CI and screenshot builds all prefer Xcode 27.2 and fall back to the workflow toolchain
when it is absent. Tests and screenshots prefer tvOS 27.2 and Apple TV 4K (4th generation). Setup picks
the newest available tvOS with an Apple TV if needed and excludes runtimes with duplicate registrations.
When upgrading the release toolchain, update `XCODE_VERSION` in `ci.yml`, `release.yml`, `admin-release.yml`
and `screenshots.yml` together and re-record the snapshot references on CI.

## What a release tag does

Without the four Apple secrets nothing fails: every step builds unsigned (or is skipped) with a `::notice::` naming
what is missing. With them, each app × configuration is its own job (`fail-fast: false`), so one app's problem never
hides another's result, and a job that cannot sign or upload fails with an `::error::` that names the owner step.

| Job | Does | Needs (else unsigned / skipped, with a notice) |
|---|---|---|
| `verify` | version from the tag; table of App Store Connect app records, missing ones marked (`scripts/asc_app_records.py`, read-only) | the API key secrets for the table |
| `qa-reads` | every read of the viewer, Studio and Admin apps against QA, through the apps' own services; a mistake stops the builds, the listings and the release (`qa-reads.yml`; Admin releases too) | `QA_SEED_PASSWORD` |
| `build` StudioIOS, ViewerIOS (Release, QA) | archive, distribution signing at export (below), upload to App Store Connect → TestFlight (iPhone + iPad) | `APPLE_TEAM_ID`, `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8` + the app record |
| `build` ViewerTV (Release, QA) | the same for Apple TV → TestFlight (tvOS) | the four secrets above + the app record |
| `build` ViewerMac, StudioMac (Release, QA) | Mac App Store build → App Store Connect → TestFlight for Mac | the four secrets above + the app record |
| `notes` | What's new per app from the merged pull requests (below); if it fails, builds go on and only the texts wait for a re-run | nothing |
| `what-to-test` | the same text as TestFlight's What to Test on every build this run uploaded, production and QA (`scripts/asc_testflight.py what-to-test`); waits up to 30 minutes for the builds to appear, then fails naming those without a text. No upload is lost: re-run the job | an upload |
| `publish` | GitHub release with what's new in each app, in English and Arabic; no files | the `notes` job |
| `listings` (runs even if some builds failed) | per app in `APPLE_LISTINGS`: screenshots generated in the job + `store/apple/<app>/metadata` → App Store Connect for this version (`fastlane deliver`, no binary, **no review submission**). Skipped, green and with a notice, while Apple holds the version (below) | `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8` + repository variable `APPLE_LISTINGS` |
| `listings-info` | categories and age rating of every record from `store/apple/age-rating.json` (`scripts/asc_store_info.py`); only compared while Apple holds the version (below) | the API key secrets |

### When Apple holds the version

While a version waits for review, is in review or waits to be released, its screenshots cannot change. That is expected,
so it does not make a release red. Each `listings` job first asks App Store Connect for the state of the app's newest
unreleased version on that platform (`scripts/asc_listing_gate.py`, read-only), and once more right before the upload:

| State in App Store Connect | The job |
|---|---|
| Prepare for Submission, Rejected, Metadata Rejected, Developer Rejected, Invalid Binary | updates the listing |
| no version, or only released ones | updates the listing; `deliver` creates the version |
| Waiting for Review, In Review, Ready for Review, Accepted, Waiting for Export Compliance, Pending Developer Release, Pending Apple Release, Processing for Distribution | makes no pictures, uploads nothing and ends green |
| any other state, no app record, or App Store Connect does not answer | fails |

A skipped listing has a notice and its own heading, **store listing not updated**, on the release run's summary page.
Nothing catches up by itself: the listing is updated with the first release after the review ends (for Pending Developer
Release, after the version is released), or by re-running that release's listing job then. CI never takes a version out
of review, cancels a submission or makes a second version beside a held one.

`listings-info` compares a held or live record without changing it: a notice when it matches `age-rating.json`, an error
when it does not. After such an error, run Actions → **Category and age rating** once the next version is being prepared.

`deliver` deletes the version's old screenshots before it uploads the new ones, and has no option for the other order
(`sync_screenshots`, a beta, deletes first too). If an upload breaks off in between, the job is red and the version being
prepared has few or no screenshots until the job is re-run; the released version keeps its own. Do not submit a version
for review while its listing job is running or red.

### What's new

**What's New** and TestFlight's **What to Test** come from the pull requests. Each one has `Release note: …` and
`Release note (ar): …` in its description, or only `Release note: none` (checked by `release-note-check.yml`).
`scripts/release_notes.py` gives an app the notes that concern it:

1. `Release note apps: studio, viewer-tv`, when the description has that line;
2. else the title's scope (`fix(studio): …`, `fix(mac): …`). When it names several apps, those built from a changed file,
   or all of them if none is;
3. else every app built from a changed file, from the dependencies in `project.yml` and `Packages/*/Package.swift`.

The shared packages are built into the iPhone, TV and Mac apps alike, so a change there that shows on some devices only
needs the `Release note apps:` line (`viewer-ios`, not «on iPhone» in the Mac app's notes).

Names: `viewer-ios`, `viewer-tv`, `viewer-mac`, `studio-ios`, `studio-mac`; `viewer`, `studio`, `ios`, `tv` and `mac` for
all of that kind; `admin` for none (staff only). Newest first, whole notes only, the same ones in both languages, at most
4,000 bytes per language (TestFlight counts bytes; an Arabic letter is two). Notes follow the listings' copy tone and have
no emoji or `<`. A rebuild (`v1.2.3-2`) repeats the notes since the version before `v1.2.3`.
The GitHub release has every app's notes. An app without notes gets the checked-in `release_notes.txt`, which stays generic. To correct a note
before a release, edit the pull request's description. To preview (it writes the files; do not commit them):
`python3 scripts/release_notes.py write --until origin/main --since <last tag>`.

### How each app is signed on CI (learned from v0.1.9 and v0.1.10, 2026-12-18)

- **Never for development.** Archiving with automatic signing (`-allowProvisioningUpdates` with the API key) signs
  for development, and on a fresh runner that makes a new "Apple Development: Created via API" certificate every job:
  v0.1.10 made ten in one run and the rest of its jobs failed with "Your account has reached the maximum number of
  certificates". So `release.sh` and `admin-release.sh` archive with `CODE_SIGNING_ALLOWED=NO`, then
  `scripts/adhoc_sign_archive.py` ad hoc signs the archived bundles with their own expanded entitlements (Xcode
  refuses to ad hoc sign an iOS app itself, and the export takes entitlements from the archived signature, so an
  unsigned archive would lose universal links, passkeys and push). Every signed build reads the team's development
  certificate count before and after (`asc_app_records.py --dev-certificates`) and fails if it grew.
- **iPhone, iPad, Apple TV and Mac App Store apps**: `-exportArchive` (method `app-store-connect`, destination
  `upload`) signs with the cloud-managed Apple Distribution certificate and an App Store profile it makes through the
  API key, then uploads. No device is needed (a tvOS development profile would need a registered Apple TV).
- **App records**: an upload to a bundle id with no App Store Connect app record fails at export with "Error
  Downloading App Information". `release.sh` checks the record after archiving and fails that job naming the record
  to create. Actions → **App Store Connect records** → Run workflow prints the same table at any time (read-only).
- **iPad**: an iPhone + iPad app must list all four orientations in `UISupportedInterfaceOrientations~ipad` (iPad
  multitasking) or the upload is rejected; `project.yml` sets them for every iOS app.

Without the secrets: Mac apps are ad hoc signed (first launch: right-click › Open); iPhone, iPad and TV builds are
unsigned device archives kept as workflow artifacts only. `workflow_dispatch` builds the same matrix from any branch,
never uploads (the API key is blanked for the run) and never creates a release. With **signed_dry_run** ticked it
keeps the API key and signs and exports every app exactly as a tag does, then checks that each exported bundle kept
its archived entitlements, is signed by a distribution certificate and that no development certificate was made; it
never uploads or keeps a signed file. Missing app records are reported but do not stop a dry run.

## Version and build number

From the tag (`scripts/release-version.sh`, tested by `scripts/test-release-version.sh` in CI):

- `CFBundleShortVersionString` = `X.Y.Z`.
- `CFBundleVersion` = `((X × 100 + Y) × 100 + Z) × 100 + N`: `v1.2.3` → `1020300`, `v1.2.3-2` → `1020302`. Every tag
  gets a new, higher number, as App Store Connect requires. Y, Z and N stay below 100.
- `workflow_dispatch`: version `0.0.<run>`, build `0.<run>.<attempt>`, below every tag's number, so a dev build can never
  take or block a release number (and it is never uploaded).

`release.sh` checks the archived app carries exactly that version and build, and fails otherwise.

## Apps, bundle ids and App Store Connect records

| App | Scheme | Production id | QA id (QA build, QA servers) | Distribution |
|---|---|---|---|---|
| Al Ummah Now (iPhone, iPad) | `ViewerIOS` | `net.alummahnow.viewer` | `net.alummahnow.viewer.qa` | App Store / TestFlight |
| App Clip (inside the iPhone and iPad app) | `ViewerClip`, embedded by `ViewerIOS` | `net.alummahnow.viewer.clip` | `net.alummahnow.viewer.qa.clip` | with its app, no record of its own |
| Al Ummah Now TV | `ViewerTV` | `net.alummahnow.viewer.tv` | `net.alummahnow.viewer.tv.qa` | App Store / TestFlight (tvOS) |
| Al Ummah Now for Mac | `ViewerMac` | `net.alummahnow.viewer.mac` | `net.alummahnow.viewer.mac.qa` | Mac App Store / TestFlight for Mac |
| Al Ummah Now Studio (iPhone, iPad) | `StudioIOS` | `net.alummahnow.studio` | `net.alummahnow.studio.qa` | App Store / TestFlight |
| Studio's widgets (inside the iPhone and iPad app) | `StudioWidgets`, embedded by `StudioIOS` | `net.alummahnow.studio.widgets` | `net.alummahnow.studio.qa.widgets` | with its app, no record of its own |
| Al Ummah Now Studio for Mac | `StudioMac` | `net.alummahnow.studio.mac` | `net.alummahnow.studio.mac.qa` | Mac App Store / TestFlight for Mac (from v0.1.25; no downloads outside the store) |
| Studio's widgets (inside the Mac app) | `StudioMacWidgets`, embedded by `StudioMac` | `net.alummahnow.studio.mac.widgets` | `net.alummahnow.studio.mac.qa.widgets` | with its app, no record of its own |
| Al Ummah Now Admin | see below | | | TestFlight internal only |

## App Clip

`ViewerIOS` embeds `ViewerClip` as `ViewerIOS.app/AppClips/ViewerClip.app`; the upload of the app carries it. Apple's
rules ([creating](https://developer.apple.com/documentation/appclip/creating-an-app-clip-with-xcode),
[limits](https://developer.apple.com/documentation/appclip/choosing-the-right-functionality-for-your-app-clip)) and where
they are kept:

- **App ID**: the app's own ID, a dot and one more part. The `.qa` suffix therefore goes before `.clip`
  (`scripts/brands.py`, `clip_app_id`). `net.alummahnow.viewer.clip.qa` belongs to no app and cannot be embedded.
- **Version and build number**: the app's. `release.sh` passes them to every target of the archive.
- **Entitlements**: the clip names its app (`parent-application-identifiers`) and both carry the same `appclips:`
  domains. Xcode adds `on-demand-install-capable` while it signs; the release archives unsigned, so
  `scripts/adhoc_sign_archive.py` adds it. The export adds `associated-appclip-app-identifiers` to the app.
- **Size**: at most 15 MB uncompressed, so QR codes and App Clip Codes can open it.

`scripts/check_app_clip.py` checks all of it: in CI (`ios-clip` on a Release archive, `brand` on a QA build), in every
release before the upload, and with **signed_dry_run** on the exported app too, which is the only proof before a tag that
the profiles match. The export options need nothing for the clip: signing is automatic and covers every bundle.

In TestFlight a clip is tested from the build's page: App Clip Invocations, up to three links (for example
`https://qa.alummahnow.link/v/<id>` on the QA record). For the App Store the version needs a
[default App Clip experience](https://developer.apple.com/help/app-store-connect/offer-app-clip-experiences/offer-a-default-app-clip-experience)
(an 1800 × 1200 image, a subtitle of up to 56 characters and a button), possible only after a build with the clip is
uploaded. Links to the site open the clip only when videos admin → Mobile apps lists the clip's app ID exactly as above.

## Widgets

Studio and Admin have widgets. Each app embeds one extension, which the upload of the app carries:

| App | Extension | Where | App Group |
|---|---|---|---|
| `StudioIOS` | `StudioWidgets.appex` | `PlugIns/` | `group.net.alummahnow.studio`, QA `group.net.alummahnow.studio.qa` |
| `StudioMac` | `StudioMacWidgets.appex` | `Contents/PlugIns/` | Team ID, a dot and the app's ID |
| `AdminIOS` | `AdminWidgets.appex` | `PlugIns/` | `group.net.alummahnow.admin`, QA `group.net.alummahnow.admin.qa` |
| `AdminMac` | `AdminMacWidgets.appex` | `Contents/PlugIns/` | Team ID, a dot and the app's ID |

An extension has no sign-in and no network: the app writes the numbers into a folder both share, an
[App Group](https://developer.apple.com/documentation/xcode/configuring-app-groups).

- **App ID**: the app's own ID, a dot and one more part, so `.qa` goes before `.widgets` (`scripts/brands.py` for Studio,
  `project.yml` for Admin).
- **App Group**: on iPhone and iPad it has to be registered (owner checklist step 3); on the Mac it needs no registration.
- **Version and build number**: the app's, as for the App Clip.

`release.sh` and `admin-release.sh` first sign the app with its widgets, without uploading, and check the result
(`settle_widgets` in `scripts/release-export.sh`, `scripts/check_widgets.py --signed`). If Apple refuses the extension or its
group, the run says **ships without widgets** with Apple's error above it, takes the extension and the group out, signs the
app again and goes on: it is released as before, with no widgets and no widgets page in its settings. No other app is
touched. CI (`studio-widgets`, `admin-widgets`) archives the apps both ways on every pull request. Only a
**signed_dry_run** (Studio) or a tag proves the profiles.

Repository variables:

| Variable | Not set | `off` | `on` |
|---|---|---|---|
| `STUDIO_WIDGETS` | widgets in every build | no widgets, without trying | as not set |
| `ADMIN_WIDGETS` | widgets in the QA app only | no widgets, without trying | in the production app too |

Admin's production app opens the review queue alone until the whole app has been tried against QA
(`AdminBootstrap.isWhole`). Its widgets belong to the whole app, so set `ADMIN_WIDGETS` to `on` with the release that
switches it on, not before.

Pictures of every widget, size, language and theme: Actions → **Store screenshots** → `studio-widgets` or `admin`.

### Notifications on the Mac viewer

App IDs `net.alummahnow.viewer.mac` and `net.alummahnow.viewer.mac.qa` need the **Push Notifications** capability
(Certificates, Identifiers & Profiles → Identifiers → the ID → Capabilities). No profile has to be made by hand: the
export makes them.

`release.sh` first signs the app with it, without uploading, and checks the result (`settle_push` in
`scripts/release-export.sh`). If Apple refuses it, or signs the app without it, the run says **ships without
notifications** with Apple's error above it, signs the app again without the capability and goes on. Such a build doesn't
ask for permission to notify. The next release after the capability is on has notifications; nothing else has to change.
CI (`mac`) archives the app both ways on every pull request, and `scripts/test_release_export.py` runs the fallback.

## Store listing files

fastlane `deliver` layout, en-US and ar-SA with the same files (`scripts/check-store-metadata.py`, CI job `store`,
checks App Store limits, en/ar parity, URLs and the copy tone):

```
store/apple/apps.json                          app → scheme, bundle id, deliver platform
store/apple/<app>/metadata/{en-US,ar-SA}/
  name.txt              ≤ 30        subtitle.txt          ≤ 30
  promotional_text.txt  ≤ 170       keywords.txt          ≤ 100 bytes (UTF-8, comma-separated)
  description.txt       ≤ 4000      release_notes.txt     ≤ 4000 (generic; "What's new" above)
  privacy_url.txt  support_url.txt  marketing_url.txt     https, in the listing's language
store/apple/<app>/creative/{en-US,ar-SA}/       header.png, search.png (viewer-ios, studio-ios; "Creative assets" below)
store/apple/app-privacy.{md,json}              App Privacy answers drawn from the code, with sources
store/apple/age-rating.{md,json}               Age rating answers per record, with sources
store/apple/studio-review-notes.md             What App Review needs to try Studio
```

The release that first shows our own ads in the viewer changes the privacy and age rating answers: [ADS.md](ADS.md).

`<app>` is `viewer-ios`, `viewer-tv`, `viewer-mac`, `studio-ios`, `studio-mac`. Privacy URL: the
privacy policy on alummahnow.net (`/en/privacy/`, `/ar/privacy/`). Support: the videos Help Center (`/help`).
Marketing: alummahnow.net.

## Screenshots

`UITests/*/StoreScreenshots.swift` drive the real screens on fixture data (`-AUNUseFixtures YES`, never a QA or
production account; `-AUNFixturePlayable YES` plays a bundled 8 KB clip so the watch page shows the player). They run
only from `scripts/screenshots.sh`:

```sh
make screenshots              # all apps → build/screenshots/<app>/<en-US|ar-SA>/<device>-<NN>-<screen>-<theme>.png
make screenshots APP=viewer-ios
```

iPhone 6.9" 1320×2868 (dark + light), iPad 13" 2064×2752, Apple TV 3840×2160, Mac 2880×1800 (the window, scaled and
centred). Status bar 9:41, full battery. Actions → **Store screenshots** → Run workflow gives them as artifacts; the
`listings` job regenerates them before each upload.

## Creative assets

Optional pictures the App Store shows on iOS and iPadOS 27 or later: `header.png` (3840 × 1646) at the top of the product
page and `search.png` (3840 × 2560) in search results, one of each per language, PNG without transparency
([Apple's specifications](https://developer.apple.com/help/app-store-connect/reference/app-information/creative-assets-specifications)).
Keep the words and what matters in the picture inside Apple's safe area, the middle 1646 × 661 of the header and 2168 × 1030 of the
search picture: devices crop the rest. CI job `store` checks names, sizes, transparency and that both languages have both.

Releases do not touch them. Actions → **App Store creative assets** → Run workflow, once per app
(`scripts/asc_creative_assets.py`):

1. With **dry_run** ticked (the default) it only reads, and lists on the run's summary page what a real run would do.
2. Unticked, for each picture that is not there yet: it uploads it to the app's asset library, waits until Apple has
   processed it and places it on the version being prepared, in that language. A second run changes nothing.

It asks the same question as the listing job ("When Apple holds the version" above): while a version waits for review or
is in review it changes nothing and ends green with a notice. Run it again after the review. It never submits for review,
makes a version or removes a picture from the library; a picture it replaces only leaves the version. If a run breaks off,
run it again: it goes on from what is there.

Apple reviews the pictures with the app version they are on. An app that was never released can only send them together
with its first version, so place them before that version is submitted, or with the next one. For a later version, do a dry
run first: it says whether the pictures came along.

## Universal links

The signed QA and Release builds of the viewer (iPhone, iPad, Mac) and Studio (iPhone, iPad, Mac) carry
`com.apple.developer.associated-domains` = `applinks:$(AUN_LINK_HOST)`: `videos.qa.alummahnow.net` for QA builds,
`videos.alummahnow.net` for Release (`brands/default/*.xcconfig`). Debug builds (CI tests, simulator, ad hoc Mac) and unsigned
Mac builds use entitlements without them, because a restricted entitlement
without a provisioning profile stops the app from launching. The videos site serves
`/.well-known/apple-app-site-association` from **videos admin → Mobile apps** (404 until the Team ID is entered).

The apps parse links with `AppLink` (`Packages/AUNCoreBridge/Sources/AUNCoreBridge/AppLink.swift`, tests in
`AppLinkTests`): viewer `/{en,ar}/video/<id>` and `/shorts/<id>` open the watch page; `/playlist`, `/post` and `/@handle`
open the app on Home (no native screen for them yet); Studio `/studio/<channel>/<section>` and `/app/studio/…` select
that channel (when the account can upload to it) and section (Dashboard, Content, Recently deleted, Analytics).

## App Attest (Studio for iPhone and iPad)

Studio's writes to api-videos carry `X-AUN-Native-Proof` once videos admin turns Apple attestation on
(`NativeAttestationService` in `Attestation.swift`, behind the `NativeProofProviding` protocol): config read once an
hour (`GET /api/apps/attestation/config`); off or `404 attestation_off` → nothing is sent; first use on a device
generates and attests a key (`apple/register`), later uses assert with it (`apple/assert`; `unknown_key` → register
again). The proof is cached per signed-in account until 5 minutes before it expires, and a `403
native_proof_required` gets one fresh proof and one retry. Failures are logged and the request goes on without the
header. Entitlement `com.apple.developer.devicecheck.appattest-environment = production` in the signed QA and Release
builds only (both are distributed through TestFlight). The viewer makes no writes and the Mac and TV apps have no App
Attest, so they never attest.

## Owner checklist (Apple)

Everything is built; these are the only things to paste or click. Each one unlocks its step on the next tag.

### 1. Apple Developer Program (organisation)

Enrol the organisation (needs a D-U-N-S number). Note the **Team ID** (developer.apple.com → Account → Membership
details, 10 characters).

### 2. App Store Connect API key (unlocks signing, TestFlight uploads, listings)

App Store Connect → Users and Access → Integrations → App Store Connect API → **Team Keys** → Generate API Key, access
**Admin** (it creates App IDs, capabilities, certificates and profiles through `-allowProvisioningUpdates`, uploads
builds and listings). Download the `.p8` (only once). GitHub → this repo → Settings → Secrets and variables → Actions →
**New repository secret**:

| Secret | Value |
|---|---|
| `APPLE_TEAM_ID` | the Team ID from step 1 |
| `ASC_KEY_ID` | the key's Key ID |
| `ASC_ISSUER_ID` | the Issuer ID shown above the keys list |
| `ASC_KEY_P8` | the whole `.p8` file, including the BEGIN/END lines |

### 3. Identifiers (developer portal → Certificates, Identifiers & Profiles → Identifiers)

Xcode registers these through the API key on the first signed build. If it cannot (or to check), create each App ID
and tick its capabilities:

| App ID (and the same with `.qa`) | Capabilities |
|---|---|
| `net.alummahnow.viewer` | Associated Domains |
| `net.alummahnow.viewer.clip` (QA: `net.alummahnow.viewer.qa.clip`) | an App Clip ID whose parent is the viewer's App ID; Associated Domains |
| `net.alummahnow.viewer.tv` | none |
| `net.alummahnow.viewer.mac` | Associated Domains (App Sandbox is in the app) |
| `net.alummahnow.studio` | Associated Domains, **App Attest**, App Groups (`group.net.alummahnow.studio`) |
| `net.alummahnow.studio.widgets` (QA: `net.alummahnow.studio.qa.widgets`) | App Groups (the same group as its app) |
| `net.alummahnow.studio.mac` | Associated Domains |
| `net.alummahnow.studio.mac.widgets` (QA: `net.alummahnow.studio.mac.qa.widgets`) | none (App Sandbox is in the extension; the Mac group is not registered) |
| `net.alummahnow.admin.widgets` (QA: `net.alummahnow.admin.qa.widgets`) | App Groups (the same group as its app, `group.net.alummahnow.admin`) |
| `net.alummahnow.admin.mac.widgets` (QA: `net.alummahnow.admin.mac.qa.widgets`) | none |

**App Groups for the widgets on iPhone and iPad.** It is not known whether an API key can register a group, so make
them by hand once, before the first tag with widgets:

1. Identifiers → the menu at the top right → **App Groups** → **+** → App Groups → Continue. Description `Studio widgets`,
   identifier `group.net.alummahnow.studio` → Continue → Register. Again for `Studio widgets QA`,
   `group.net.alummahnow.studio.qa`.
2. The menu → **App IDs** → **+** → App IDs → App → Description `Studio widgets`, Bundle ID **Explicit**
   `net.alummahnow.studio.widgets`, tick **App Groups** → Continue → Register. Again for `Studio widgets QA`,
   `net.alummahnow.studio.qa.widgets`.
3. Open each of the four App IDs `net.alummahnow.studio`, `net.alummahnow.studio.widgets`, `net.alummahnow.studio.qa` and
   `net.alummahnow.studio.qa.widgets` → tick **App Groups** → **Configure** → tick its group (the `.qa` IDs take the `.qa`
   group) → Continue → Save → Confirm.

The same for Admin: description `Admin widgets`, group `group.net.alummahnow.admin`, App IDs `net.alummahnow.admin` and
`net.alummahnow.admin.widgets`; and `Admin widgets QA`, `group.net.alummahnow.admin.qa`, `net.alummahnow.admin.qa` and
`net.alummahnow.admin.qa.widgets`.

Without these steps the apps still ship, without their widgets.

### 4. App Store Connect records (cannot be created through the API)

App Store Connect → Apps → **+** → New App, one per row, primary language English (U.S.), SKU of your choice, then add
**Arabic** as a localization. Actions → **App Store Connect records** → Run workflow shows which are still missing:

| Name | Platform | Bundle ID |
|---|---|---|
| Al Ummah Now | iOS | `net.alummahnow.viewer` |
| Al Ummah Now TV | tvOS | `net.alummahnow.viewer.tv` |
| Al Ummah Now for Mac | macOS | `net.alummahnow.viewer.mac` |
| Al Ummah Now Studio | iOS | `net.alummahnow.studio` |
| Al Ummah Now Studio for Mac | macOS | `net.alummahnow.studio.mac` |
| Al Ummah Now QA, Al Ummah Now TV QA, Al Ummah Now for Mac QA, Al Ummah Now Studio QA, Al Ummah Now Studio for Mac QA | same platforms | the `.qa` ids |

If App Store Connect says a name is taken, change the record's
name and the matching `store/apple/<app>/metadata/*/name.txt` in a PR.

Per production record, once (CI does not set these):
- **TestFlight**: an internal group with the testers. External testers need Beta App Review of the first build.
- **App Privacy**: enter the answers from [`store/apple/app-privacy.md`](../store/apple/app-privacy.md)
  (viewer: six types linked to a signed-in account, Device ID among them; on Apple TV only Device ID, not linked; Studio:
  seven linked types). A change to that file needs the same change here, by hand, in every app record.
- **App Information**: categories (Photo & Video; secondary Entertainment, Studio none), content rights, and the age
  rating questionnaire from [`store/apple/age-rating.md`](../store/apple/age-rating.md). Re-check the answers at every
  release; a new answer goes in that file first.
- **App Review Information** (only when submitting, by hand): anyone can create an account, so leave
  **Sign-in required** unticked for every app. Studio's steps and the notes to paste are in
  [`store/apple/studio-review-notes.md`](../store/apple/studio-review-notes.md).
- **Privacy Policy URL** is uploaded from `privacy_url.txt`.

### 5. Turn on listing uploads (optional)

Repository → Settings → Secrets and variables → Actions → **Variables** → `APPLE_LISTINGS` =
`viewer-ios,viewer-tv,viewer-mac,studio-ios,studio-mac` (any subset of the folders in `store/apple`). From the next tag CI uploads
those apps' texts and screenshots to the version being released. Submitting for review stays a button in App Store
Connect.

### 6. videos admin → Mobile apps (unlocks universal links and App Attest)

In videos admin on each environment (QA: `.qa` bundle ids; production and stage: the production ids; the ids are
pre-filled):

| Field | Value |
|---|---|
| Apple → Team ID | the Team ID from step 1 |
| Apple → apps | already listed: viewer `net.alummahnow.viewer`, `net.alummahnow.viewer.mac`; studio `net.alummahnow.studio`, `net.alummahnow.studio.mac` (+ admin) |
| Apple → App Attest | **on**, environment **production** (TestFlight and App Store builds), only after a signed Studio build is in TestFlight |
| Attestation → enforce client ids (optional, later) | Studio iOS OAuth client ids `6f8073c6-754b-4d63-bf80-0546214e0d62` (production) / `45364a42-21f4-4359-a76c-0a1e6615fd7b` (QA), once proofs show up for Studio writes |

The site then serves `https://videos.alummahnow.net/.well-known/apple-app-site-association` (and the QA host). Check
on a device with a TestFlight build: a link in Notes to `https://videos.qa.alummahnow.net/en/video/<id>` opens the QA
app.

### 7. App icon

The icons are in (#69, approved 2026-11-20): crops of your own art, resized, built by `scripts/make-app-icons.swift`
from `art/app-icons/`. Viewer uses the videos art (the lit windows with the play button), Studio the whole videos
lantern, Admin the octagon art. Home-screen names: "Ummah Now", "Studio", "Admin" («الأمة الآن», «الاستوديو», «الإدارة»).

**Still needed from you: higher-resolution renders.** Your renders are about 554 px across, so the 1024 px App Store
icon and the Apple TV App Store icon and Top Shelf images (up to 2320 px wide) are enlarged and look soft. Home-screen
sizes are sharp. Send renders of the videos and octagon art at 2048 px or more (same art, same framing), drop them in
`icon-candidates/`, then run `swift scripts/make-app-icons.swift crop <icon-candidates>` and
`swift scripts/make-app-icons.swift apple` and open a PR.

## Native passkeys (Associated Domains)

"Sign in with a passkey" calls the platform passkey API, which only runs for an app the relying party lists. Each
app claims `webcredentials:$(AUN_PASSKEY_RP_DOMAIN)` (`qa.alummahnow.net` in Debug and QA, `alummahnow.net` in
Release; set in `brands/default/*.xcconfig`), and the RP domain serves `/.well-known/apple-app-site-association` with
`<APPLE_TEAM_ID>.<bundle id>` under `webcredentials.apps`.

- The App IDs `net.alummahnow.studio(.qa)`, `net.alummahnow.studio.mac(.qa)`, `net.alummahnow.admin(.qa)` and
  `net.alummahnow.admin.mac(.qa)` need the **Associated Domains** capability. The export's automatic distribution signing (`-allowProvisioningUpdates` with the API key) turns it on
  and makes matching profiles by itself.
- CI test builds and unsigned Mac builds (ad hoc) use `AUN_ENTITLEMENTS_VARIANT=.debug` (no Associated Domains), because
  macOS will not launch an app that claims a restricted entitlement without a profile. They have no native passkeys;
  "Sign in another way" still works. Admin's Mac Debug entitlements leave it out for the same reason; its QA and Release
  entitlements (and the iOS ones) carry it.

# Releasing Al Ummah Now Admin (staff only)

The Admin app (wiki `AUN-ADMIN-NATIVE`, AD10) is **internal**: TestFlight internal testing only, for iPhone, iPad and
Mac. There is no public download anywhere: no GitHub Release, no workflow artifact, no `.dmg` (this repo is public).
`.github/workflows/admin-release.yml` builds from an `admin-vX.Y.Z` tag on `main`:

```sh
git fetch origin && git tag -a admin-v0.1.0 -m "Admin v0.1.0" origin/main && git push origin admin-v0.1.0
```

| Build | With the secrets | Without |
|---|---|---|
| Admin iPhone + iPad (`AdminIOS`), production and QA | archived, signed (automatic) and uploaded to App Store Connect, internal testing only | unsigned archive, discarded |
| Admin Mac (`AdminMac`), production and QA | archived, signed for the Mac App Store and uploaded to App Store Connect (TestFlight for Mac), internal only | unsigned archive, discarded |

`workflow_dispatch` builds the same matrix and never uploads. TestFlight builds expire after 90 days: release at least
every 60 days.

## What the owner sets up for Admin (once)

- **Secrets** (same as Studio): `APPLE_TEAM_ID`, `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8` (App Store Connect team
  key, role Admin, so `-allowProvisioningUpdates` can create the App IDs, profiles and capabilities).
- **Bundle ids** (App IDs): `net.alummahnow.admin`, `net.alummahnow.admin.qa` (iOS + iPadOS) and
  `net.alummahnow.admin.mac`, `net.alummahnow.admin.mac.qa` (macOS).
- **Capabilities on each App ID**: Push Notifications and **Time Sensitive Notifications**
  (`com.apple.developer.usernotifications.time-sensitive`). The Mac ones also need App Sandbox with outgoing network.
  Critical Alerts are not used.
- **Widgets**: the App Groups and the App IDs of the extensions ("Widgets" above, owner checklist step 3).
- **Provisioning**: App Store distribution profiles for the ids (created by Xcode through the API key, or by hand
  in the developer portal if the key's role cannot).
- **App Store Connect records**: "Al Ummah Now Admin" and "Al Ummah Now Admin QA" for iOS, and the same two for macOS,
  with an internal testing group of staff (up to 100 App Store Connect users). Never submitted for review or external
  testing.
- **APNs**: one token-based `.p8` key (Key ID + Team ID) for the processor's direct APNs sender, through the secrets
  flow, never in chat. Topics are the four bundle ids above.
- Debug builds (CI, simulator, ad hoc Mac UI tests) carry no push entitlements, so CI needs none of this.
