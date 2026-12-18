import XCTest

/// Review frames of own content (`ViewerOwnContentFrames`) on the CI iPhone and iPad: `scripts/ci.sh frames
/// ViewerIOS/ViewerOwnContentFrameTests`, with `AUN_FRAME_THEMES` (for example `dark,light`) in both languages.
final class ViewerOwnContentFrameTests: XCTestCase {
    @MainActor
    func testReviewFrames() throws {
        guard let themes = ProcessInfo.processInfo.environment["AUN_FRAME_THEMES"] else {
            throw XCTSkip("Frames only when AUN_FRAME_THEMES is set.")
        }
        continueAfterFailure = true
        for theme in themes.split(separator: ",").map(String.init) {
            for language in ["en", "ar"] { ViewerOwnContentFrames.record(self, language: language, theme: theme) }
        }
    }
}
