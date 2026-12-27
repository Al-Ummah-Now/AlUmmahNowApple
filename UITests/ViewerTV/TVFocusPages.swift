import XCTest

/// Pages of the Apple TV app with what the remote stops at on each, to see that it can be read there.
@MainActor
struct TVFocusPage {
    let page: TVPage
    /// What to stop at, by the name of its picture.
    let stops: [(name: String, step: TVPage.Step)]

    private init(
        _ index: Int, _ name: String, _ arguments: [String], through steps: [TVPage.Step] = [],
        _ stops: [(name: String, step: TVPage.Step)]
    ) {
        page = .init(index: index, name: name, arguments: arguments, steps: steps)
        self.stops = stops
    }

    static func all(_ language: String) -> [TVFocusPage] {
        let arabic = language == "ar"
        func to(_ destination: String, _ extra: String...) -> [String] { ["-AUNReviewDestination", destination] + extra }
        let more = to("more", "-AUNFixtureSignedIn", "YES", "-AUNFixtureEvents", "YES")
        let shorts = TVPage.Step.label(en: "Shorts", ar: "المقاطع القصيرة")
        let filters = TVPage.Step.label(en: "Filters", ar: "المرشحات")
        let date = TVPage.Step.labelPrefix(en: "Upload date", ar: "تاريخ الرفع")
        let playlist = to("search", "-AUNReviewQuery", arabic ? "مرئيات مختارة" : "Selected videos")
        let results = to("search", "-AUNReviewQuery", arabic ? "الكهف" : "Kahf")
        let live = [
            "-AUNFixtureLive", "YES", "-AUNFixturePlayable", "YES", "-AUNOpenLive", FixtureIDs.live,
        ]
        return [
            .init(80, "more", more, [("subscriptions", .id("viewer-subscriptions")), ("shorts", shorts)]),
            .init(
                81, "help", more, through: [.label(en: "About and help", ar: "حول المنصة والمساعدة")],
                [
                    ("about", .label(en: "About", ar: "حول")),
                    ("contact", .label(en: "Contact", ar: "تواصل معنا")),
                ]),
            .init(
                82, "explore", to("explore"),
                [
                    ("language", .label(en: "Arabic", ar: "العربية")), ("topic", .idPrefix("explore-topic-")),
                    ("channel", .idPrefix("explore-channel-")),
                ]),
            .init(83, "search", results, [("type", .label(en: "Channels", ar: "قنوات")), ("filters", filters)]),
            .init(
                84, "nothing-found", to("search", "-AUNReviewQuery", "zzzz"),
                [("channel", .idPrefix("explore-channel-")), ("topic", .idPrefix("explore-topic-"))]),
            .init(
                85, "filters", results, through: [filters],
                [
                    ("date", date), ("verified", .labelPrefix(en: "Verified only", ar: "الموثّق فقط")),
                    ("clear", .label(en: "Clear filters", ar: "مسح المرشحات")),
                    ("apply", .label(en: "Show results", ar: "عرض النتائج")),
                ]),
            .init(86, "filter-options", results, through: [filters, date], [("today", .label(en: "Today", ar: "اليوم"))]),
            .init(
                87, "manage-playlists", more, through: [.id("viewer-manage-playlists")],
                [("later", .id("duplicates-watch-later"))]),
            .init(
                88, "duplicates", more, through: [.id("viewer-manage-playlists"), .id("duplicates-watch-later")],
                [("keep", .label(en: "Keep this entry", ar: "احتفظ بهذا الموضع"))]),
            .init(
                94, "dialog", more,
                through: [
                    .id("viewer-manage-playlists"), .id("duplicates-watch-later"),
                    .button(en: "Remove duplicates", ar: "إزالة التكرارات"),
                ],
                [("cancel", .label(en: "Cancel", ar: "إلغاء"))]),
            .init(
                95, "recent", to("search", "-viewer.recentSearches", "<5b224b616866225d>"),
                [("term", .label(en: "Kahf", ar: "Kahf"))]),
            .init(
                96, "post", ["-AUNOpenChannel", "fixture-channel", "-AUNFixtureHomeSections", "YES"],
                through: [.idPrefix("section-post-")],
                [("text", .labelPrefix(en: "A new series starts", ar: "تبدأ سلسلة جديدة"))]),
            .init(
                89, "short-comments", more, through: [shorts, .id("viewer-short-comments")],
                [
                    ("done", .label(en: "Done", ar: "تم")),
                    ("comment", .labelPrefix(en: "Yusuf", ar: "يوسف")),
                ]),
            .init(
                90, "playlist-player", playlist,
                through: [.id("search-playlist-fixture-playlist"), .id("viewer-playlist-play-all")],
                [("next", .id("playlist-player-next"))]),
            .init(91, "home", to("home"), [("language", .id("language-toggle"))]),
            .init(
                92, "channel", ["-AUNOpenChannel", "fixture-channel", "-AUNFixtureHomeSections", "YES"],
                [("tab", .id("viewer-channel-tab-videos")), ("post", .idPrefix("section-post-"))]),
            .init(
                93, "live", live,
                [
                    ("report", .id("tv-report-stream")), ("details", .id("live-title")),
                    ("message", .idPrefix("tv-report-chat-lcm")),
                ]),
        ]
    }

    func record(_ test: XCTestCase, language: String, theme: String) {
        let app = StoreScreenshot.launch(language, theme, extra: page.arguments)
        func capture(_ part: String) {
            StoreScreenshot.capture(
                app, test, .init(language: language, theme: theme, index: page.index, name: "focus-\(page.name)-\(part)"))
        }
        // What was not reached is filed as it stands, so the picture shows where the remote stopped.
        if page.open(app, language: language) {
            for stop in stops {
                let reached = page.reach(stop.step, in: app, language: language)
                TVPage.pause(1)
                capture(reached ? stop.name : stop.name + "-not-reached")
            }
        } else {
            capture("not-reached")
        }
        app.terminate()
    }
}
