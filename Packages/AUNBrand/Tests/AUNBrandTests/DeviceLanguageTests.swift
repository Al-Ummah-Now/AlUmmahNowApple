import Testing

@testable import AUNBrand

/// "Match device": only the device's main language counts.
struct DeviceLanguageTests {
    @Test(arguments: [
        (["en"], false), (["en-GB"], false), (["ar"], true), (["ar-EG"], true), (["ar_SA"], true), (["AR-sa"], true),
        (["fr"], false), (["fr", "ar"], false), (["fr", "ar-SA", "en"], false), (["ar-SA", "en"], true),
        (["en-US", "ar"], false), (["ur"], false), (["arn"], false), ([""], false), ([], false),
    ])
    func theMainLanguageDecides(_ preferred: [String], _ arabic: Bool) {
        #expect(DeviceLanguage.isArabic(preferred) == arabic, "\(preferred)")
    }
}
