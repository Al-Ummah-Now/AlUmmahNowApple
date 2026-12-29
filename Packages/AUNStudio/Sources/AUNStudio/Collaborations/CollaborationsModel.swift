import AUNCoreBridge
import AUNDesign
import Foundation
import Observation

/// The invitations waiting for a channel and the videos it joined.
@MainActor @Observable
final class CollaborationsModel {
    enum Phase { case loading, ready, failed }
    enum Notice: Equatable {
        case accepted(title: String), left(title: String), declined
        /// An L10n key.
        case failed(String)

        var isError: Bool { if case .failed = self { true } else { false } }
    }

    private(set) var view = CollaborationView.invitations
    private(set) var phase = Phase.loading
    private(set) var rows: [Collaboration] = []
    private(set) var waiting = 0
    private(set) var busy: String?
    private(set) var isLoadingMore = false
    var notice: Notice?
    /// What plays before an answer, by invitation; asked for once.
    private(set) var previews: [String: CollaborationPreview] = [:]

    let channelID: String
    private let accountID: String?
    private let service: any CollaborationsServicing
    private let onFeatureOff: () -> Void
    private var cursor: String?
    private var generation = 0
    /// The invitation a notice or a link asked for: it stays on top.
    private var pinned: String?

    init(
        channelID: String, accountID: String?, service: any CollaborationsServicing,
        onFeatureOff: @escaping () -> Void = {}
    ) {
        self.channelID = channelID
        self.accountID = accountID
        self.service = service
        self.onFeatureOff = onFeatureOff
    }

    var hasMore: Bool { cursor != nil }

    func analytics(_ row: Collaboration, _ period: DateInterval) async throws -> SharedVideoAnalytics {
        try await service.collaborationAnalytics(id: row.id, period: period, accountID: accountID)
    }

    func show(_ view: CollaborationView) async {
        guard view != self.view else { return }
        self.view = view
        pinned = nil
        notice = nil
        rows = []
        await load()
    }

    /// One invitation or joined video, on top of its list.
    func open(_ id: String) async {
        do {
            let row = try await service.collaboration(id: id, accountID: accountID)
            view = row.state == .accepted ? .joined : .invitations
            pinned = row.state.isOpen ? id : nil
            rows = []
            await load()
            if row.state.isOpen {
                rows = [row] + rows.filter { $0.id != id }
                notice = nil
            } else {
                notice = .failed("studio.collab.invitationClosed")
            }
        } catch {
            await load()
            notice = .failed(CollaboratorsModel.message(error))
        }
    }

    func load() async {
        generation += 1
        let current = generation
        if rows.isEmpty { phase = .loading }
        do {
            let page = try await service.collaborations(view, channelID: channelID, cursor: nil, accountID: accountID)
            guard current == generation else { return }
            let top = rows.first { row in row.id == pinned && !page.items.contains { $0.id == row.id } }
            rows = (top.map { [$0] } ?? []) + page.items.filter { $0.id != top?.id }
            if let pinned, let index = rows.firstIndex(where: { $0.id == pinned }) { rows.insert(rows.remove(at: index), at: 0) }
            cursor = page.cursor
            waiting = page.waiting
            phase = .ready
        } catch {
            guard current == generation, !Task.isCancelled, !(error is CancellationError) else { return }
            if (error as? CoreError)?.hidesEntryPoint == true { onFeatureOff() }
            if rows.isEmpty { phase = .failed } else { notice = .failed("studio.collab.loadFailed") }
        }
    }

    func loadMore() async {
        guard let cursor, !isLoadingMore else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        let current = generation
        do {
            let page = try await service.collaborations(view, channelID: channelID, cursor: cursor, accountID: accountID)
            guard current == generation else { return }
            let known = Set(rows.map(\.id))
            rows += page.items.filter { !known.contains($0.id) }
            self.cursor = page.cursor
            waiting = page.waiting
        } catch {
            guard current == generation, !Task.isCancelled else { return }
            notice = .failed("studio.collab.loadFailed")
        }
    }

    /// Only the badge, for the tab that is not open.
    func count() async {
        guard let page = try? await service.collaborations(.invitations, channelID: channelID, cursor: nil, accountID: accountID)
        else { return }
        waiting = page.waiting
    }

    /// Nil while it is not known, also when it could not be read.
    @discardableResult
    func preview(_ row: Collaboration) async -> CollaborationPreview? {
        if let known = previews[row.id] { return known }
        guard row.item != nil else { return nil }
        do {
            let preview = try await service.collaborationPreview(id: row.id, accountID: accountID)
            previews[row.id] = preview
            return preview
        } catch {
            if !Task.isCancelled { AUNLog.studio.error("Reading an invitation's preview failed: \(error)") }
            return nil
        }
    }

    /// Asks again for what was not ready or could not be read, with a fresh address to play.
    func refreshPreview(_ row: Collaboration) async -> CollaborationPreview? {
        previews[row.id] = nil
        return await preview(row)
    }

    func caption(_ caption: CollaborationPreview.Caption) async throws -> String {
        try await service.collaborationCaption(caption, accountID: accountID)
    }

    func answer(_ row: Collaboration, _ answer: CollaborationAnswer, title: String) async {
        guard busy == nil else { return }
        busy = row.id
        defer { busy = nil }
        notice = nil
        do {
            _ = try await service.answerCollaboration(row.id, answer, accountID: accountID)
            rows.removeAll { $0.id == row.id }
            if row.state == .waiting { waiting = max(0, waiting - 1) }
            notice =
                switch answer {
                case .accept: .accepted(title: title)
                case .decline: .declined
                case .withdraw: .left(title: title)
                }
        } catch {
            let key = CollaboratorsModel.message(error)
            if key == "studio.collab.invitationClosed" { pinned = nil }
            await load()
            notice = .failed(key)
        }
    }
}
