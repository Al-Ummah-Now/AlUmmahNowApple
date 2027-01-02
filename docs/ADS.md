# Direct ads in the viewer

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
  `accessToken()` answers nil for both, so never use it to decide about ads. When the server ends a sign-in the app shows
  signed out; `EndedSignIn` remembers that on the device, and there are no ads until the person signs in again.
- **The answer to "does this person get ads"** is kept 5 minutes, a no as well as a yes, and forgotten when the person leaves
  the app (the Mac app: switches to another one) or signs in or out. A check that was on its way then is asked again. Memberships
  are bought on the website, so leaving the app is also how a purchase reaches it. A card nobody has seen yet goes when a
  later check says no.
- **Nothing is asked while the app is away,** also when its video plays on in picture in picture and the next one starts.
- **Hide takes the ad from every page that shows it:** on a Mac, Home and the video page are two windows, and elsewhere Home
  stands behind the video. The page where the person pressed Hide closes the space at once; another one that is on the screen
  keeps it until the place is out of view.
- **The picture** is wide where the page is at least 600 pt wide (`AdCard.wideFrom`), on Home as it is after the
  sidebar: an upright iPad with its sidebar open has the phone's square picture there. The video page on iPad always has
  the wide one, and the column beside the player a small one.
- **Long texts:** the sponsor's name stands beside the label, or under it at the full width of the texts when the two don't
  fit in one line. It is always whole, in every layout and text size, and the card grows with it. A domain from 31 letters on
  loses its beginning (`AdCard.shownDomain`), and lines break only after a dot or a hyphen. In the accessibility text sizes the
  menu stands in the label's row, under the picture. In About this ad the title and ✕ stay while the text scrolls.
  `ViewerAdFrames.checkCard` fails when two texts of the card share a place or one leaves the card.
- **An ad is a picture and a link.** The server sends the link's domain as the name and as the headline: a headline that
  equals the name, or an empty text, is left out without a gap. Fields the app does not know are ignored, also inside an ad,
  and so is `sponsor.kind`. A video ad comes with a still picture in `image`.
- **Priority:** `weight` 3, 2 and 1 are high, normal and low. The highest one that can show is shown, a lower one only when
  the person hid every higher one or its dates are over. Equal ones take turns, a page opening each; the first after the app
  starts is any of them (`AdRules.pick`).
- **About this ad** names the advertiser, and who paid only where `paidBy` is there. It names no dates: an ad may have no
  last day, which comes as a date far away.
- **Hide** moves VoiceOver to the page's own content: the heading beside the card's place, or the video's title.
- **The requests** for ads and for counting use a session of their own, without cookies, credentials or a cache, and with a
  fixed `User-Agent` and `Accept-Language`. Never add `X-AUN-Client` or a token to them.
- **The card is checked when it is first drawn,** not only when the answer comes: it can wait far under the screen. For
  an answer older than 5 minutes, or an ad that is over, the page asks again a screen before the person gets there. Once
  drawn, the card stays, except after a clear no: when the person comes back to the app or the page, "does this person
  get ads" is asked for a drawn card too, and a no takes the card and keeps its space. Without a clear answer the card
  stays.
- **Counted as shown** is half of the card for a second without a break, while the app is active, no full-screen player
  stands over the page, and, on a Mac, something of the window is on the screen.
- **Our website inside the app:** the app opens no Home or video page of the website inside itself. If it ever does, it must add
  `?inapp=1` to the address, so the page shows no ads of its own there.
- **Fixtures:** `-AUNFixtureAds simple|longDomain|paidBy|long|turns|none|off`, `off` without it; `turns` has another name for
  each request. The video whose page may have
  one is `-AUNOpenVideo fixture-ads`. Review frames: CI → Run workflow with `review_frames` = `ViewerAdFrames`.

## Where the apps differ from the contract

Accepted on 2027-01-01:

1. **Where a card may come.** A SwiftUI page does not hold its place when something above grows, so a card comes only while
   its place is under the screen's edge, or while nothing stands under it. If the place on Home is already in view, the card
   waits until it is under the edge again. A card that has to go while it is in view leaves its space until the place is off
   the screen.
2. **The video page reserves no empty place.** "Up next" waits for the card instead, a second at most, only for people who
   get ads, and not while the last list is known to have none for them.
3. **A page opening.** Coming back to a page, or to the app, within 5 minutes is the same opening, with the same card
   and no second count, also while the video page loads again. Later, or after a change of language or account, the page
   asks again. A card the person has seen stays as long as they don't go to another page, however long the app was away,
   and is counted once; only a clear no to "does this person get ads" takes it.
4. **Video details that allow ads** are kept for one minute instead of five, so turning ads off for a video reaches its next
   opening.
5. **The sponsor's name is never cut** (2027-01-02), where the contract ends it with "…" after two or three lines.

## Before the first release that shows ads

The store answers still say there are no ads, which is true while the `ads` switch is off. In the release that first shows
them, in one pull request:

1. The report page for ads (A7) and `POST /api/v1/ads/count` (A8) must be live in production first.
2. `store/apple/age-rating.json` and `.md`: `advertising` is `true` for `viewer-ios` and `viewer-mac`. Not for `viewer-tv`,
   `studio-ios`, `studio-mac` or Admin.
3. `store/apple/app-privacy.json` and `.md`, for `viewer-ios` and `viewer-mac`: Usage Data → Advertising Data (how many times an
   ad was shown and opened), **not** linked to the person, **not** used for tracking, for Third-Party Advertising.
   Check the sentences there that say the apps have no ads.
4. The same in `PrivacyInfo.xcprivacy` of both apps: `NSPrivacyCollectedDataTypeAdvertisingData`. `NSPrivacyTracking` stays
   `false` and the tracking domains stay empty.
5. Read the store descriptions in both languages again for words such as "no ads".
6. The website's privacy policy must already say what is counted.
