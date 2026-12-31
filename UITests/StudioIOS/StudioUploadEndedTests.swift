import XCTest

/// An upload's row says how processing ended, and a finished one opens its editor. The review frames run with
/// `AUN_FRAME_THEMES`.
final class StudioUploadEndedTests: XCTestCase {
    @MainActor func testTheRowSaysHowProcessingEndedAndOpensTheEditor() {
        continueAfterFailure = false
        for (language, says, editor) in [
            (
                "en",
                [
                    "Your video has finished processing.", "Your video could not be processed.", "This video was deleted.",
                    "Uploaded. We’re getting the video ready.",
                ], "Edit"
            ),
            (
                "ar",
                ["اكتملت معالجة مرئيك.", "تعذرت معالجة مرئيك.", "حُذف هذا المرئي.", "اكتمل الرفع. نجهّز المرئي الآن."],
                "تعديل خطبة الجمعة: الصبر"
            ),
        ] {
            let app = XCUIApplication()
            app.launchArguments = [
                "-AUNUseFixtures", "YES", "-AUNFixtureSignedIn", "YES", "-AUNLanguage", language, "-AUNTheme", "dark",
                "-ApplePersistenceIgnoreState", "YES", "-AUNFixtureUploads", "processed",
            ]
            app.launch()
            app.openUpload(language)
            for (index, words) in says.enumerated() {
                let state = app.descendants(matching: .any)["upload-state-\(index)"].firstMatch
                XCTAssertTrue(state.waitForExistence(timeout: 20))
                XCTAssertEqual(unmarked(state.value as? String ?? ""), words)
            }
            XCTAssertFalse(app.buttons["upload-edit-2"].exists, "a deleted video has no editor")
            let edit = app.buttons["upload-edit-0"].firstMatch
            for _ in 0..<8 where !(edit.exists && edit.isHittable) { app.swipeUp(velocity: .slow) }
            XCTAssertTrue(unmarked(edit.label).hasPrefix(editor), edit.label)
            SheetEnd.keep(self, "upload-processed-\(language)-dark")
            edit.tap()
            XCTAssertTrue(app.descendants(matching: .any)["edit-title"].firstMatch.waitForExistence(timeout: 20))
            app.terminate()
        }
    }

    /// Without the marks that keep the direction of a number or a title in Arabic.
    private func unmarked(_ text: String) -> String {
        text.filter { !["\u{061C}", "\u{200E}", "\u{200F}", "\u{2068}", "\u{2069}"].contains($0) }
    }
}
