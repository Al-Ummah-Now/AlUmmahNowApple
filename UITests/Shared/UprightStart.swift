#if os(iOS)
    import XCTest

    /// Every UI test starts with the device upright. A test that is stopped with the device on its side (out of time, a crash)
    /// never turns it back, and all tests after it ran in landscape: two of them failed on their portrait layout
    /// (2026-12-29, run 52617087404). The test bundle's principal class, made once when the bundle loads.
    final class UprightStart: NSObject, XCTestObservation {
        override init() {
            super.init()
            XCTestObservationCenter.shared.addTestObserver(self)
        }

        func testCaseWillStart(_ testCase: XCTestCase) {
            MainActor.assumeIsolated { XCUIDevice.shared.orientation = .portrait }
        }
    }
#endif
