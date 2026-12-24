# CLAUDE.md: Al Ummah Now Apple apps

Native viewer and Studio apps for iOS, iPadOS, tvOS and macOS. Swift + SwiftUI, AppKit on macOS where it is needed.
Product spec: `docs/native-apps/EPICS.md` in https://github.com/Al-Ummah-Now/AlUmmahNow. Plan: `docs/PLAN.md`.

## Commands
- `make generate`: create `AlUmmahNow.xcodeproj` from `project.yml` (the project is not committed).
- `make check-generate` (CI runs it): fails if `make generate` or a package resolve changes or adds a file. Xcode
  can move Info.plist keys into `INFOPLIST_KEY_*` build settings when it edits the generated project. Never commit a
  stripped `Apps/*/Info.plist`: put the key in `project.yml` and run `make generate`, which writes the full file back.
- `make lint`, `make format`.
- `make test-ios | test-ipad | test-tvos | test-mac`, `make build-all` (these call `scripts/ci.sh`, the same as CI).
- Open `AlUmmahNow.xcworkspace`.

## Rules
- **Public repo.** Never commit secrets, certificates, provisioning profiles, API keys or `.env` files.
- **Small PRs into `main`, CI green**, then a rebase merge (`gh pr merge --rebase`), never squash: a squash commit is
  authored with the merger's account email. Commit as `meywd <3499969+meywd@users.noreply.github.com>`. Conventional
  commit titles.
- **No TODO/FIXME/HACK comments** (lint fails). Implement it or open a GitHub issue labelled `queue`.
- **No `print`.** Use `AUNLog` (os.Logger).
- **Every user-facing string goes through `L10n`**, with both `en` and `ar` entries in
  `Packages/AUNDesign/Sources/AUNDesign/Resources`. A test fails on missing keys.
- **Bilingual and RTL in every UI story**: leading/trailing only, snapshot en and ar, UI test in ar.
  Server content uses `*Localized` fields with fallback to the plain field.
- **No brand name, domain or app ID outside `brands/`** (`make check-brands`, CI). Copy says `{brand}`; code reads
  `AppBrand.current`. In Arabic keep `{brand}` a separate word: no joined «لـ», «بـ» or «و». See `docs/BRANDS.md`.
- **Fanous tokens only** for colors (`Fanous.*`), no literals in views.
- **Autoplay of the next item stays off by default** (spec 21.6). No engagement dark patterns.
- **Every core call goes through a protocol in `AUNCoreBridge`**, so the Rust XCFramework can replace the temporary
  native implementation without touching features.
- **APIs must exist in the CI SDK** (Xcode 27.1 on the `xcode-27` runner, simulators iOS/tvOS 27.0; `XCODE_VERSION` in the
  workflows). Deployment targets stay iOS/tvOS 17, macOS 14.
- **Never upload to TestFlight or the App Store by hand.** Releases are tag-triggered from `main` only (`docs/RELEASING.md`).
- Every feature is tier-aware once Epic 27 entitlements land; never hard-code plans. Never use Stripe.
- **UI copy tone (en + ar):** Al Ummah Now is a content-sharing site, not a lectures library. Use YouTube's neutral
  words (videos, Shorts, live streams, posts, playlists, channels, creators, the community; watch, upload, share,
  subscribe, save, explore). Never describe the platform as lessons, lectures, courses, a library or "beneficial
  knowledge" («دروس، محاضرات، مكتبة، العلم النافع»), and no entertainment or hype words. Content categories keep
  their names. Arabic "video" is «مرئي / مرئيات». Full guide: wiki page "Copy Tone Guide".

## Layout
`brands/` one folder per brand · `Packages/AUNBrand` the built brand · `AUNCoreBridge` models, protocols, temporary native services · `AUNDesign` Fanous tokens, L10n, components ·
`AUNPlayer` AVKit wrapper · `AUNFeatures` viewer screens · `AUNStudio` Studio engines and screens ·
`AUNStudioWidgets` Studio's widgets (drawn by the `Apps/Studio*Widgets` extensions) ·
`AUNWidgetParts` what every app's widgets are drawn with · `AUNAdminWidgets` the Admin app's widgets (drawn by the `Apps/Admin*Widgets` extensions) ·
`Apps/*` thin app targets · `UITests/*` XCUITest.
