import XCTest

@MainActor
enum ViewerDetailFrames {
    static func record(_ test: XCTestCase, language: String, theme: String) {
        let arabic = language == "ar"
        let channel = arabic ? "الأمة الآن" : "Al Ummah Now"
        let playlist = arabic ? "مرئيات مختارة" : "Selected videos"
        let filters = arabic ? "عوامل التصفية" : "Filters"
        let shorts = arabic ? "المقاطع القصيرة" : "Shorts"
        for (query, row, name, index) in [
            (arabic ? "الكهف" : "Kahf", filters, "search-filters", 39), (channel, channel, "channel", 40),
            (playlist, playlist, "playlist", 41), ("", shorts, "shorts", 42),
        ] {
            var arguments = ["-AUNReviewDestination", query.isEmpty ? "more" : "search"]
            if !query.isEmpty { arguments += ["-AUNReviewQuery", query] }
            #if os(macOS)
                // The banner and the channel's first row of cards, whole: they end at 793, the second row starts at 807.
                if index == 40 { arguments += ["-AUNWindowHeight", "804"] }
            #endif
            let app = StoreScreenshot.launch(language, theme, extra: arguments)
            ViewerNavigationFrames.open(app.buttons[row].firstMatch, in: app)
            if index == 40 || index == 41 {
                XCTAssertTrue(
                    app.descendants(matching: .any)["video-card-fixture-7"].firstMatch
                        .waitForExistence(timeout: 30), app.debugDescription)
                if index == 41 {
                    XCTAssertTrue(
                        app.descendants(matching: .any)["viewer-playlist-play-all"].firstMatch.waitForExistence(timeout: 20))
                }
            } else if index == 42 {
                XCTAssertTrue(
                    app.descendants(matching: .any)["viewer-short-player"].firstMatch.waitForExistence(timeout: 30),
                    app.debugDescription)
                #if !os(iOS)
                    XCTAssertTrue(
                        app.buttons["viewer-short-next"].firstMatch.waitForExistence(timeout: 30),
                        app.debugDescription)
                #endif
            } else {
                XCTAssertTrue(
                    app.buttons[arabic ? "عرض النتائج" : "Show results"].firstMatch
                        .waitForExistence(timeout: 30), app.debugDescription)
            }
            if index == 40 || index == 41 {
                let shot = StoreScreenshot.Shot(language: language, theme: theme, index: index, name: name)
                #if os(iOS)
                    if index == 40 && UIDevice.current.userInterfaceIdiom == .phone {
                        framePhoneChannel(app)
                    }
                #endif
                ViewerNavigationFrames.capture(app, test, shot, distances: [44, 36, 54, 30, 30])
            } else {
                StoreScreenshot.capture(app, test, .init(language: language, theme: theme, index: index, name: name))
            }
            if index == 40 { recordChannelTabs(app, test: test, language: language, theme: theme) }
            app.terminate()
        }
    }

    #if os(iOS)
        private static func framePhoneChannel(_ app: XCUIApplication) {
            let nextPoster = app.buttons["video-card-fixture-6"].firstMatch
            let tabBar = app.tabBars.firstMatch
            guard nextPoster.waitForExistence(timeout: 15), tabBar.exists else { return }
            // Land the second poster's title above the floating tab bar while its duration
            // badge stays below the screen. Keep the channel header and all its tabs visible.
            let target = tabBar.frame.minY - 106
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.65))
            for _ in 0..<4 {
                let delta = target - nextPoster.frame.minY
                guard abs(delta) > 12 else { return }
                start.press(
                    forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: delta)),
                    withVelocity: .slow, thenHoldForDuration: 0.25)
            }
        }
    #endif

    #if os(iOS)
        /// A channel tab, from the More menu when the phone's one row has no room for it.
        private static func channelTab(_ app: XCUIApplication, key: String, arabic: Bool) -> XCUIElement {
            let home = app.buttons["viewer-channel-tab-home"].firstMatch
            XCTAssertTrue(home.waitForExistence(timeout: 20), app.debugDescription)
            let control = app.buttons["viewer-channel-tab-" + key].firstMatch
            let more = app.buttons["viewer-channel-tab-more"].firstMatch
            guard !control.exists, more.exists else { return control }
            more.tap()
            let titles = [
                "videos": arabic ? "المرئيات" : "Videos", "shorts": arabic ? "المقاطع القصيرة" : "Shorts",
                "playlists": arabic ? "قوائم التشغيل" : "Playlists", "posts": arabic ? "المنشورات" : "Posts",
                "about": arabic ? "نبذة" : "About",
            ]
            if control.waitForExistence(timeout: 5) { return control }
            return app.buttons[titles[key] ?? key].firstMatch
        }
    #endif

    private static func recordChannelTabs(_ app: XCUIApplication, test: XCTestCase, language: String, theme: String) {
        let arabic = language == "ar"
        var tabs = [
            ("videos", "video-card-fixture-7"),
            ("shorts", "video-card-fixture-5"),
            ("playlists", "viewer-collection-card-fixture-playlist"),
        ]
        #if !os(tvOS)
            // The channel's community posts (the viewer's actions are not on Apple TV).
            tabs.append(("posts", "post-comments-post-1"))
        #endif
        tabs.append(("about", arabic ? "تأملات في القرآن وحياة المجتمع." : "Reflections on the Quran and community life."))
        for (offset, tab) in tabs.enumerated() {
            let (key, content) = tab
            #if os(iOS)
                let control = channelTab(app, key: key, arabic: arabic)
            #else
                let control = app.buttons["viewer-channel-tab-" + key].firstMatch
            #endif
            XCTAssertTrue(control.waitForExistence(timeout: 20), app.debugDescription)
            #if os(tvOS)
                for _ in 0..<12 where !control.hasFocus {
                    let focused = app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch
                    let dy = focused.exists ? control.frame.midY - focused.frame.midY : 100
                    let direction: XCUIRemote.Button
                    if abs(dy) > 30 {
                        direction = dy > 0 ? .down : .up
                    } else {
                        direction = control.frame.midX > focused.frame.midX ? .right : .left
                    }
                    XCUIRemote.shared.press(direction)
                }
                XCTAssertTrue(control.hasFocus, app.debugDescription)
                XCUIRemote.shared.press(.select)
            #elseif os(macOS)
                control.click()
            #else
                control.tap()
            #endif
            #if os(iOS)
                let cards = app.buttons
            #else
                let cards = app.descendants(matching: .any)
            #endif
            let loaded = key == "about" ? app.staticTexts[content].firstMatch : cards[content].firstMatch
            XCTAssertTrue(loaded.waitForExistence(timeout: 25), app.debugDescription)
            #if os(macOS)
                if key == "videos" {
                    // The channel Home frame shows the banner. End the Videos frame below its two complete rows.
                    app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.65))
                        .scroll(byDeltaX: 0, deltaY: -500)
                }
            #endif
            let shot = StoreScreenshot.Shot(language: language, theme: theme, index: 43 + offset, name: "channel-" + key)
            #if os(iOS) || os(macOS)
                if key == "posts" {
                    // The page opens with the second post's link a point under the tab bar (the poll's total under
                    // the Mac window's bottom), and the fixed drags put Subscribe under the navigation bar: lift it
                    // onto whole content instead.
                    #if os(iOS)
                        // Start from the page's top, as a fresh channel page opens: after the earlier tabs it could
                        // keep their scroll, and lifting from there left Subscribe across the navigation bar.
                        for _ in 0..<3 { app.swipeDown(velocity: .fast) }
                    #endif
                    ViewerNavigationFrames.captureLifting(app, test, shot)
                    continue
                }
            #endif
            ViewerNavigationFrames.capture(app, test, shot)
        }
    }

}
