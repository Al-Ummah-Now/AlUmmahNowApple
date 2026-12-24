# Age rating answers (App Store Connect → App Information → Age Rating)

Owner decisions E20-D1 (13+ everywhere, social media answered Yes) and E20-D7 (Entertainment as the secondary category),
wiki [E20 §3.1](https://github.com/Al-Ummah-Now/AlUmmahNowWiki/blob/main/epics/E20-system-parental-controls.md). The answers
are in [`age-rating.json`](age-rating.json), and CI enters them: `scripts/asc_store_info.py` sets each record's primary
and secondary category and every age rating answer through the App Store Connect API (4.6: `appInfos` category
relationships, `ageRatingDeclarations` including social media, messaging and chat, age assurance, parental controls,
dating, shared location and the override), then reads them back and prints them. It runs at every release
(`release.yml`, job `listings-info`) and on demand from `main` (Actions → **Category and age rating**, with a dry-run
option). It only sends what differs; a record that doesn't exist yet (for Mac) is skipped and set on the first run after
it is created. App Information is changed only while a version is being prepared or was rejected. In review, waiting for
release or live it is only compared: a notice when it matches, an error when it differs. After such an error, run the
workflow once the next version is being prepared. `scripts/check-store-metadata.py` (CI)
checks that no question is missing and that the cited files exist.

How the answers map: content frequencies none/infrequent/frequent → `NONE`/`INFREQUENT`/`FREQUENT`; Health or wellness
topics is a Yes/No question in App Store Connect, so any frequency but none is Yes; Contests and Simulated gambling take a
frequency in App Store Connect, so only No maps (a Yes makes the job stop and ask for the frequency here); `overrideTo`
→ **Override to Higher Age Rating** (`ageRatingOverrideV2`). Not set by the job: the **Age Suitability URL** until the
parents' guide is published (add `"ageSuitabilityUrl"` to the app's answers and it is sent), Made for Kids (none of the
apps is) and the Korea override.

| Record | Result | Category | Secondary |
|---|---|---|---|
| Al Ummah Now (iOS), for Mac | 13+ | Photo & Video | Entertainment |
| Al Ummah Now TV | 13+ | Photo & Video | Entertainment |
| Al Ummah Now Studio (iOS), Al Ummah Now Studio for Mac | 13+, by **Override to Higher Age Rating** | Photo & Video | none |

Admin and the QA records are TestFlight internal only and have no rating.

- **Social media: Yes** on iOS and Mac from the first release. Apple counts a feed people view, like and share, and
  answering Yes now means the rating and the Social Media time allowance don't change when those features ship. TV only
  plays videos: No. **Disabled under 13: No**, because a Yes also promises a feed made for children.
- **User-generated content: Yes**, the videos come from creators.
- **Messaging and chat: Yes** on iOS and Mac: signed-in viewers write comments, reply, comment on community posts and
  send live chat messages. Each first post asks for the community guidelines (report, block, filtering and review, and
  the contact link), every comment and message has Report and Block, and the server scans what is written. TV only reads
  the chat: No.
- **Age assurance: No.** A date of birth people type themselves is not assurance. **Parental controls: No.** Parents use
  the device's own.
- **Infrequent** where creators' talks and news can touch a theme (realistic violence, weapons, alcohol and drug
  references, medical, wellness and mature themes). Videos above that are age-restricted and need a signed-in 18+ account.
- **Dating and relationships, Shared location: No** (required since 16 November 2026; every app answers by 12 January 2027).
- **Age Suitability URL:** the parents' guide, once it is published (E20-S1).
- Names, subtitles, keywords, promotional texts and descriptions never say "for kids" or "for children", in either
  language: Apple reserves them for the Kids category (guideline 2.3.8). The same check enforces it.
