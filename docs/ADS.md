# Our own ads in the viewer

Quiet cards on Home and the video page, placed by our team in the videos admin. No ad network, no advertising SDK, no
advertising identifier and no App Tracking prompt. The contract is `docs/features/ads.md` in AlUmmahNow; this page is what
the Apple apps add to it.

| Part | Where |
|---|---|
| The reader, the pick, the requests, the counting message, fixtures | `AUNCoreBridge/Ads.swift` |
| One ad per page opening, where it may appear, what was hidden | `AUNFeatures/Ads/PageAd.swift` |
| The card and About this ad | `AUNFeatures/Ads/AdCard.swift` |

- **Platforms:** iPhone and iPad ask as `ios`, the Mac app as `macos`. Apple TV, Studio and Admin never ask.
- **Signed in, but no token:** `AuthSessionProviding.standing()` tells an account whose sign-in ended from a guest.
  `accessToken()` answers nil for both, so never use it to decide about ads.
- **The requests** for ads and for counting use a session of their own, without cookies, credentials or a cache, and with a
  fixed `User-Agent` and `Accept-Language`. Never add `X-AUN-Client` or a token to them.
- **Nothing moves.** A SwiftUI page does not hold its place when something above grows, so a card comes only while its place
  is under the screen's edge, or while nothing stands under it. On the video page "Up next" waits for it, a second at most and
  only for people who get ads. A card that has to go while it is in view leaves its space until the place is off the screen.
- **An opening** of a page lasts while the page is open. Coming back to it within 5 minutes is the same opening, with the same
  card and no second count. Later, or after a change of language or account, the page asks again.
- **Our website inside the app:** the app opens no Home or video page of the website inside itself. If it ever does, it must add
  `?inapp=1` to the address, so the page shows no ads of its own there.
- **Fixtures:** `-AUNFixtureAds sponsor|paidBy|own|none|off`, `off` without it. Review frames: CI → Run workflow with
  `review_frames` = `ViewerAdFrames`.

## Before the first release that shows ads

The store answers still say there are no ads, which is true while the `ads` switch is off. In the release that first shows
them, in one pull request:

1. The report page for ads (A7) and `POST /api/v1/ads/count` (A8) must be live in production first.
2. `store/apple/age-rating.json` and `.md`: `advertising` is `true` for `viewer-ios` and `viewer-mac`. Not for `viewer-tv`,
   `studio-ios`, `studio-mac` or Admin.
3. `store/apple/app-privacy.json` and `.md`, for `viewer-ios` and `viewer-mac`: Usage Data → Advertising Data (how many times an
   ad was shown and opened), **not** linked to the person, **not** used for tracking, for Third-Party Advertising and Developer's
   Advertising or Marketing. Check the sentences there that say the apps have no ads.
4. The same in `PrivacyInfo.xcprivacy` of both apps: `NSPrivacyCollectedDataTypeAdvertisingData`. `NSPrivacyTracking` stays
   `false` and the tracking domains stay empty.
5. Read the store descriptions in both languages again for words such as "no ads".
6. The website's privacy policy must already say what is counted.
