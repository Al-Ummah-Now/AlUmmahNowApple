import AUNCoreBridge
import Foundation
import Observation

/// The Dashboard's sections for one channel: recent uploads with their processing status, comments awaiting review,
/// and drafts and scheduled videos. Each loads on its own and ends in content, an empty state or hidden; when every
/// section is hidden the Dashboard has nothing to show and Studio opens on Content instead. A section read again keeps
/// what it shows until the answer is there, and also when the read fails.
@MainActor @Observable
final class DashboardModel {
    /// How many rows each section lists.
    static let rows = 4

    private(set) var recent: [StudioVideo] = []
    private(set) var recentPhase: LoadPhase = .idle
    private(set) var held = HeldComments(items: [], total: 0)
    private(set) var heldPhase: LoadPhase
    private(set) var isActingOnHeldComment = false
    private(set) var hiddenAuthors: Set<String> = []
    /// Comments whose writer changed them while the channel was deciding: nothing was done, and the row shows the new text.
    private(set) var rewrittenComments: Set<String> = []
    var heldMessage: (key: String, values: [String])?

    private(set) var drafts: [StudioVideo] = []
    private(set) var scheduled: [StudioVideo] = []
    private(set) var counts: ContentCounts = [:]
    private(set) var queuePhase: LoadPhase = .idle

    private enum Section { case recent, held, queue }
    /// The sections being read now: a second read of one would only race the first.
    @ObservationIgnored private var reading: Set<Section> = []
    /// Somebody asked for the comments as they are now, so a changed text may show (`merged`).
    @ObservationIgnored private var showsNewTexts = false
    /// Goes up with every decision: a page of comments read before it is older than what is shown.
    @ObservationIgnored private var decisions = 0

    let accountID: String
    let channel: StudioChannel
    let services: StudioServices
    /// Told when every section turned out hidden.
    @ObservationIgnored var onHollow: (() -> Void)?
    /// Told when a section's API answered that its feature is off, so Studio reads its features again.
    @ObservationIgnored var onFeatureOff: (() -> Void)?
    /// Account-wide refusals appear in the session banner.
    @ObservationIgnored var onAccountError: ((any Error) -> Void)?

    enum CommentAction: Sendable {
        case moderate(HeldCommentModeration)
        case report(CommentReportReason, description: String?)
        case hideAuthor
    }

    init(accountID: String, channel: StudioChannel, services: StudioServices) {
        self.accountID = accountID
        self.channel = channel
        self.services = services
        let canViewVideos = channel.can("video.view_private") || channel.canUpload
        recentPhase = canViewVideos ? .idle : .hidden
        queuePhase = canViewVideos ? .idle : .hidden
        // Comments are reviewed by the channel's owner, admins and moderators only.
        heldPhase = channel.can("comment.moderate") ? .idle : .hidden
    }

    /// Every section hidden: nothing left on the Dashboard.
    var isHollow: Bool { [recentPhase, heldPhase, queuePhase].allSatisfy { $0 == .hidden } }

    /// A video of this channel is being processed: the Dashboard changes by itself.
    var isProcessing: Bool {
        (counts[.processing] ?? 0) > 0 || recent.contains { $0.studioStatus == .processing }
    }

    /// Reads everything because somebody asked: comments show the text they have now.
    func load() async {
        showsNewTexts = true
        await refresh()
    }

    /// Reads everything behind what is shown. A held comment keeps its text (`merged`). False when a comment was decided
    /// on meanwhile, so the answer was not used.
    @discardableResult
    func refresh() async -> Bool {
        let decided = decisions
        async let recent: Void = loadRecent()
        async let held: Void = readHeld()
        async let queue: Void = loadQueue()
        _ = await (recent, held, queue)
        if isHollow, await isActiveAccount() { onHollow?() }
        return decided == decisions
    }

    /// The newest uploads still processing, failed or published, newest first.
    func loadRecent() async {
        guard await isActiveAccount(), recentPhase != .hidden, reading.insert(.recent).inserted else { return }
        defer { reading.remove(.recent) }
        await LoadPhase.run(from: recentPhase, keepsContent: true, set: { recentPhase = $0 }) {
            let studio = services.studio
            let id = channel.id
            let account = accountID
            let all: [StudioVideo]
            do {
                async let processing = studio.content(
                    channelID: id, query: Self.query(.processing), cursor: nil, accountID: account)
                async let failed = studio.content(channelID: id, query: Self.query(.failed), cursor: nil, accountID: account)
                async let published = studio.content(
                    channelID: id, query: Self.query(.published), cursor: nil, accountID: account)
                all = try await processing.items + failed.items + published.items
            } catch {
                guard await isActiveAccount() else { throw CancellationError() }
                throw error
            }
            guard await isActiveAccount() else { throw CancellationError() }
            let newest = Array(
                all.sorted { ($0.dateCreated ?? .distantPast) > ($1.dateCreated ?? .distantPast) }.prefix(Self.rows))
            if recent != newest { recent = newest }
            return recent.isEmpty
        }
        if await isActiveAccount() { reportOff(recentPhase) }
    }

    /// Reads the comments because somebody asked or decided on one: they show the text they have now.
    func loadHeld() async {
        showsNewTexts = true
        await readHeld()
    }

    private func readHeld() async {
        // A read under way answers for somebody who asks now, too.
        guard reading.insert(.held).inserted else { return }
        defer {
            reading.remove(.held)
            showsNewTexts = false
        }
        guard await isActiveAccount(), heldPhase != .hidden, !isActingOnHeldComment else { return }
        let decided = decisions
        await LoadPhase.run(from: heldPhase, keepsContent: true, set: { if decided == decisions { heldPhase = $0 } }) {
            let page: HeldComments
            do {
                page = try await services.studio.heldComments(channelID: channel.id, limit: Self.rows, accountID: accountID)
            } catch {
                guard await isActiveAccount() else { throw CancellationError() }
                throw error
            }
            guard await isActiveAccount(), decided == decisions else { throw CancellationError() }
            let next = merged(page)
            if held != next { held = next }
            return held.total == 0 && held.items.isEmpty
        }
        if await isActiveAccount() { reportOff(heldPhase) }
    }

    /// The page as it is shown. Unless somebody asked for it, a comment that is on the screen stays exactly as it is, in
    /// its place: its text and buttons must not change under someone who is about to approve it, and the version that
    /// goes back with a decision stays that of the text they read. When they did ask, a changed text says so.
    private func merged(_ page: HeldComments) -> HeldComments {
        let shown = held.items
        guard showsNewTexts else {
            // The page is cut short: a comment that is not on it may only have been pushed off by newer ones.
            let isWhole = page.items.count >= page.total
            let kept = shown.filter { old in !isWhole || page.items.contains { $0.id == old.id } }
            let new = page.items.filter { fresh in !kept.contains { $0.id == fresh.id } }
            return HeldComments(items: kept + new.prefix(max(0, Self.rows - kept.count)), total: page.total)
        }
        for fresh in page.items {
            if let old = shown.first(where: { $0.id == fresh.id }),
                old.text != fresh.text || old.textVersion != fresh.textVersion
            {
                rewrittenComments.insert(fresh.id)
            }
        }
        return page
    }

    func actOnHeldComment(_ comment: HeldComment, action: CommentAction) async {
        guard await isActiveAccount(), heldPhase == .ready, !isActingOnHeldComment, held.items.contains(comment) else { return }
        isActingOnHeldComment = true
        decisions += 1
        heldMessage = nil
        let previous = held
        do {
            let message: String
            var authorToHide: String?
            switch action {
            case .moderate(let moderation):
                if comment.isHeldByModeration { throw CoreError.conflict("held_by_moderation") }
                guard comment.canModerate else { throw CoreError.notFound }
                held.items.removeAll { $0.id == comment.id }
                held.total = max(held.items.count, held.total - 1)
                try await services.studio.moderateHeldComment(
                    comment, action: moderation, channelID: channel.id, accountID: accountID)
                rewrittenComments.remove(comment.id)
                message = moderation.done
            case .report(let reason, let description):
                try await services.studio.reportHeldComment(
                    id: comment.id, reason: reason, description: description, accountID: accountID)
                message = "studio.held.reported"
            case .hideAuthor:
                guard let userID = comment.authorUserID else { throw CoreError.notFound }
                try await services.studio.hideCommentAuthor(userID: userID, channelID: channel.id, accountID: accountID)
                authorToHide = userID
                message = "studio.held.authorHidden"
            }
            guard await isActiveAccount() else { throw CancellationError() }
            if let authorToHide { hiddenAuthors.insert(authorToHide) }
            heldPhase = .loaded(isEmpty: held.total == 0 && held.items.isEmpty)
            heldMessage = (message, [])
        } catch let changed as HeldCommentChanged {
            held = previous
            await show(changed, for: comment)
            isActingOnHeldComment = false
            return
        } catch {
            held = previous
            await handleHeldWriteError(error, action: action)
            isActingOnHeldComment = false
            return
        }
        isActingOnHeldComment = false
        // Bring the next held comment into view when this page had more waiting behind it.
        if case .moderate = action, held.total > held.items.count {
            await loadHeld()
        }
    }

    /// Nothing was done: the row takes the writer's new text, and the channel decides again.
    private func show(_ changed: HeldCommentChanged, for comment: HeldComment) async {
        guard await isActiveAccount() else { return }
        held.items = held.items.map { $0.id == comment.id ? $0.with(changed) : $0 }
        rewrittenComments.insert(comment.id)
        heldMessage = ("studio.error.held.textChanged", [])
    }

    private func isActiveAccount() async -> Bool {
        (try? await services.accounts.activeAccount())?.id == accountID
    }

    private func handleHeldWriteError(_ error: any Error, action: CommentAction) async {
        let core = error as? CoreError
        guard !(error is CancellationError), core != .cancelled, await isActiveAccount() else { return }
        if core?.hidesEntryPoint == true {
            heldPhase = .hidden
            onFeatureOff?()
            if isHollow { onHollow?() }
        } else if StudioFailure.accountState(error) != nil {
            onAccountError?(error)
        } else {
            heldMessage = (Self.heldErrorKey(error, action: action), [])
        }
    }

    private static func heldErrorKey(_ error: any Error, action: CommentAction) -> String {
        switch error as? CoreError {
        case .conflict("held_by_moderation", _): return "studio.error.held.platformHold"
        case .conflict:
            if case .report = action { return "studio.error.held.duplicateReport" }
        case .invalid("cannot_block_member"): return "studio.error.held.channelMember"
        case .signInRequired: return "studio.error.held.signIn"
        case .forbidden: return "studio.error.held.forbidden"
        case .offline: return "studio.error.offline"
        default: break
        }
        return "studio.error.held.action"
    }

    func loadQueue() async {
        guard await isActiveAccount(), queuePhase != .hidden, reading.insert(.queue).inserted else { return }
        defer { reading.remove(.queue) }
        await LoadPhase.run(from: queuePhase, keepsContent: true, set: { queuePhase = $0 }) {
            let studio = services.studio
            let id = channel.id
            let account = accountID
            let nextDrafts: [StudioVideo]
            let nextScheduled: [StudioVideo]
            let nextCounts: ContentCounts?
            do {
                async let drafts = studio.content(channelID: id, query: Self.query(.drafts), cursor: nil, accountID: account)
                async let scheduled = studio.content(
                    channelID: id, query: Self.query(.scheduled), cursor: nil, accountID: account)
                async let counts = studio.contentCounts(channelID: id, accountID: account)
                nextDrafts = try await drafts.items
                nextScheduled = try await scheduled.items
                nextCounts = try? await counts
            } catch {
                guard await isActiveAccount() else { throw CancellationError() }
                throw error
            }
            guard await isActiveAccount() else { throw CancellationError() }
            if drafts != nextDrafts { drafts = nextDrafts }
            if scheduled != nextScheduled { scheduled = nextScheduled }
            if let nextCounts, counts != nextCounts { counts = nextCounts }
            return self.drafts.isEmpty && self.scheduled.isEmpty
        }
        if await isActiveAccount() { reportOff(queuePhase) }
    }

    private func reportOff(_ phase: LoadPhase) {
        if phase == .hidden { onFeatureOff?() }
    }

    static func query(_ status: StudioStatus) -> ContentQuery {
        ContentQuery(status: status, sort: .newest, limit: rows)
    }
}

extension HeldCommentModeration {
    fileprivate var done: String {
        switch self {
        case .approve: "studio.held.approved"
        case .remove: "studio.held.removed"
        case .keepText: "studio.held.keptText"
        }
    }
}
