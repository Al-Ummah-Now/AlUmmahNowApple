import AUNCoreBridge
import Foundation

/// The account's channels as the website's account menu groups them: the ones it owns, then the ones it has a role on
/// (`groupChannelsByRole` in shared-types).
struct ViewerChannelGroup: Equatable {
    /// An L10n key.
    let title: String
    let channels: [StudioChannel]

    /// Owned: the main one first, then by name. Managed: by role, then by name. An empty group is left out.
    static func groups(_ channels: [StudioChannel]) -> [ViewerChannelGroup] {
        let order: [StudioChannel.Role] = [.owner, .admin, .editor, .moderator]
        func rank(_ channel: StudioChannel) -> Int {
            channel.role == .owner && channel.isMain ? -1 : order.firstIndex(of: channel.role) ?? order.count
        }
        let sorted = channels.sorted {
            rank($0) == rank($1) ? $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending : rank($0) < rank($1)
        }
        return [
            ViewerChannelGroup(title: "viewer.account.yourChannels", channels: sorted.filter { $0.role == .owner }),
            ViewerChannelGroup(title: "viewer.account.managedChannels", channels: sorted.filter { $0.role != .owner }),
        ].filter { !$0.channels.isEmpty }
    }
}
