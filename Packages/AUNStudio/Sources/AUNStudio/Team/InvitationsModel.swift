import AUNCoreBridge
import Foundation
import Observation

/// The channels that invited the signed-in person. The session keeps one, so the menu can count them.
@MainActor @Observable
final class InvitationsModel {
    struct Message: Equatable {
        let key: String
        let isError: Bool
        /// The invitation the message is about, while it is listed.
        let invitationID: String
        var joined: Joined?
    }
    struct Joined: Equatable {
        let channel: MyChannelInvite.Channel
        let role: StudioChannel.Role
    }

    private(set) var accountID: String?
    private(set) var invitations: [MyChannelInvite]?
    private(set) var failed = false
    private(set) var busy: String?
    private(set) var message: Message?

    var count: Int { invitations?.count ?? 0 }
    var isEmpty: Bool { invitations?.isEmpty ?? true }

    /// The message to show in an invitation's card, or above the list when that card is gone (`nil`).
    func message(for id: String?) -> Message? {
        guard let message else { return nil }
        let listed = invitations?.contains { $0.id == message.invitationID } == true
        return (listed ? message.invitationID : nil) == id ? message : nil
    }

    /// The page opens without the last visit's message.
    func clearMessage() { message = nil }

    func load(_ session: StudioSession) async {
        guard let account = session.account?.id else {
            reset(for: nil)
            return
        }
        if account != accountID { reset(for: account) }
        failed = false
        do {
            let found = try await session.services.team.myInvites(accountID: account)
            guard account == accountID else { return }
            invitations = found
        } catch {
            guard account == accountID, !TeamModel.isCancelled(error) else { return }
            AUNLog.studio.error("Loading the channel invitations failed: \(error)")
            failed = true
        }
    }

    private func reset(for account: String?) {
        accountID = account
        invitations = nil
        failed = false
        busy = nil
        message = nil
    }

    func answer(_ invitation: MyChannelInvite, accept: Bool, in session: StudioSession) async {
        guard busy == nil, let account = accountID, session.account?.id == account else { return }
        busy = invitation.id
        message = nil
        do {
            let service = session.services.team
            var joined: Joined?
            if accept {
                joined = Joined(
                    channel: invitation.channel, role: try await service.acceptInvite(invitation.id, accountID: account))
            } else {
                try await service.declineInvite(invitation.id, accountID: account)
            }
            guard account == accountID else { return }
            invitations?.removeAll { $0.id == invitation.id }
            message = Message(
                key: accept ? "studio.invitations.accepted" : "studio.invitations.declined", isError: false,
                invitationID: invitation.id, joined: joined)
            busy = nil
            if accept { await session.refreshChannels() }
        } catch {
            guard account == accountID else { return }
            busy = nil
            guard let key = TeamText.message(error) else { return }
            AUNLog.studio.error("Answering a channel invitation failed: \(error)")
            message = Message(key: key, isError: true, invitationID: invitation.id)
            session.note(error, forAccount: account)
            // A closed or expired invitation leaves the list.
            await load(session)
        }
    }
}
