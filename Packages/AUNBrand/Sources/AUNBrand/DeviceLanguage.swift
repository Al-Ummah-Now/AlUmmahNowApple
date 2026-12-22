import Foundation

/// The one rule for "Match device" (owner, 2026-12-22): the device's main language decides. Arabic, any region, gives
/// Arabic; everything else gives English, even when Arabic comes second in the device's list. It sits in this package
/// because the App Clip links nothing else of ours; the apps read it through `AppLanguage`.
public enum DeviceLanguage {
    /// `preferred`: the device's languages, the main one first (`Locale.preferredLanguages`).
    public static func isArabic(_ preferred: [String] = Locale.preferredLanguages) -> Bool {
        preferred.first?.split(whereSeparator: { $0 == "-" || $0 == "_" }).first?.lowercased() == "ar"
    }
}
