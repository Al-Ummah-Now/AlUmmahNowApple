import XCTest

/// Every page of the Apple TV app that has a title, with the way to it by remote.
@MainActor
struct TVPage {
    enum Step {
        case id(String)
        case idPrefix(String)
        case label(en: String, ar: String)
        /// The start of a label: a row also says its value or its count.
        case labelPrefix(en: String, ar: String)
        /// A button that says the same as the page's title.
        case button(en: String, ar: String)
    }

    let index: Int
    let name: String
    let arguments: [String]
    var steps: [Step] = []
    /// How often to press Down to bring the page's content up to where the title is.
    var downs = 4

    private static let sections = [
        "-AUNOpenChannel", "fixture-channel", "-AUNFixtureChannelLive", "live", "-AUNFixtureHomeSections", "YES",
    ]
    private static let more = [
        "-AUNReviewDestination", "more", "-AUNFixtureSignedIn", "YES", "-AUNFixtureEvents", "YES",
    ]
    private static func search(_ query: String) -> [String] {
        ["-AUNReviewDestination", "search", "-AUNReviewQuery", query]
    }

    /// More than fits on the screen, so that a page scrolls.
    static let longPages = ["-AUNFixtureLongPages", "YES"]

    static func all(_ language: String) -> [TVPage] {
        let arabic = language == "ar"
        let playlist = Step.id("search-playlist-fixture-playlist")
        let shorts = Step.label(en: "Shorts", ar: "المقاطع القصيرة")
        return [
            .init(index: 60, name: "channel", arguments: sections, downs: 2),
            .init(
                index: 61, name: "playlist", arguments: search(arabic ? "مرئيات مختارة" : "Selected videos"),
                steps: [playlist]),
            .init(
                index: 62, name: "topic", arguments: ["-AUNReviewDestination", "explore"], steps: [.idPrefix("explore-topic-")]),
            .init(index: 63, name: "calendar", arguments: more, steps: [.id("viewer-calendar")]),
            .init(index: 64, name: "subscriptions", arguments: more, steps: [.id("viewer-subscriptions")]),
            .init(
                index: 65, name: "help", arguments: more, steps: [.label(en: "About and help", ar: "حول المنصة والمساعدة")]),
            .init(index: 66, name: "manage-playlists", arguments: more, steps: [.id("viewer-manage-playlists")], downs: 11),
            .init(
                index: 67, name: "duplicates", arguments: more,
                steps: [.id("viewer-manage-playlists"), .id("duplicates-watch-later")]),
            .init(
                index: 68, name: "filters", arguments: search(arabic ? "الكهف" : "Kahf"),
                steps: [.label(en: "Filters", ar: "المرشحات")], downs: 8),
            .init(index: 69, name: "short-comments", arguments: more, steps: [shorts, .id("viewer-short-comments")], downs: 8),
            .init(index: 70, name: "post", arguments: sections, steps: [.idPrefix("section-post-")]),
            .init(index: 71, name: "shorts", arguments: more, steps: [shorts]),
            .init(
                index: 72, name: "playlist-player", arguments: search(arabic ? "مرئيات مختارة" : "Selected videos"),
                steps: [playlist, .id("viewer-playlist-play-all")]),
        ]
    }

    /// Moves the remote onto what the step names, and leaves it there.
    func reach(_ step: Step, in app: XCUIApplication, language: String) -> Bool {
        focus(element(step, in: app, language: language), in: app)
    }

    /// Opens the page. False when the remote could not reach it.
    func open(_ app: XCUIApplication, language: String) -> Bool {
        for step in steps {
            guard reach(step, in: app, language: language) else { return false }
            XCUIRemote.shared.press(.select)
            Self.pause(3)
        }
        Self.pause(2)
        return true
    }

    private func element(_ step: Step, in app: XCUIApplication, language: String) -> XCUIElement {
        let match: NSPredicate =
            switch step {
            case .id(let id): NSPredicate(format: "identifier == %@", id)
            case .idPrefix(let prefix): NSPredicate(format: "identifier BEGINSWITH %@", prefix)
            case .label(let english, let arabic): NSPredicate(format: "label == %@", language == "ar" ? arabic : english)
            case .labelPrefix(let english, let arabic):
                NSPredicate(format: "label BEGINSWITH %@", language == "ar" ? arabic : english)
            case .button(let english, let arabic):
                NSPredicate(
                    format: "label == %@ AND elementType == %d", language == "ar" ? arabic : english,
                    XCUIElement.ElementType.button.rawValue)
            }
        // A search field may hold the same words as the card it found.
        return app.descendants(matching: .any).matching(match)
            .matching(NSPredicate(format: "elementType != %d", XCUIElement.ElementType.searchField.rawValue)).firstMatch
    }

    /// Down or up to the element's row, then along it. In a list the row has the focus, not what is in it.
    private func focus(_ element: XCUIElement, in app: XCUIApplication) -> Bool {
        _ = element.waitForExistence(timeout: 15)
        for _ in 0..<30 {
            let focused = Self.focused(app)
            guard element.exists, focused.exists else {
                XCUIRemote.shared.press(.down)
                continue
            }
            let from = focused.frame
            let to = element.frame
            if from.contains(CGPoint(x: to.midX, y: to.midY)) { return true }
            if from.maxY <= to.minY || to.midY > from.maxY {
                XCUIRemote.shared.press(.down)
            } else if from.minY >= to.maxY || to.midY < from.minY {
                XCUIRemote.shared.press(.up)
            } else {
                XCUIRemote.shared.press(from.midX > to.midX ? .left : .right)
            }
        }
        return false
    }

    static func focused(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch
    }

    static func press(_ button: XCUIRemote.Button, times: Int) {
        for _ in 0..<times { XCUIRemote.shared.press(button) }
        pause(1.5)
    }

    static func pause(_ seconds: TimeInterval) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }

    /// Review frames: the page as it opens, scrolled down, and back at its top.
    func record(_ test: XCTestCase, language: String, theme: String) {
        let app = StoreScreenshot.launch(language, theme, extra: arguments + Self.longPages)
        func capture(_ part: String) {
            StoreScreenshot.capture(
                app, test, .init(language: language, theme: theme, index: index, name: "title-\(name)-\(part)"))
        }
        // A page that was not reached is filed as it stands, so the picture shows where the remote stopped.
        let opened = open(app, language: language)
        capture(opened ? "a-top" : "not-reached")
        if opened {
            Self.press(.down, times: downs)
            capture("b-scrolled")
            Self.press(.up, times: downs + 4)
            capture("c-back")
        }
        app.terminate()
    }
}
