import Foundation

/// Who "own" content belongs to for the signed-in viewer: the account and every channel it owns or helps run
/// (`GET /api/channels/access`), whichever identity it acts as now. Own content never offers Report or Block, as on
/// the website; Edit stays with the writer, the only one the server lets edit.
public struct ViewerOwnership: Hashable, Sendable {
    public var userID: String?
    public var channelIDs: Set<String>

    public init(userID: String?, channelIDs: Set<String> = []) {
        self.userID = userID
        self.channelIDs = channelIDs
    }

    public static let none = ViewerOwnership(userID: nil)

    /// Written by the account (as itself or as any channel), or by a channel it manages, whoever on it wrote it.
    public func wrote(userID author: String?, channelID: String? = nil) -> Bool {
        guard let userID, !userID.isEmpty else { return false }
        if let author, author == userID { return true }
        return ownsChannel(channelID)
    }

    /// A channel the account owns or helps run.
    public func ownsChannel(_ channelID: String?) -> Bool {
        guard userID?.isEmpty == false, let id = channelID?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty
        else { return false }
        return channelIDs.contains(id)
    }
}
