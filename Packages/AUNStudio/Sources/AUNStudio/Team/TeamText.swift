import AUNCoreBridge
import AUNDesign
import Foundation

/// The team pages' words, as the web writes them (shared-types i18n-channel-roles.ts).
enum TeamText {
    /// A role's name. Channel roles are not site roles, so these always say "Channel admin", "Channel moderator".
    static func role(_ role: StudioChannel.Role, _ l10n: L10n) -> String { l10n("studio.team.role.\(role.rawValue)") }

    static func name(_ member: TeamMember, _ l10n: L10n) -> String {
        if member.isYou { return l10n("studio.team.you") }
        return member.displayName.flatMap { $0.isEmpty ? nil : $0 } ?? role(member.role, l10n)
    }

    /// "You (Yusuf Rahman)" for the person's own row.
    static func fullName(_ member: TeamMember, _ l10n: L10n) -> String {
        let name = name(member, l10n)
        guard member.isYou, let own = member.displayName, !own.isEmpty else { return name }
        return "\(name) (\(DisplayFormat.isolate(own)))"
    }

    static func name(_ invite: TeamInvite, _ l10n: L10n) -> String {
        [invite.inviteeName, invite.inviteeEmail].compactMap(\.self).first { !$0.isEmpty } ?? atStart(l10n("studio.team.someone"))
    }

    /// Our own word for an unnamed person ("someone") where it starts the line; a person's name keeps its spelling.
    static func atStart(_ word: String) -> String { word.prefix(1).uppercased() + word.dropFirst() }

    /// "Yusuf Rahman invited you as Channel admin".
    static func invited(_ invitation: MyChannelInvite, _ l10n: L10n) -> String {
        let key = "studio.invitations.invitedBy"
        let someone = l10n("studio.team.someone")
        let inviter = invitation.invitedBy.displayName.map(DisplayFormat.isolate)
        return l10n(key, inviter ?? (startsWithPerson(key, l10n) ? atStart(someone) : someone), role(invitation.role, l10n))
    }

    private static func startsWithPerson(_ key: String, _ l10n: L10n) -> Bool { l10n(key).hasPrefix("%") }

    /// Whole days left; 0 on the last day and after it.
    static func daysLeft(until date: Date, now: Date = Date()) -> Int {
        max(0, Int((date.timeIntervalSince(now) / 86_400).rounded(.down)))
    }

    /// "Editor • expires in 11 days".
    static func pending(_ invite: TeamInvite, now: Date = Date(), _ l10n: L10n) -> String {
        let days = daysLeft(until: invite.expiresAt, now: now)
        let role = role(invite.role, l10n)
        guard days > 0 else { return l10n("studio.team.pendingToday", role) }
        return l10n(
            "studio.team.pending.\(DisplayFormat.pluralCategory(days, l10n.language))", role,
            DisplayFormat.number(days, l10n.language))
    }

    static func expires(_ date: Date, now: Date = Date(), _ l10n: L10n) -> String {
        let days = daysLeft(until: date, now: now)
        return days > 0
            ? DisplayFormat.counted(days, "studio.invitations.expires", l10n) : l10n("studio.invitations.expiresToday")
    }

    private enum Part { case actor, target, role, oldRole }

    /// What each action's sentence names, in the order of its placeholders.
    private static let parts: [String: [Part]] = [
        "invite_sent": [.actor, .target, .role], "invite_sent_email": [.actor, .role], "invite_cancelled": [.actor, .target],
        "invite_accepted": [.actor, .role], "invite_declined": [.actor], "invite_expired": [.role],
        "member_added": [.actor, .target, .role], "role_changed": [.actor, .target, .oldRole, .role],
        "member_removed": [.actor, .target], "member_left": [.actor], "member_removed_account_deleted": [.target],
        "transfer_kept_old_owner": [.target], "video_deleted": [.actor], "channel_edited": [.actor],
        "stream_key_rotated": [.target], "comment_removed": [.actor], "post_deleted": [.actor], "short_extracted": [.actor],
        "short_extract_cancelled": [.actor],
    ]
    static var actions: [String] { parts.keys.sorted() }

    /// One activity row in the reader's language. An action this version does not know reads "edited the channel".
    static func activity(_ entry: TeamActivity, _ l10n: L10n) -> String {
        // An invitation by email has no account yet; the log never shows the address.
        var action = entry.action == "invite_sent" && entry.targetUserID == nil ? "invite_sent_email" : entry.action
        if parts[action] == nil { action = "channel_edited" }
        let key = "studio.team.activity.\(action)"
        func person(_ id: String?, _ name: String?, first: Bool) -> String {
            if id != TeamActivity.deletedUser, let name, !name.isEmpty { return DisplayFormat.isolate(name) }
            let word = l10n(id == TeamActivity.deletedUser ? "studio.team.deletedAccount" : "studio.team.someone")
            return first && startsWithPerson(key, l10n) ? atStart(word) : word
        }
        let values = (parts[action] ?? []).enumerated().map { index, part in
            switch part {
            case .actor: person(entry.actorID, entry.actorName, first: index == 0)
            case .target: person(entry.targetUserID, entry.targetName, first: index == 0)
            case .role: entry.newRole.map { role($0, l10n) } ?? ""
            case .oldRole: entry.oldRole.map { role($0, l10n) } ?? ""
            }
        }
        return switch values.count {
        case 1: l10n(key, values[0])
        case 2: l10n(key, values[0], values[1])
        case 3: l10n(key, values[0], values[1], values[2])
        default: l10n(key, values[0], values[1], values[2], values[3])
        }
    }

    /// How an agent made the change; nil for a person's own action.
    static func via(_ via: TeamActivity.Via?, _ l10n: L10n) -> String? {
        guard let via else { return nil }
        if via.agentReported == true, let agent = via.agentName, !agent.isEmpty {
            return l10n("studio.team.viaStudio", DisplayFormat.isolate(agent))
        }
        let client = [via.clientName, via.clientId].compactMap(\.self).first { !$0.isEmpty }
        return client.map { l10n("studio.team.via", DisplayFormat.isolate($0)) }
    }

    /// The server codes the web has its own words for.
    private static let refusals = [
        "person_not_found": "personNotFound", "already_member": "alreadyMember", "cannot_invite_owner": "cannotInviteOwner",
        "member_limit": "memberLimit", "forbidden": "forbidden", "already_invited": "alreadyInvited",
        "pending_limit": "pendingLimit", "rate_limited": "rateLimited", "shared_limit": "sharedLimit",
        "invite_not_found": "inviteNotFound", "invalid_email": "invalidEmail",
    ]

    /// What to say about a failed change: the web's words for the server's code, the app's for being offline, signed
    /// out or refused as an account, and the web's general message for the rest. Nil when it was cancelled.
    static func message(_ error: any Error) -> String? {
        let core = error as? CoreError
        if core == .cancelled || error is CancellationError { return nil }
        if let code = core?.refusal?.code, let known = refusals[code] { return "studio.team.error.\(known)" }
        if core == .forbidden { return "studio.team.error.forbidden" }
        if core == .offline || core == .signInRequired || StudioFailure.accountState(error) != nil {
            return StudioFailure.message(error)?.key
        }
        return "studio.team.error.generic"
    }
}
