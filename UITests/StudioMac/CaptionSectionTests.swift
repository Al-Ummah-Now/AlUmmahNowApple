import XCTest

/// Captions: every version of a language, runs among them, the editor of one, its translation and its transcription.
extension StudioNativeSectionsTests {
    @MainActor
    func testCaptionsInEveryLanguageAndTheme() {
        for language in ["en", "ar"] {
            for theme in ["dark", "light"] {
                let app = launch("captions", language, theme)
                XCTAssertTrue(element(app, "version-ar-4").waitForExistence(timeout: 30))
                XCTAssertTrue(element(app, "version-en-2").exists, "every language has its versions")
                XCTAssertTrue(element(app, "captions-minutes").waitForExistence(timeout: 10))
                keep(app, "captions-\(language)-\(theme)")

                // The newest three, then all of them.
                XCTAssertFalse(element(app, "version-ar-1").exists)
                let all = element(app, "captions-show-all-ar")
                reveal(all, in: app)
                all.click()
                XCTAssertTrue(element(app, "version-ar-1").waitForExistence(timeout: 10))
                reveal(element(app, "version-ar-1"), in: app)
                keep(app, "captions-all-versions-\(language)-\(theme)")

                let create = element(app, "captions-transcribe-server")
                reveal(create, in: app)
                keep(app, "captions-create-\(language)-\(theme)")
                app.terminate()
            }
        }
    }

    /// What a version offers beside Open and Publish, and the translation of one version.
    @MainActor
    func testACaptionVersionsMenuAndTranslation() {
        for language in ["en", "ar"] {
            for theme in ["dark", "light"] {
                let app = launch("captions", language, theme)
                let more = element(app, "version-more-ar-4")
                XCTAssertTrue(more.waitForExistence(timeout: 30))
                reveal(more, in: app)
                more.click()
                // The Mac leaves the items of a menu in the button style out of the app's elements, so the keyboard
                // chooses here: Translate from this comes first, and the form below shows it was that one.
                RunLoop.current.run(until: Date().addingTimeInterval(1))
                keep(app, "captions-menu-\(language)-\(theme)")
                app.typeKey(.downArrow, modifierFlags: [])
                app.typeKey(.return, modifierFlags: [])
                let french = element(app, "translate-into-fr")
                XCTAssertTrue(french.waitForExistence(timeout: 10))
                XCTAssertFalse(element(app, "translate-start").isEnabled, "no language is chosen yet")
                french.click()
                XCTAssertTrue(element(app, "translate-start").isEnabled)
                keep(app, "captions-translate-\(language)-\(theme)")
                element(app, "translate-start").click()
                // It is in the list at once, as a version being made.
                XCTAssertTrue(element(app, "version-fr-1").waitForExistence(timeout: 10))
                app.terminate()
            }
        }
    }

    /// Deleting asks first and can be left; publishing another version puts it in front of viewers instead of the last.
    @MainActor
    func testACaptionVersionIsDeletedAfterAskingAndPublishedAtOnce() {
        for language in ["en", "ar"] {
            for theme in ["dark", "light"] {
                let app = launch("captions", language, theme)
                let more = element(app, "version-more-ar-4")
                XCTAssertTrue(more.waitForExistence(timeout: 30))
                reveal(more, in: app)
                more.click()
                RunLoop.current.run(until: Date().addingTimeInterval(1))
                // Delete is the last item, where the up arrow starts.
                app.typeKey(.upArrow, modifierFlags: [])
                app.typeKey(.return, modifierFlags: [])
                XCTAssertTrue(element(app, "confirm-action").waitForExistence(timeout: 10))
                keep(app, "captions-delete-\(language)-\(theme)")
                element(app, "confirm-cancel").click()
                XCTAssertTrue(element(app, "confirm-action").waitForNonExistence(timeout: 10))

                let publish = element(app, "version-publish-ar-4")
                XCTAssertTrue(publish.exists, "it is still there")
                reveal(publish, in: app)
                publish.click()
                XCTAssertTrue(element(app, "version-unpublish-ar-4").waitForExistence(timeout: 10))
                XCTAssertTrue(element(app, "version-publish-ar-3").exists, "one version of a language at a time")
                keep(app, "captions-published-\(language)-\(theme)")
                app.terminate()
            }
        }
    }

    /// A run in progress and a failed one stand among the finished versions, which stay in use.
    @MainActor
    func testCaptionRunsStandAmongTheVersions() {
        for language in ["en", "ar"] {
            for theme in ["dark", "light"] {
                let app = launch("captions", language, theme, extra: ["-AUNFixtureCaptionRuns", "YES"])
                XCTAssertTrue(element(app, "version-step-ar-5").waitForExistence(timeout: 30))
                XCTAssertTrue(element(app, "version-open-ar-3").exists, "the finished ones stay")
                keep(app, "captions-running-\(language)-\(theme)")
                let retry = element(app, "version-retry-fr-1")
                XCTAssertTrue(retry.exists)
                reveal(retry, in: app)
                keep(app, "captions-failed-\(language)-\(theme)")
                app.terminate()
            }
        }
    }

    /// A server without versions: one draft per language, as before, without errors.
    @MainActor
    func testCaptionDraftsOfAServerWithoutVersions() {
        for language in ["en", "ar"] {
            let app = launch("captions", language, "dark", extra: ["-AUNFixtureCaptionDrafts", "YES"])
            XCTAssertTrue(element(app, "captions-language-ar").waitForExistence(timeout: 30))
            XCTAssertTrue(element(app, "captions-language-en").exists)
            XCTAssertTrue(element(app, "captions-transcribe-server").exists)
            keep(app, "captions-drafts-\(language)-dark")
            app.terminate()
        }
    }

    /// A job waiting for the site's caption budget says only "Waiting to start": people are never told about site limits.
    @MainActor
    func testACaptionJobWaitingForTheSiteOnlyWaitsToStart() {
        for (language, waiting) in [("en", "Waiting to start"), ("ar", "في انتظار البدء")] {
            let app = launch("captions", language, "dark", extra: ["-AUNFixtureCaptionsWaiting", "YES"])
            let start = element(app, "captions-transcribe-server")
            XCTAssertTrue(start.waitForExistence(timeout: 30))
            reveal(start, in: app)
            start.click()
            let cancel = element(app, "job-cancel-fixture-job-1")
            XCTAssertTrue(cancel.waitForExistence(timeout: 10))
            let step = app.staticTexts.matching(
                NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", waiting, waiting)
            ).firstMatch
            XCTAssertTrue(step.waitForExistence(timeout: 10))
            reveal(cancel, in: app)
            keep(app, "captions-waiting-\(language)-dark")
            app.terminate()
        }
    }

    @MainActor
    func testCaptionEditorInArabic() {
        for theme in ["dark", "light"] {
            let app = launch("captions", "ar", theme)
            let edit = element(app, "version-open-ar-3")
            XCTAssertTrue(edit.waitForExistence(timeout: 30))
            reveal(edit, in: app)
            edit.click()
            XCTAssertTrue(element(app, "cue-c1").waitForExistence(timeout: 20))
            element(app, "cue-c2").click()
            element(app, "nudge-start-later").click()
            XCTAssertTrue(element(app, "editor-undo").isEnabled)
            keep(app, "caption-editor-ar-\(theme)")
            app.terminate()
        }
    }

    @MainActor
    func testOnDeviceTranscriptionSheet() {
        for language in ["en", "ar"] {
            let app = launch("captions", language, "dark")
            let device = element(app, "captions-transcribe-device")
            XCTAssertTrue(device.waitForExistence(timeout: 30))
            reveal(device, in: app)
            device.click()
            XCTAssertTrue(element(app, "ondevice-model").waitForExistence(timeout: 10))
            keep(app, "ondevice-\(language)-dark")
            app.terminate()
        }
    }
}
