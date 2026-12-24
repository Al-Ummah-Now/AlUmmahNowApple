import AUNCoreBridge
import Foundation
import Observation

/// One channel's team page: its people, open invitations and activity. Every change is checked by the server, whose
/// answer is shown beside the control that asked for it.
@MainActor @Observable
final class TeamModel {
    /// The control a message belongs to.
    enum Place: Hashable { case people, member(String), invitation(String), leave, form }

    struct Message: Equatable {
        let key: String
        let isError: Bool
        let place: Place
    }

    enum Load: Equatable { case loading, loaded, failed(String) }

    let channelID: String
    let accountID: String
    private(set) var team: ChannelTeam?
    private(set) var load = Load.loading
    private(set) var message: Message?
    /// The control waiting for the server; one change runs at a time.
    private(set) var busy: Place?

    var invitee = "" {
        didSet {
            // Neither handles nor addresses have spaces; a pasted one often does.
            let clean = invitee.filter { !$0.isWhitespace }
            if clean != invitee { invitee = clean }
        }
    }
    var role = StudioChannel.Role.editor
    private(set) var people: [TeamPerson] = []
    private var picked: String?

    private(set) var activity: [TeamActivity]?
    private(set) var activityLoading = false
    private(set) var activityFailed = false
    private(set) var cursor: String?

    private let service: any ChannelTeamServicing
    /// Roles may have changed, the person's own too: the channels are read again.
    @ObservationIgnored var onChange: () async -> Void = {}
    @ObservationIgnored var onLeft: () async -> Void = {}
    @ObservationIgnored var onError: (any Error) -> Void = { _ in }

    init(channelID: String, accountID: String, service: any ChannelTeamServicing) {
        self.channelID = channelID
        self.accountID = accountID
        self.service = service
    }

    /// What stands in `place`. A message whose row is gone shows above the list instead of nowhere.
    func message(at place: Place) -> Message? {
        guard let message else { return nil }
        let shown: Place =
            switch message.place {
            case .member(let id) where team?.members.contains { $0.userID == id } != true: .people
            case .invitation(let id) where team?.invites.contains { $0.id == id } != true: .people
            default: message.place
            }
        return shown == place ? message : nil
    }

    func refresh() async {
        if team == nil { load = .loading }
        do {
            team = try await service.team(channelID: channelID, accountID: accountID)
            load = .loaded
        } catch {
            guard !Self.isCancelled(error) else { return }
            AUNLog.studio.error("Loading the team failed: \(error)")
            onError(error)
            let forbidden = Self.isForbidden(error)
            // People already shown stay, unless they are no longer this person's to see.
            if forbidden { team = nil }
            if team == nil { load = .failed(forbidden ? "studio.team.noAccess" : "studio.team.error.loadFailed") }
            if forbidden { await onChange() }
        }
    }

    var canInvite: Bool { !TeamInvitee(invitee).isEmpty && busy == nil }

    func invite() async {
        let who = TeamInvitee(invitee)
        guard !who.isEmpty else { return }
        await change(at: .form, saying: "studio.team.invited") {
            team = try await service.invite(who, role: role, channelID: channelID, accountID: accountID)
            invitee = ""
            people = []
        }
    }

    func cancel(_ invite: TeamInvite) async {
        await change(at: .invitation(invite.id), saying: "studio.team.inviteCancelled") {
            team = try await service.cancelInvite(invite.id, channelID: channelID, accountID: accountID)
        }
    }

    func change(_ member: TeamMember, to role: StudioChannel.Role) async {
        guard role != member.role else { return }
        await change(at: .member(member.userID), saying: "studio.team.roleSaved") {
            team = try await service.changeRole(of: member.userID, to: role, channelID: channelID, accountID: accountID)
        }
        if message?.isError == false { await onChange() }
    }

    func remove(_ member: TeamMember) async {
        await change(at: .member(member.userID), saying: "studio.team.removed") {
            try await service.removeMember(member.userID, channelID: channelID, accountID: accountID)
            team?.members.removeAll { $0.userID == member.userID }
        }
        if message?.isError == false { await onChange() }
    }

    func leave() async {
        let me = team?.members.first(where: \.isYou)?.userID ?? accountID
        var left = false
        await change(at: .leave, saying: nil) {
            try await service.removeMember(me, channelID: channelID, accountID: accountID)
            left = true
        }
        if left { await onLeft() }
    }

    private func change(at place: Place, saying success: String?, _ work: () async throws -> Void) async {
        guard busy == nil else { return }
        busy = place
        message = nil
        defer { busy = nil }
        do {
            try await work()
            message = success.map { Message(key: $0, isError: false, place: place) }
        } catch {
            guard let key = TeamText.message(error) else { return }
            AUNLog.studio.error("Changing the team failed: \(error)")
            message = Message(key: key, isError: true, place: place)
            onError(error)
            await catchUp(after: error)
        }
    }

    /// Codes that say the page is out of date: it is read again under the message.
    private func catchUp(after error: any Error) async {
        switch (error as? CoreError)?.refusal?.code {
        case "member_not_found", "invite_not_found", "already_member", "already_invited":
            if let fresh = try? await service.team(channelID: channelID, accountID: accountID) { team = fresh }
        case "forbidden", "channel_not_found": await onChange()
        default: break
        }
    }

    // MARK: Finding people

    /// People are found through their channels, from two characters. An address is typed in full and never looked up.
    func suggest() async {
        let typed = invitee
        guard typed != picked, typed.count >= 2, case .handle(let query) = TeamInvitee(typed), !query.isEmpty else {
            people = []
            return
        }
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return }
        // Suggestions only help: without them the handle can still be typed.
        let found = (try? await service.people(matching: query, accountID: accountID)) ?? []
        guard !Task.isCancelled, typed == invitee else { return }
        people = found.filter { $0.id != channelID }
    }

    func pick(_ person: TeamPerson) {
        invitee = "@\(person.handle)"
        picked = invitee
        people = []
    }

    // MARK: Activity

    func loadActivity(more: Bool = false) async {
        guard !activityLoading else { return }
        activityLoading = true
        activityFailed = false
        defer { activityLoading = false }
        do {
            let from = more ? cursor : nil
            let page = try await service.teamActivity(channelID: channelID, cursor: from, accountID: accountID)
            activity = from == nil ? page.entries : (activity ?? []) + page.entries
            cursor = page.nextCursor
        } catch {
            guard !Self.isCancelled(error) else { return }
            AUNLog.studio.error("Loading the team's activity failed: \(error)")
            activityFailed = true
            onError(error)
        }
    }

    static func isCancelled(_ error: any Error) -> Bool { error is CancellationError || (error as? CoreError) == .cancelled }
    static func isForbidden(_ error: any Error) -> Bool {
        (error as? CoreError) == .forbidden || (error as? CoreError)?.refusal?.code == "forbidden"
    }
}
