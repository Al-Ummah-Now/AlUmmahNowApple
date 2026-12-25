#if os(iOS) || os(macOS)
    import XCTest

    final class ViewerReviewFrames: XCTestCase {
        override func setUpWithError() throws {
            try XCTSkipUnless(StoreScreenshot.reviewShots, "Viewer review frames are captured on request")
            continueAfterFailure = false
        }

        @MainActor
        func testViewerActions() {
            let themes =
                ProcessInfo.processInfo.environment["AUN_SCREENSHOT_THEMES"] == nil
                ? ["dark", "light"] : StoreScreenshot.themes
            for language in StoreScreenshot.languages {
                for theme in themes {
                    record(language: language, theme: theme)
                }
            }
        }

        @MainActor
        private func record(language: String, theme: String) {
            let app = launch(language: language, theme: theme, signedIn: true)
            defer { app.terminate() }
            let watch = Capture(app: app, test: self, language: language, theme: theme)
            watch.openWatch()
            watch.press("watch-subscribe")
            watch.waitFor("watch-bell")
            recordWatch(watch)
            recordLibrary(watch)
            app.terminate()

            let guest = launch(language: language, theme: theme, signedIn: false)
            defer { guest.terminate() }
            let guestCapture = Capture(app: guest, test: self, language: language, theme: theme)
            guestCapture.openWatch()
            guestCapture.save(9, "guest")

            #if os(iOS)
                guest.terminate()
                recordSettings(language: language, theme: theme)
            #endif
        }

        #if os(iOS)
            /// The settings panel, over Home's pictures.
            @MainActor
            private func recordSettings(language: String, theme: String) {
                let app = StoreScreenshot.launch(language, theme, extra: ["-AUNFixtureSignedIn", "YES"])
                defer { app.terminate() }
                let home = Capture(app: app, test: self, language: language, theme: theme)
                home.press("settings-menu")
                home.waitFor("settings-terms")
                home.save(12, "settings-menu", includesMenu: true)
            }
        #endif

        @MainActor
        private func launch(language: String, theme: String, signedIn: Bool) -> XCUIApplication {
            StoreScreenshot.launch(
                language, theme,
                extra: [
                    "-AUNFixtureSignedIn", signedIn ? "YES" : "NO", "-AUNFixtureAdditionalPlaylist", "YES",
                    "-AUNOpenVideo", "fixture-1", "-AUNWindowWidth", "1280", "-AUNWindowHeight", "800",
                    "-AUNWatchWindowHeight", "800",
                ])
        }

        @MainActor
        private func recordWatch(_ shot: Capture) {
            shot.press("watch-actions-menu")
            shot.waitFor("report-video")
            shot.save(1, "watch", includesMenu: true)
            shot.press("report-video")
            shot.waitFor("report-reason-child_safety")
            shot.save(4, "report")
            shot.dismissSheet("report-done")

            shot.press("watch-bell")
            #if os(iOS)
                shot.waitFor("watch-bell-none")
            #endif
            shot.save(2, "bell", includesMenu: true)
            #if os(macOS)
                shot.app.typeKey(.escape, modifierFlags: [])
            #else
                shot.press("watch-bell-highlights")
            #endif

            shot.press("watch-save")
            shot.waitFor("save-watch-later")
            shot.waitFor("save-playlist-fixture-playlist-friday")
            shot.waitFor("save-playlist-fixture-playlist-ramadan")
            shot.waitFor("save-new-playlist")
            shot.save(3, "save")
            shot.dismissSheet("save-done")
        }

        @MainActor
        private func recordLibrary(_ shot: Capture) {
            #if os(macOS)
                shot.app.typeKey("w", modifierFlags: [.command])
            #else
                shot.back()
            #endif
            shot.openLibrary()
            shot.waitFor("library-history")
            shot.save(5, "library")
            shot.press("library-history")
            shot.waitFor("history-pause")
            shot.waitFor("history-fixture-7")
            shot.save(6, "history")
            shot.press("history-clear")
            shot.waitFor("confirm-action")
            shot.save(8, "clear-history")
            shot.press("confirm-cancel")
            shot.back()
            shot.press("library-playlists")
            shot.press("playlist-fixture-playlist-friday")
            shot.waitFor("playlist-video-fixture-7")
            shot.save(7, "playlist")
            shot.press("playlist-actions")
            #if os(iOS)
                shot.waitFor("playlist-delete")
                shot.save(11, "playlist-menu", includesMenu: true)
            #endif
            shot.press("playlist-edit")
            shot.waitFor("playlist-edit-save")
            shot.save(10, "playlist-edit")
        }
    }

    @MainActor
    private struct Capture {
        let app: XCUIApplication
        let test: XCTestCase
        let language: String
        let theme: String

        func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

        func waitFor(_ id: String) {
            XCTAssertTrue(element(id).waitForExistence(timeout: 15), id)
        }

        func press(_ id: String) {
            waitFor(id)
            #if os(macOS)
                element(id).click()
            #else
                element(id).tap()
            #endif
        }

        func dismissSheet(_ id: String) {
            #if os(macOS)
                app.typeKey(.escape, modifierFlags: [])
                XCTAssertTrue(element(id).waitForNonExistence(timeout: 10), id)
            #else
                press(id)
            #endif
        }

        func back() {
            #if os(macOS)
                press("chevron.backward")
            #else
                // The system back button, by its identifier: on iPad the bar also holds Show Sidebar, which can come first.
                let backButton = app.navigationBars.buttons["BackButton"]
                (backButton.exists ? backButton : app.navigationBars.buttons.element(boundBy: 0)).tap()
            #endif
        }

        /// The library: the sidebar row on the Mac; on iPhone and iPad, "You" in More.
        func openLibrary() {
            #if os(macOS)
                press("library-button")
            #else
                let more = language == "ar" ? "المزيد" : "More"
                let tab = app.tabBars.buttons[more]
                if tab.waitForExistence(timeout: 5) {
                    tab.tap()
                } else {
                    // iPad in portrait hides the split view's sidebar behind the system Show Sidebar button.
                    let sidebar = app.navigationBars.buttons["Show Sidebar"]
                    if !element("section-more").exists, sidebar.exists { sidebar.tap() }
                    press("section-more")
                }
                press("more-library")
            #endif
        }

        func openWatch() {
            #if os(macOS)
                let hero = app.buttons[language == "ar" ? "شاهد الآن" : "Watch now"].firstMatch
                XCTAssertTrue(hero.waitForExistence(timeout: 30))
                hero.click()
            #endif
            waitFor("watch-like")
            #if os(iOS)
                let like = element("watch-like")
                for _ in 0..<3 where !like.isHittable { app.swipeUp(velocity: .slow) }
                XCTAssertTrue(like.isHittable)
            #endif
        }

        func save(_ index: Int, _ name: String, includesMenu: Bool = false) {
            let shot = StoreScreenshot.Shot(language: language, theme: theme, index: index, name: name)
            StoreScreenshot.capture(app, test, shot, windowWithMenu: includesMenu)
        }
    }
#endif
