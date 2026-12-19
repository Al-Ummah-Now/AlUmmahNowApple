import Foundation

/// How far the Upload page has paused the pipeline that feeds uploads (the same control on the web and the desktop).
public enum UploadHold: String, Hashable, Sendable {
    /// Everything runs.
    case off
    /// "Pause new uploads": what runs finishes; no upload and no encode begins.
    case newWork
    /// "Pause everything now": what runs stops too (uploads where they are, encodes to begin again).
    case everything

    static func key(for accountID: String) -> String { "AUNStudioUploadHold.\(accountID)" }

    static func saved(for accountID: String, in defaults: UserDefaults) -> UploadHold {
        defaults.string(forKey: key(for: accountID)).flatMap(UploadHold.init(rawValue:)) ?? .off
    }

    func save(for accountID: String, in defaults: UserDefaults) {
        if self == .off {
            defaults.removeObject(forKey: Self.key(for: accountID))
        } else {
            defaults.set(rawValue, forKey: Self.key(for: accountID))
        }
    }
}
