import AUNCoreBridge
import Foundation

extension StudioSession {
    /// Permissions: only for roles that may see the team, as on the web.
    var showsPermissions: Bool { channel?.can("members.view") == true }
    /// Who may invite the channel, for the roles that edit it.
    var showsCollaborationSettings: Bool { channel?.can("channel.edit") == true && shows(.collaborations) }

    /// Reads the channels again behind the page: a role changed, an invitation was accepted or a channel left. The
    /// current channel stays, with its new role; when it is gone another one opens.
    func refreshChannels() async {
        guard let accountID = account?.id, channelsState == .loaded else { return }
        channelsGeneration += 1
        let generation = channelsGeneration
        do {
            let fetched = try await services.studio.channels(accountID: accountID)
            guard generation == channelsGeneration, account?.id == accountID else { return }
            await show(fetched)
        } catch {
            AUNLog.studio.error("Reading the channels again failed: \(error)")
        }
    }

    /// The channel left this account: it goes from the menu at once, whatever the next read says.
    func didLeave(_ channelID: String) async {
        await show(allChannels.filter { $0.id != channelID })
        await refreshChannels()
    }

    private func show(_ channels: [StudioChannel]) async {
        allChannels = channels
        if let id = channel?.id, let current = channels.first(where: { $0.id == id }) {
            let changedRole = current.role != channel?.role
            channel = current
            if changedRole { await refreshFeatures() }
        } else if let next = preferredChannel() {
            firstChannel = nil
            await select(next)
        } else if channel != nil {
            channel = nil
            await loadChannels()
        }
    }

    /// Leaves a channel from the menu. False when the server refused; the person still has the role then.
    func leave(_ channel: StudioChannel) async -> Bool {
        guard let accountID = account?.id else { return false }
        do {
            try await services.team.removeMember(accountID, channelID: channel.id, accountID: accountID)
        } catch {
            AUNLog.studio.error("Leaving the channel failed: \(error)")
            note(error, forAccount: accountID)
            return false
        }
        if account?.id == accountID { await didLeave(channel.id) }
        return true
    }
}
