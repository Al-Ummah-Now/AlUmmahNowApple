import XCTest

/// `ViewerSubscriptionFlow` on this device.
final class ViewerSubscriptionTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor
    func testSubscriptionsInEnglish() { ViewerSubscriptionFlow.run("en") }

    @MainActor
    func testSubscriptionsInArabic() { ViewerSubscriptionFlow.run("ar") }
}
