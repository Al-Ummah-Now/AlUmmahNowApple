import AUNCoreBridge
import Foundation
import Observation

/// The signed-in viewer's `ViewerOwnership`, for every screen with Report and Block: the roots load it after each
/// sign-in and sign-out. Own content (the account's, or any channel it manages) never offers Report or Block.
@MainActor @Observable
public final class ViewerOwnershipStore {
    public static let shared = ViewerOwnershipStore()

    public private(set) var ownership: ViewerOwnership = .none

    private var loading = false
    private var generation = 0

    public init() {}

    public func set(_ ownership: ViewerOwnership) {
        generation += 1
        self.ownership = ownership
        loading = false
    }

    /// A profile can identify the channel owner directly. A video only identifies its channel and uploader.
    func canSubscribe(to channelID: String?, viewerID: String?, ownerID: String? = nil) -> Bool {
        guard let channelID, !channelID.isEmpty else { return false }
        guard let viewerID else { return true }
        guard ownership.userID == viewerID, !loading else { return false }
        return viewerID != ownerID && !ownership.ownsChannel(channelID)
    }

    /// The account's channels from `core`; signed out, nothing is own.
    public func load(core: CoreBridge, userID: String?) async {
        guard !Task.isCancelled else { return }
        guard let userID else {
            set(.none)
            return
        }
        // Own content stays own for the account even when the channel list cannot load.
        generation += 1
        let request = generation
        if ownership.userID != userID {
            ownership = ViewerOwnership(userID: userID)
            loading = true
        }
        let service = core.subscriptions as? any ViewerAccountMenuServing
        let ids = try? await service?.channelIDs()
        guard generation == request else { return }
        loading = false
        if let ids { ownership = ViewerOwnership(userID: userID, channelIDs: ids) }
    }
}
