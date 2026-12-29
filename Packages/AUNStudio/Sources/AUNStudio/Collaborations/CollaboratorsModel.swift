import AUNCoreBridge
import AUNDesign
import Foundation
import Observation

/// One channel in the Collaborators field.
struct CollaboratorRow: Identifiable, Hashable {
    /// `new` and `refused` exist only in the form.
    enum State: String, CaseIterable {
        case new, waiting, accepted, declined, expired, withdrawn, refused

        /// The states a saved list shows; a removed or cancelled channel is no longer on the video.
        init?(_ state: CollaborationState) {
            switch state {
            case .waiting: self = .waiting
            case .accepted: self = .accepted
            case .declined: self = .declined
            case .expired: self = .expired
            case .withdrawn: self = .withdrawn
            case .cancelled, .removed: return nil
            }
        }

        /// Takes one of the video's places, and goes back to the server with a save.
        var holdsPlace: Bool { self == .new || self == .waiting || self == .accepted }
        var canInviteAgain: Bool { self == .declined || self == .expired || self == .withdrawn }
    }

    var channel: CollaborationChannel
    var state: State = .new
    var analytics = false
    /// Waiting only.
    var link: URL?

    var id: String { channel.id }
}

/// The Collaborators field of one video, one recording or an upload form. It is saved with the page's own Save.
@MainActor @Observable
final class CollaboratorsModel {
    enum Phase { case loading, ready, failed, hidden }
    enum Search: Equatable {
        case idle, searching, failed
        case found([CollaborationChannel])
    }
    enum Saved: Equatable { case done, someRefused, failed(String) }

    /// How many a video can have, until the server says otherwise.
    static let usualLimit = 10
    static let searchLength = 2

    private(set) var phase: Phase
    private(set) var rows: [CollaboratorRow]
    private(set) var limit = usualLimit
    private(set) var search = Search.idle
    /// What a save or a copied link did, as an L10n key.
    var notice: (key: String, isError: Bool)?
    /// Counts the saves that need another look, so that the page brings the field into view with its message.
    private(set) var problems = 0
    var query = ""

    /// Nil on the upload form, where the video does not exist yet.
    private let item: CreditedItem?
    private let channelID: String
    private let accountID: String?
    private let service: any CollaborationsServicing
    private var saved: [CollaboratorChange]
    private var revision = ""

    init(
        item: CreditedItem?, channelID: String, accountID: String?, service: any CollaborationsServicing,
        drafts: [UploadCollaborator] = []
    ) {
        self.item = item
        self.channelID = channelID
        self.accountID = accountID
        self.service = service
        phase = item == nil ? .ready : .loading
        rows = drafts.map { CollaboratorRow(channel: $0.channel, analytics: $0.analytics) }
        saved = []
    }

    // MARK: Reading

    func load() async {
        guard let item else { return }
        if phase != .ready { phase = .loading }
        do {
            take(try await service.collaborators(of: item, accountID: accountID))
        } catch is CancellationError {
            return
        } catch {
            if (error as? CoreError)?.hidesEntryPoint == true {
                phase = .hidden
            } else if phase != .ready {
                phase = .failed
            }
        }
    }

    private func take(_ list: CollaboratorList) {
        let refused = Set((list.refused ?? []).map(\.channelId))
        // A refused channel is not in the saved list: it keeps its place in the form, marked.
        let marked = rows.enumerated().filter { refused.contains($0.element.id) }
        rows = list.collaborators.compactMap { entry in
            guard let state = CollaboratorRow.State(entry.state), !refused.contains(entry.channel.id) else { return nil }
            return CollaboratorRow(channel: entry.channel, state: state, analytics: entry.analytics, link: entry.link)
        }
        for (index, row) in marked {
            var row = row
            (row.state, row.link) = (.refused, nil)
            rows.insert(row, at: min(index, rows.count))
        }
        limit = list.limit
        revision = list.revision
        saved = changes
        phase = .ready
    }

    // MARK: Editing

    /// What a save sends: the whole list in order. A closed row nobody invited again is left out.
    var changes: [CollaboratorChange] {
        rows.filter(\.state.holdsPlace).map { CollaboratorChange(channelId: $0.id, analytics: $0.analytics) }
    }
    var hasChanges: Bool { phase == .ready && changes != saved }
    var used: Int { rows.count { $0.state.holdsPlace } }
    var isFull: Bool { used >= limit }

    /// What an upload keeps until its video exists.
    var drafts: [UploadCollaborator] {
        rows.filter(\.state.holdsPlace).map { UploadCollaborator(channel: $0.channel, analytics: $0.analytics) }
    }

    /// The upload form was emptied or filled from elsewhere.
    func replace(with drafts: [UploadCollaborator]) {
        guard item == nil, drafts != self.drafts else { return }
        rows = drafts.map { CollaboratorRow(channel: $0.channel, analytics: $0.analytics) }
    }

    func add(_ channel: CollaborationChannel) {
        guard !isFull, channel.id != channelID, !rows.contains(where: { $0.id == channel.id }) else { return }
        rows.append(CollaboratorRow(channel: channel))
        query = ""
        search = .idle
        notice = nil
    }

    func remove(_ id: String) { rows.removeAll { $0.id == id } }

    func inviteAgain(_ id: String) {
        guard !isFull else { return }
        change(id) { ($0.state, $0.link) = (.new, nil) }
    }

    func setAnalytics(_ on: Bool, for id: String) { change(id) { $0.analytics = on } }

    private func change(_ id: String, _ edit: (inout CollaboratorRow) -> Void) {
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
        edit(&rows[index])
    }

    func move(_ id: String, by step: Int) {
        guard let index = rows.firstIndex(where: { $0.id == id }), rows.indices.contains(index + step) else { return }
        rows.insert(rows.remove(at: index), at: index + step)
    }

    /// Puts the dragged row where the row it was dropped on is. Anything else dropped here is ignored.
    @discardableResult
    func move(_ id: String, onto target: String) -> Bool {
        guard id != target, let from = rows.firstIndex(where: { $0.id == id }),
            let to = rows.firstIndex(where: { $0.id == target })
        else { return false }
        rows.insert(rows.remove(at: from), at: to)
        return true
    }

    // MARK: Searching

    /// Call again whenever the text changes; the call before it is cancelled.
    func find() async {
        let text = query.trimmingCharacters(in: CharacterSet(charactersIn: "@").union(.whitespacesAndNewlines))
        guard text.count >= Self.searchLength else {
            search = .idle
            return
        }
        if case .found = search {} else { search = .searching }
        do {
            try await Task.sleep(for: .milliseconds(300))
            let found = try await service.channelsToInvite(matching: text, accountID: accountID)
            try Task.checkCancellation()
            search = .found(found.filter { $0.id != channelID })
        } catch {
            guard !Task.isCancelled, !(error is CancellationError) else { return }
            search = .failed
        }
    }

    func isAdded(_ channel: CollaborationChannel) -> Bool { rows.contains { $0.id == channel.id } }

    // MARK: Saving

    func save() async -> Saved {
        guard let item, hasChanges else { return .done }
        notice = nil
        do {
            let answer = try await service.saveCollaborators(changes, revision: revision, of: item, accountID: accountID)
            take(answer)
            guard answer.refused?.isEmpty == false else { return .done }
            notice = ("studio.collab.notInvited", true)
            problems += 1
            return .someRefused
        } catch {
            let key = Self.message(error)
            notice = (key, true)
            problems += 1
            // Somebody saved another list meanwhile: that one is shown, so nothing of theirs is lost.
            if (error as? CoreError)?.refusal?.code == Refusal.collaborationChangedElsewhere { await load() }
            return .failed(key)
        }
    }

    static func message(_ error: any Error) -> String {
        switch (error as? CoreError)?.refusal?.code {
        case Refusal.invitationClosed: "studio.collab.invitationClosed"
        case let code? where Refusal.collaborationNotReady.contains(code): "studio.collab.notReadyToJoin"
        default: "studio.collab.actionFailed"
        }
    }
}
