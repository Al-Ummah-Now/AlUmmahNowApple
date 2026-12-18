import AUNCoreBridge
import Foundation
import Observation

/// The signed-in viewer's `ViewerOwnership`, for every screen with Report and Block: the roots load it after each
/// sign-in and sign-out. Own content (the account's, or any channel it manages) never offers Report or Block.
@MainActor @Observable
public final class ViewerOwnershipStore {
    public static let shared = ViewerOwnershipStore()

    public private(set) var ownership: ViewerOwnership = .none

    public init() {}

    public func set(_ ownership: ViewerOwnership) { self.ownership = ownership }

    /// The account's channels from `core`; signed out, nothing is own.
    public func load(core: CoreBridge, userID: String?) async {
        guard let userID else {
            ownership = .none
            return
        }
        // Own content stays own for the account even when the channel list cannot load.
        ownership = ViewerOwnership(userID: userID, channelIDs: ownership.userID == userID ? ownership.channelIDs : [])
        guard let service = core.subscriptions as? any ViewerAccountMenuServing,
            let ids = try? await service.channelIDs()
        else { return }
        ownership = ViewerOwnership(userID: userID, channelIDs: ids)
    }
}
