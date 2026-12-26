import XCTest

final class ZZUploadTests: XCTestCase {
    @MainActor
    func testLaunches() {
        continueAfterFailure = true
        let control = ProcessInfo.processInfo.environment["ZZ_MODE"] == "control"
        for round in 0..<(control ? 5 : 10) {
            let app = XCUIApplication()
            app.launchArguments = [
                "-AUNUseFixtures", "YES", "-AUNFixtureSignedIn", "YES", "-AUNLanguage", round.isMultiple(of: 2) ? "en" : "ar",
                "-AUNTheme", "dark", "-AUNStudioSection", "home", "-ApplePersistenceIgnoreState", "YES",
                "-AUNSampleVideos", "1", "-AppleShowScrollBars", "Always", "-ZZWide", round % 4 >= 2 ? "YES" : "NO",
                "-ZZControl", control ? "YES" : "NO",
            ]
            app.launch()
            func find(_ id: String) -> XCUIElement {
                app.descendants(matching: .any).matching(identifier: id).firstMatch
            }
            let upload = find("section-upload")
            XCTAssertTrue(upload.waitForExistence(timeout: 30))
            upload.click()
            if control {
                Thread.sleep(forTimeInterval: 6)
                app.terminate()
                continue
            }
            let choice = find("upload-visibility")
            XCTAssertTrue(choice.waitForExistence(timeout: 60))
            let window = app.windows.firstMatch
            let column = (choice.frame.midX - window.frame.minX) / window.frame.width
            for _ in 0..<20 where !(choice.isHittable && window.frame.insetBy(dx: 0, dy: 60).contains(choice.frame)) {
                window.coordinate(withNormalizedOffset: CGVector(dx: column, dy: 0.5)).scroll(byDeltaX: 0, deltaY: -100)
                Thread.sleep(forTimeInterval: 0.3)
            }
            if round == 0 {
                print("ZZ TREE", choice.debugDescription)
            }
            let shot = XCTAttachment(screenshot: window.screenshot())
            shot.name = "upload-\(round)"
            shot.lifetime = .keepAlways
            add(shot)
            for index in [1, 2, 0, 1, 0, 2] {
                choice.radioButtons.element(boundBy: index).click()
                Thread.sleep(forTimeInterval: 0.5)
            }
            let tags = find("upload-tags")
            if tags.isHittable {
                tags.click()
                tags.typeText("fiqh")
            }
            Thread.sleep(forTimeInterval: 1)
            app.terminate()
        }
    }
}
