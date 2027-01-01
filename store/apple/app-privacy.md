# App Privacy answers (App Store Connect → App → App Privacy)

Drawn from the code; each answer names its source. The machine-readable copy is [`app-privacy.json`](app-privacy.json)
(CI checks the cited files exist: `scripts/check-store-metadata.py`). Update both when a feature adds a network call,
sign-in or an SDK. App Store Connect has no API for these answers that works with the team API key, so they are entered
by hand once per app record.

**Tracking: No, for every app.** No app links an analytics, advertising or attribution SDK (`project.yml`,
`Packages/AUNCoreKit/Package.swift`: Apple frameworks and aun-core only), and nothing is shared with data brokers or
for advertising.

**Privacy manifests.** Each app target carries `Apps/<target>/PrivacyInfo.xcprivacy` with the same collected data types
as below and its required-reason APIs: UserDefaults (`CA92.1`) in every app, and in Studio and Admin, which link
aun-core (Rust: file metadata through `stat`, a monotonic clock for timeouts), file timestamps (`C617.1`) and system boot
time (`35F9.1`). CI (`scripts/check-store-metadata.py`) fails if a manifest is missing, tracks, lacks those reasons, or
lists other data types than `app-privacy.json`. Studio's widget extensions share `Apps/StudioWidgets/PrivacyInfo.xcprivacy`:
they collect nothing and have no network. A feature that checks free disk space (offline downloads) adds the disk
space category (`E174.1`) in the same PR.

## Al Ummah Now (iPhone and iPad, Apple TV, Mac)

Signing in is optional (iPhone, iPad and Mac; Apple TV stays a guest). A signed-in viewer's data is **Data Linked to
You**, used for **App Functionality** only, none for tracking (iPhone, iPad and Mac):

| App Store Connect data type | Why | Source |
|---|---|---|
| Contact Info → **Email Address** | Sign-in (OAuth, `email` scope, the Viewer client) returns the account's email, shown in the account sheet | `Packages/AUNCoreKit/Sources/AUNCoreKit/ViewerAccountBootstrap.swift`, `Packages/AUNAccount/Sources/AUNAccount/ViewerSession.swift` |
| Contact Info → **Name** | The account's display name and avatar (`profile` scope), in the header and the account sheet | `Packages/AUNAccount/Sources/AUNAccount/ViewerAccountViews.swift` |
| Identifiers → **User ID** | Signed in, every viewer request carries the account's token; the account id keys its tokens in the Keychain | `ViewerAccount.swift`, `Packages/AUNCoreKit/Sources/AUNCoreKit/KeychainStorage.swift` |
| Usage Data → **Product Interaction** | Signed in: the videos watched (watch history, unless the viewer pauses it), likes, subscriptions and notification bells are saved to the account, so the library and the site show them | `Packages/AUNCoreBridge/Sources/AUNCoreBridge/Viewer/Library.swift`, `Viewer/Engagement.swift`, `Packages/AUNFeatures/Sources/AUNFeatures/WatchView.swift` |
| User Content → **Other User Content** | Signed in: comments and replies on videos and community posts, live chat messages, poll votes, playlists the viewer makes (title, privacy, videos) and reports with their optional details. Comments and chat messages are public and scanned for the community guidelines | `Viewer/Library.swift`, `Viewer/Comments.swift`, `Viewer/Community.swift`, `Viewer/LiveChatWriting.swift`, `Packages/AUNFeatures/Sources/AUNFeatures/Actions/ActionSheets.swift` |
| Identifiers → **Device ID** | Signed in, with notifications allowed: the APNs device token, a random install id, language, platform and app version are saved for the account (`PUT /api/devices/:installId`) so notifications can reach the device; removed at sign-out. The live-viewer id below goes under this answer too: App Store Connect has one answer per data type, and the linked one counts | `AppPushController.swift`, `NotificationsAndEvents.swift`, `Apps/ViewerIOS/App.swift`, `Apps/ViewerMac/ViewerMacPush.swift` |

On **Apple TV** everything is **Data Not Linked to You**, used for **App Functionality** only, none for tracking. It has no
sign-in and no notifications, so this is its only data type:

| App Store Connect data type | Why | Source |
|---|---|---|
| Identifiers → **Device ID** | While watching a live stream, the viewer sends a random per-view UUID (`viewerId`) in the live-viewer heartbeat (`POST /api/live-streams/:id/viewers`) so the server can deduplicate concurrent viewer counts; the server keeps it in memory for up to ~75 s across requests (longer than servicing a single request in real time) and does not link it to an account or device hardware. Sent by iPhone, iPad, Apple TV, and Mac. | `Live.swift`, `Packages/AUNFeatures/Sources/AUNFeatures/Live/LiveModels.swift`, `Packages/AUNFeatures/Sources/AUNFeatures/Live/LiveViews.swift` |

Not collected:

| Question | Answer | Source |
|---|---|---|
| Account, name, email, user ID (Apple TV) | None: Apple TV has no sign-in (`GuestAuthSession`) | `Packages/AUNCoreBridge/Sources/AUNCoreBridge/Services.swift` |
| Watch history and usage while signed out | Not sent: a guest reads the catalog and subtitles with GETs without an account; history is saved only for a signed-in account (Product Interaction above) | `NativeCatalogService.swift`, `Packages/AUNPlayer/Sources/AUNPlayer/PlayerController.swift` |
| Site theme | Read from the public admin-api endpoint; nothing sent | `SiteTheme.swift` |
| App Attest, IDFV, IDFA | None in the viewer. Its only device IDs are the notification token and install id, and the live-viewer id | `Packages/AUNFeatures/Sources/AUNFeatures/ViewerBootstrap.swift` |
| Crash and diagnostic data | Not sent: `AUNLog` writes to the device's own log only | `AppEnvironment.swift` |
| Settings (language, theme) | Kept on the device | `Packages/AUNDesign/Sources/AUNDesign/AppSettings.swift` |
| Where the last video stopped | Kept on the device, one entry, for coming back to it | `Packages/AUNPlayer/Sources/AUNPlayer/PlaybackPositionStore.swift` |

## Al Ummah Now Studio (iPhone and iPad, Mac)

**Data Linked to You**, every type used for **App Functionality** only, none for tracking:

| App Store Connect data type | Why | Source |
|---|---|---|
| Contact Info → **Email Address** | Sign-in (OAuth, `email` scope) returns the account's email, shown in the account switcher | `Packages/AUNCoreKit/Sources/AUNCoreKit/CoreAccountService.swift`, `Studio/Accounts.swift` |
| Contact Info → **Name** | The account's display name (`profile` scope), shown in the account switcher | same |
| Identifiers → **User ID** | Every Studio request carries the account's token; the account id keys tokens and per-account choices | `Studio/StudioService.swift`, `AUNCoreKit/KeychainStorage.swift` |
| User Content → **Photos or Videos** | Videos the creator picks are uploaded to their channel; the camera picture is sent while they are live | `Studio/TUSTransfer.swift`, `AUNStudio/Upload/UploadView.swift`, `AUNStudioCapture/LiveCamera.swift`, `AUNStudio/Live/LiveBroadcaster.swift` |
| User Content → **Audio Data** | The microphone’s sound is sent while the creator is live, from Go live until End stream | `AUNStudioCapture/LiveCamera.swift`, `AUNStudio/Live/LiveBroadcaster.swift` |
| User Content → **Other User Content** | Titles, descriptions, tags, categories, playlists, schedules | `Studio/UploadModels.swift`, `Studio/ContentModels.swift` |
| Identifiers → **Device ID** | Signed in, with notifications allowed: the APNs device token, a random install id, language, platform and app version are saved for the account (`PUT /api/devices/:installId`) so notifications can reach the device; removed at sign-out. On iPhone and iPad also, once videos admin turns Apple attestation on: an App Attest key id and assertions prove writes come from the genuine app (fraud prevention); the proof is bound to the signed-in account | `AppPushController.swift`, `NotificationsAndEvents.swift`, `Apps/StudioIOS/App.swift`, `Apps/StudioMac/App.swift`, `AUNCoreBridge/Attestation.swift`, `AUNCoreKit/StudioBootstrap.swift` |

Not collected: **Search History** (Studio's suggestions are answered in real time; api-videos `search.router.ts` stores no
query: `CoreSearchService.swift`), **Usage Data** (Analytics reads the channel's own numbers; the app reports no usage:
`Studio/AnalyticsModels.swift`), **Diagnostics** (device log only), **Location, Contacts, Health, Financial, Browsing
History, Purchases** (never read). Studio for Mac has no App Attest; its Device ID is the notification token and install id.

Paths without a folder are under `Packages/AUNCoreBridge/Sources/AUNCoreBridge/`.
