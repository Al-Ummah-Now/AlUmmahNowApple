import Foundation

/// The community guidelines a viewer accepts before their first comment, reply, post comment or chat message (App Store
/// guideline 1.2). The videos API has no viewer terms yet, so acceptance is kept on the device, per account and
/// version: a new version asks again, and another account on the same device is asked for itself.
public enum ViewerTerms {
    /// Raise it when the guidelines summary changes: everyone is asked again.
    public static let currentVersion = "2026-12-15"
}

/// Where acceptances are kept. `ViewerTermsSyncing` is the hook for the server once it records viewer terms.
public protocol ViewerTermsStoring: Sendable {
    func hasAccepted(accountID: String, version: String) -> Bool
    func accept(accountID: String, version: String)
}

/// Sends an acceptance to the server once the API takes viewer terms; until then nothing is sent.
public protocol ViewerTermsSyncing: Sendable {
    func accepted(accountID: String, version: String) async
}

public struct NoViewerTermsSync: ViewerTermsSyncing {
    public init() {}
    public func accepted(accountID: String, version: String) async {}
}

/// Acceptances in `UserDefaults`, one key per account: `AUNViewerTerms.<account id>` holds the accepted version.
public final class DefaultsViewerTerms: ViewerTermsStoring, @unchecked Sendable {
    private let defaults: UserDefaults
    private let lock = NSLock()

    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    private static func key(_ accountID: String) -> String { "AUNViewerTerms.\(accountID)" }

    public func hasAccepted(accountID: String, version: String) -> Bool {
        lock.withLock { defaults.string(forKey: Self.key(accountID)) == version }
    }

    public func accept(accountID: String, version: String) {
        lock.withLock { defaults.set(version, forKey: Self.key(accountID)) }
    }
}

/// Acceptances for this run only: fixtures, UI tests and previews ask again on every launch.
public final class MemoryViewerTerms: ViewerTermsStoring, @unchecked Sendable {
    private var accepted: [String: String] = [:]
    private let lock = NSLock()

    public init() {}

    public func hasAccepted(accountID: String, version: String) -> Bool {
        lock.withLock { accepted[accountID] == version }
    }

    public func accept(accountID: String, version: String) {
        lock.withLock { accepted[accountID] = version }
    }
}
