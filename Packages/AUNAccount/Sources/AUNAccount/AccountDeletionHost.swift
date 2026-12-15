import AUNCoreBridge
import Foundation

/// What a fresh sign-in before a deletion came back as.
public enum AccountStepUp: Equatable, Sendable {
    case same
    /// Someone else signed in. `restored`: the first account is active again.
    case other(restored: Bool)
    case cancelled
    case failed
}

/// The session a delete-account dialog works with: Studio's (accounts, channels and uploads) or the viewer's (one
/// account, nothing uploaded). `AccountDeletion` runs the deletion; the host keeps what the device knows of it.
@MainActor public protocol AccountDeletionHost: AnyObject {
    var isSigningIn: Bool { get }
    var isDeletingAccount: Bool { get set }
    var deletion: AccountDeletion { get }
    /// Channels the account owns once known; nil while that is not known yet.
    var ownedChannelCount: Int? { get }
    func openDeletion(of accountID: String?) -> DeletionRecord?
    func refreshDeletions()
    /// The account is gone: show the next one, or signed out, and say so.
    func accountDeleted(_ accountID: String, leftover: Set<DeletionLeftover>, contentErased: Bool) async
    /// A fresh sign-in of the account, bound to its OAuth `state`; it removes nothing.
    func stepUp(for accountID: String) async -> AccountStepUp
    /// Shows a message outside the dialog, by L10n key.
    func tell(_ key: String)
}
