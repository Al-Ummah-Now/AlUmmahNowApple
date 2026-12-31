import XCTest

/// Studio for Mac sections added for desktop Studio (E19): each opens on fixtures in English and Arabic, dark and light,
/// and keeps a window screenshot for review.
final class StudioNativeSectionsTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        // Dismiss stray macOS system crash alerts (e.g. simulator daemons via UserNotificationCenter) if one ever
        // appears over the window.
        addUIInterruptionMonitor(withDescription: "System alert") { alert in
            MainActor.assumeIsolated {
                for label in ["Ignore", "OK", "Close"] {
                    let button = alert.buttons[label]
                    if button.exists {
                        button.click()
                        return true
                    }
                }
                return false
            }
        }
    }

    @MainActor
    func launch(_ section: String, _ language: String, _ theme: String, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments =
            [
                "-AUNUseFixtures", "YES", "-AUNFixtureSignedIn", "YES", "-AUNLanguage", language, "-AUNTheme", theme,
                "-AUNStudioSection", section, "-ApplePersistenceIgnoreState", "YES",
            ] + extra
        app.launch()
        return app
    }

    @MainActor
    func keep(_ app: XCUIApplication, _ name: String) {
        // Where the runner may not capture the screen, the fixture app saves its own windows (⌃⌥⌘S).
        if ProcessInfo.processInfo.environment["AUN_LOCAL_SNAPSHOTS"] != nil {
            app.typeKey("s", modifierFlags: [.control, .option, .command])
            Thread.sleep(forTimeInterval: 1.5)
            return
        }
        let shot = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// A Dashboard tile opens the videos it counts, a failed one says why, and a tile at 0 opens its empty list.
    @MainActor
    func testDashboardTilesOpenTheirVideos() {
        for (language, count, zero, empty) in [
            ("en", "3", "0", "No failed uploads."), ("ar", "٣", "٠", "لا توجد عمليات رفع فاشلة."),
        ] {
            let app = launch("home", language, "dark", extra: ["-AUNFixtureFailedUploads", "YES"])
            let tile = app.buttons["dashboard-count-failed"].firstMatch
            XCTAssertTrue(tile.waitForExistence(timeout: 30))
            XCTAssertEqual(tile.value as? String, count)
            keep(app, "mac_\(language)_dark_tiles_01_dashboard")
            tile.click()
            XCTAssertTrue(app.buttons["retry-fixture-failed-seerah"].firstMatch.waitForExistence(timeout: 20))
            XCTAssertTrue(element(app, "failure-reason-fixture-failed-khutbah").exists)
            XCTAssertFalse(element(app, "content-card-fixture-content-1").exists, "only failed videos")
            keep(app, "mac_\(language)_dark_tiles_02_failed-list")
            app.terminate()

            let none = launch("home", language, "dark")
            let quiet = none.buttons["dashboard-count-failed"].firstMatch
            XCTAssertTrue(quiet.waitForExistence(timeout: 30))
            XCTAssertEqual(quiet.value as? String, zero)
            quiet.click()
            XCTAssertTrue(
                none.staticTexts.matching(NSPredicate(format: "label == %@ OR value == %@", empty, empty)).firstMatch
                    .waitForExistence(timeout: 20))
            keep(none, "mac_\(language)_dark_tiles_03_failed-empty")
            none.terminate()
        }
    }

    /// Scrolls the form until `target` is on screen; the CI runner's window is shorter than a desktop one. The
    /// scroll lands in the middle of the window, in the target's column, so the sidebar list is never the one moved.
    @MainActor
    func reveal(_ target: XCUIElement, in app: XCUIApplication) {
        let window = app.windows.firstMatch
        let frame = window.frame
        guard frame.width > 0, frame.height > 0 else { return }
        let column = (target.frame.midX - frame.minX) / frame.width
        let point = window.coordinate(withNormalizedOffset: CGVector(dx: column, dy: 0.5))
        // Hittable alone is true for a button that only peeks in at the bottom, so ask for all of it.
        let visible = frame.insetBy(dx: 0, dy: 8)
        for delta in Array(repeating: -200.0, count: 8) + Array(repeating: 200.0, count: 16)
        where !(target.isHittable && visible.contains(target.frame)) {
            // In the log, so a target that is on screen but never accepted says which edge it is past.
            XCTContext.runActivity(
                named: "reveal: \(target.identifier) at \(target.frame), hittable \(target.isHittable), room \(visible)"
            ) { _ in }
            point.scroll(byDeltaX: 0, deltaY: delta)
            Thread.sleep(forTimeInterval: 0.3)
        }
    }

    @MainActor
    func testDeepAnalyticsInEveryLanguageAndTheme() {
        for language in ["en", "ar"] {
            for theme in ["dark", "light"] {
                let app = launch("analytics", language, theme)
                XCTAssertTrue(element(app, "analytics-all-time").waitForExistence(timeout: 30))
                XCTAssertTrue(element(app, "analytics-export").exists)
                keep(app, "analytics-\(language)-\(theme)")
                let top = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'top-'")).firstMatch
                if top.waitForExistence(timeout: 10) {
                    top.click()
                    XCTAssertTrue(element(app, "video-retention").waitForExistence(timeout: 20))
                    keep(app, "video-analytics-\(language)-\(theme)")
                }
                app.terminate()
            }
        }
    }

    @MainActor
    func testInstitutionSectionsInEveryLanguageAndTheme() {
        for language in ["en", "ar"] {
            for theme in ["dark", "light"] {
                let channels = launch("channels", language, theme)
                XCTAssertTrue(element(channels, "channels-current-fixture-channel").waitForExistence(timeout: 30))
                XCTAssertTrue(element(channels, "channels-switch-fixture-channel-2").exists)
                keep(channels, "channels-\(language)-\(theme)")
                channels.terminate()

                let brand = launch("brand", language, theme)
                XCTAssertTrue(element(brand, "brand-preview").waitForExistence(timeout: 30))
                let save = element(brand, "brand-save")
                XCTAssertTrue(save.exists)
                keep(brand, "brand-\(language)-\(theme)")
                // Save ends the page: whole and in reach before any scroll, and below the last field and the preview
                // once the page is scrolled to its end.
                let window = brand.windows.firstMatch
                XCTAssertTrue(save.isHittable)
                XCTAssertTrue(window.frame.contains(save.frame), "\(save.frame) in \(window.frame)")
                let beforeScroll = save.frame
                window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).scroll(byDeltaX: 0, deltaY: -2000)
                Thread.sleep(forTimeInterval: 0.5)
                XCTAssertEqual(save.frame, beforeScroll)
                XCTAssertTrue(element(brand, "brand-watermark").isHittable)
                XCTAssertGreaterThan(save.frame.minY, element(brand, "brand-watermark").frame.maxY)
                XCTAssertGreaterThan(save.frame.minY, element(brand, "brand-preview").frame.maxY)
                keep(brand, "brand-end-\(language)-\(theme)")
                brand.terminate()

                let assets = launch("assets", language, theme)
                XCTAssertTrue(element(assets, "asset-a1b2c3d4e5f60001").waitForExistence(timeout: 30))
                XCTAssertTrue(element(assets, "assets-usage").exists)
                keep(assets, "assets-\(language)-\(theme)")
                assets.terminate()
            }
        }
    }

    @MainActor
    func testTeamMemberSeesTheBrandKitReadOnly() {
        let app = launch("channels", "ar", "dark")
        let switchTo = element(app, "channels-switch-fixture-channel-2")
        XCTAssertTrue(switchTo.waitForExistence(timeout: 30))
        switchTo.click()
        XCTAssertTrue(element(app, "channels-current-fixture-channel-2").waitForExistence(timeout: 10))
        element(app, "section-brand").click()
        XCTAssertTrue(element(app, "brand-read-only").waitForExistence(timeout: 20))
        XCTAssertFalse(element(app, "brand-save").exists)
        keep(app, "brand-team-ar-dark")
        app.terminate()
    }

    /// The editor timeline (19.5) on fixtures: three sample clips, the first cut in two by Core.
    @MainActor
    func testEditorInEveryLanguageAndTheme() {
        for language in ["en", "ar"] {
            for theme in ["dark", "light"] {
                let app = launch("editor", language, theme)
                XCTAssertTrue(element(app, "clip-3").waitForExistence(timeout: 60))
                XCTAssertTrue(element(app, "editor-inspector").exists)
                keep(app, "editor-\(language)-\(theme)")
                app.terminate()
            }
        }
    }

    /// Every edit goes through Core and can be undone: split, undo, redo, join and delete from the edit bar.
    @MainActor
    func testEditorEditsAndUndoInArabic() {
        let app = launch("editor", "ar", "dark")
        XCTAssertTrue(element(app, "clip-3").waitForExistence(timeout: 60))
        element(app, "clip-0").click()
        element(app, "editor-join").click()
        XCTAssertTrue(element(app, "clip-2").waitForExistence(timeout: 10))
        XCTAssertFalse(element(app, "clip-3").exists)
        element(app, "editor-undo").click()
        XCTAssertTrue(element(app, "clip-3").waitForExistence(timeout: 10))
        element(app, "editor-redo").click()
        XCTAssertTrue(element(app, "clip-3").waitForNonExistence(timeout: 10))
        element(app, "clip-1").click()
        element(app, "editor-later").click()
        XCTAssertTrue(element(app, "editor-problem").waitForExistence(timeout: 10))
        keep(app, "editor-refused-ar-dark")
        element(app, "editor-delete").click()
        XCTAssertTrue(element(app, "clip-1").waitForExistence(timeout: 10))
        XCTAssertFalse(element(app, "clip-2").exists)
        app.terminate()
    }

    /// Titles and lower thirds (19.5 + 19.9): the fixture project has a title and the brand kit's lower third under the
    /// playhead; selecting the lower third shows its text, place, timing and kit style.
    @MainActor
    func testEditorTitlesInEveryLanguageAndTheme() {
        for language in ["en", "ar"] {
            for theme in ["dark", "light"] {
                let app = launch("editor", language, theme)
                let lowerThird = element(app, "title-1")
                XCTAssertTrue(lowerThird.waitForExistence(timeout: 60))
                XCTAssertTrue(element(app, "title-0").exists)
                XCTAssertTrue(lowerThird.wait(for: \.isHittable, toEqual: true, timeout: 10))
                lowerThird.click()
                XCTAssertTrue(lowerThird.wait(for: \.isSelected, toEqual: true, timeout: 10))
                XCTAssertTrue(element(app, "title-edit-text").waitForExistence(timeout: 10))
                XCTAssertTrue(element(app, "title-kind").exists)
                Thread.sleep(forTimeInterval: 0.5)
                keep(app, "editor-titles-\(language)-\(theme)")
                app.terminate()
            }
        }
    }

    @MainActor
    func testDraggingLowerThirdChangesItsStart() {
        let app = launch("editor", "en", "dark")
        let title = app.buttons["title-1"]
        XCTAssertTrue(title.waitForExistence(timeout: 60))
        let original = title.label
        XCTAssertTrue(original.contains("0:07.0"), original)
        XCTAssertTrue(title.wait(for: \.isHittable, toEqual: true, timeout: 10))
        let center = title.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        // At the fixture zoom, a 96-point drag moves the start from 7 to 9 seconds.
        center.click(forDuration: 0.2, thenDragTo: center.withOffset(CGVector(dx: 96, dy: 0)))
        let moved = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "0:09.0"), object: title)
        XCTAssertEqual(XCTWaiter.wait(for: [moved], timeout: 10), .completed, title.label)
        app.buttons["editor-undo"].click()
        XCTAssertTrue(title.wait(for: \.label, toEqual: original, timeout: 10), title.label)
        app.terminate()
    }

    /// Adding a lower third opens its text; saving, undo and redo go through Core, and delete removes only the title.
    @MainActor
    func testEditorTitleEditsAndUndoInArabic() {
        let app = launch("editor", "ar", "dark")
        XCTAssertTrue(element(app, "title-1").waitForExistence(timeout: 60))
        // The playhead starts on the lower third, where a new title has no room: move it to 12.5 s (48 pt a second).
        let add = element(app, "editor-add-lower-third")
        XCTAssertFalse(add.isEnabled)
        element(app, "editor-ruler").coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).withOffset(
            CGVector(dx: 600, dy: 0)
        ).click()
        XCTAssertTrue(add.isEnabled)
        add.click()
        let english = element(app, "title-text-en")
        XCTAssertTrue(english.waitForExistence(timeout: 10))
        keep(app, "editor-title-text-ar-dark")
        english.click()
        english.typeKey("a", modifierFlags: .command)
        english.typeText("Second line")
        element(app, "title-save").click()
        XCTAssertTrue(element(app, "title-2").waitForExistence(timeout: 10))
        XCTAssertTrue(english.waitForNonExistence(timeout: 10))
        element(app, "editor-undo").click()
        element(app, "editor-undo").click()
        XCTAssertTrue(element(app, "title-2").waitForNonExistence(timeout: 10))
        element(app, "editor-redo").click()
        XCTAssertTrue(element(app, "title-2").waitForExistence(timeout: 10))
        element(app, "title-0").click()
        element(app, "editor-delete").click()
        XCTAssertTrue(element(app, "title-2").waitForNonExistence(timeout: 10))
        XCTAssertTrue(element(app, "clip-3").exists)
        app.terminate()
    }

    /// Cancel closes a title that was not changed at once, and asks before it throws an edit away. Escape keeps the edit.
    @MainActor
    func testATitlesCancelAsksBeforeAnEditIsLost() {
        for (language, title, discard) in [
            ("en", "Discard changes?", "Discard"), ("ar", "تجاهل التغييرات؟", "تجاهل"),
        ] {
            let app = launch("editor", language, "dark")
            XCTAssertTrue(element(app, "title-1").waitForExistence(timeout: 60))
            let add = element(app, "editor-add-lower-third")
            element(app, "editor-ruler").coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).withOffset(
                CGVector(dx: 600, dy: 0)
            ).click()
            XCTAssertTrue(add.wait(for: \.isEnabled, toEqual: true, timeout: 10))
            add.click()
            let english = element(app, "title-text-en")
            XCTAssertTrue(english.waitForExistence(timeout: 10))
            english.click()
            english.typeKey("a", modifierFlags: .command)
            english.typeText("Second line")
            element(app, "title-cancel").click()
            let question = app.staticTexts[title].firstMatch
            XCTAssertTrue(question.waitForExistence(timeout: 10))
            keep(app, "discard-title-\(language)-dark")
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(question.waitForNonExistence(timeout: 10))
            XCTAssertEqual(english.value as? String, "Second line")
            element(app, "title-cancel").click()
            XCTAssertTrue(question.waitForExistence(timeout: 10))
            // Not the same button on the Touch Bar, which cannot be clicked.
            app.sheets.buttons[discard].firstMatch.click()
            XCTAssertTrue(english.waitForNonExistence(timeout: 10))
            app.terminate()
        }
    }

    /// Pre-encode renditions (19.3) is offered at upload, off by default, and shows its state per file.
    @MainActor
    func testPreEncodeAtUploadInEveryLanguageAndTheme() {
        for language in ["en", "ar"] {
            for theme in ["dark", "light"] {
                let app = launch("home", language, theme, extra: ["-AUNSampleVideos", "1"])
                let upload = element(app, "section-upload")
                XCTAssertTrue(upload.waitForExistence(timeout: 30))
                upload.click()
                let toggle = element(app, "upload-preencode")
                XCTAssertTrue(toggle.waitForExistence(timeout: 60))
                XCTAssertEqual(toggle.value as? Int, 0)
                reveal(toggle, in: app)
                toggle.click()
                let switchedOn = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 1"), object: toggle)
                XCTAssertEqual(XCTWaiter().wait(for: [switchedOn], timeout: 10), .completed)
                Thread.sleep(forTimeInterval: 0.5)
                keep(app, "preencode-form-\(language)-\(theme)")
                let send = element(app, "upload-send")
                reveal(send, in: app)
                send.click()
                XCTAssertTrue(element(app, "upload-preencode-0").waitForExistence(timeout: 60))
                keep(app, "preencode-queue-\(language)-\(theme)")
                app.terminate()
            }
        }
    }

    /// Pause new uploads and Pause everything now (the same controls as web and desktop Studio): the queue with uploads
    /// sending and their encodes running, then after each control, in every language and theme.
    @MainActor
    func testUploadQueuePauseInEveryLanguageAndTheme() {
        for language in ["en", "ar"] {
            for theme in ["dark", "light"] {
                let app = launch(
                    "home", language, theme,
                    extra: [
                        "-AUNSampleVideos", "4", "-AUNFixtureStalledUploads", "YES", "-AUNFixturePreEncodeStallAt", "0.4",
                    ])
                let upload = element(app, "section-upload")
                XCTAssertTrue(upload.waitForExistence(timeout: 30))
                upload.click()
                let toggle = element(app, "upload-preencode")
                XCTAssertTrue(toggle.waitForExistence(timeout: 60))
                reveal(toggle, in: app)
                toggle.click()
                let send = element(app, "upload-send")
                reveal(send, in: app)
                send.click()
                // Two uploads sending with their encodes running, two waiting
                XCTAssertTrue(element(app, "upload-preencode-1").waitForExistence(timeout: 60))
                let pauseNew = element(app, "upload-pause-new")
                XCTAssertTrue(pauseNew.waitForExistence(timeout: 30))
                reveal(pauseNew, in: app)
                Thread.sleep(forTimeInterval: 1)
                keep(app, "upload-queue-running-\(language)-\(theme)")

                pauseNew.click()
                let note = element(app, "upload-hold-note")
                XCTAssertTrue(note.waitForExistence(timeout: 10))
                XCTAssertTrue(element(app, "upload-resume-all").exists)
                reveal(element(app, "upload-pause-all"), in: app)
                Thread.sleep(forTimeInterval: 1)
                keep(app, "upload-paused-new-\(language)-\(theme)")

                element(app, "upload-pause-all").click()
                let gone = XCTNSPredicateExpectation(
                    predicate: NSPredicate(format: "exists == false"), object: element(app, "upload-pause-all"))
                XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: 10), .completed)
                reveal(element(app, "upload-resume-all"), in: app)
                Thread.sleep(forTimeInterval: 1)
                keep(app, "upload-paused-all-\(language)-\(theme)")
                app.terminate()
            }
        }
    }
}
