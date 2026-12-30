import AUNCoreBridge
import Foundation
import Observation

/// The comments under one video or post: the list in the chosen order, each comment's replies, and the signed-in
/// viewer's writes (post, reply, edit, delete, like), each shown at once and undone when the server refuses.
@MainActor @Observable
public final class CommentsModel {
    public enum Phase: Equatable { case loading, loaded, failed }

    public private(set) var phase = Phase.loading
    public private(set) var comments: [ViewerComment] = []
    public private(set) var next: String?
    public private(set) var total: Int?
    public private(set) var setting = CommentSetting.on
    public private(set) var sort = CommentSort.top
    public private(set) var replies: [String: [ViewerComment]] = [:]
    public private(set) var repliesNext: [String: String] = [:]
    public private(set) var expanded: Set<String> = []
    public private(set) var isSending = false
    /// The form whose last text was too often: it says to wait, with the text still in it.
    enum Form { case comment, reply }
    private(set) var tooOften: Form?
    /// The last comment went to review before anyone else sees it.
    public var heldNotice = false
    public let service: any CommentsServicing
    public let actions: ViewerActions
    @ObservationIgnored private var pause: SendPause

    public convenience init(service: any CommentsServicing, actions: ViewerActions) {
        self.init(service: service, actions: actions, pause: SendPause())
    }

    init(service: any CommentsServicing, actions: ViewerActions, pause: SendPause) {
        self.service = service
        self.actions = actions
        self.pause = pause
    }

    /// Writing is closed: the channel turned comments off.
    public var isOff: Bool { setting == .off }

    public func load() async {
        if comments.isEmpty { phase = .loading }
        do {
            let page = try await service.comments(sort: sort, cursor: nil)
            comments = page.comments
            next = page.next
            total = page.total
            setting = page.setting
            phase = .loaded
            for id in expanded { await loadReplies(id, more: false) }
        } catch CoreError.featureOff {
            phase = .loaded
            setting = .off
            await actions.failed(CoreError.featureOff, .comments)
        } catch {
            phase = comments.isEmpty ? .failed : .loaded
        }
    }

    public func setSort(_ sort: CommentSort) async {
        guard sort != self.sort else { return }
        self.sort = sort
        next = nil
        await load()
    }

    public func loadMore() async {
        guard let cursor = next else { return }
        do {
            let page = try await service.comments(sort: sort, cursor: cursor)
            let known = Set(comments.map(\.id))
            comments += page.comments.filter { !known.contains($0.id) }
            next = page.next
        } catch {
            await actions.failed(error, .comments)
        }
    }

    public func toggleReplies(_ comment: ViewerComment) async {
        if expanded.contains(comment.id) {
            expanded.remove(comment.id)
        } else {
            expanded.insert(comment.id)
            await loadReplies(comment.id, more: false)
        }
    }

    public func loadMoreReplies(_ comment: ViewerComment) async { await loadReplies(comment.id, more: true) }

    private func loadReplies(_ id: String, more: Bool) async {
        do {
            let page = try await service.replies(to: id, cursor: more ? repliesNext[id] : nil)
            replies[id] = more ? (replies[id] ?? []) + page.items : page.items
            repliesNext[id] = page.next
        } catch {
            await actions.failed(error, .comments)
        }
    }

    /// Sends a comment, or a reply to `parent`. True when it was taken; the composer then clears.
    public func post(_ text: String, replyTo parent: ViewerComment? = nil) async -> Bool {
        guard !isSending else { return false }
        let form: Form = parent == nil ? .comment : .reply
        tooOften = pause.isOn ? form : nil
        guard tooOften == nil else { return false }
        isSending = true
        defer { isSending = false }
        do {
            let comment = try await service.post(text, replyTo: parent?.id)
            if let parent {
                replies[parent.id, default: []].append(comment)
                expanded.insert(parent.id)
                update(parent.id) { $0.repliesCount += 1 }
            } else {
                comments.insert(comment, at: comments.firstIndex { !$0.isPinned } ?? comments.count)
                total = total.map { $0 + 1 }
            }
            heldNotice = comment.isHeld
            return true
        } catch let error as CoreError where error.refusal?.code == Refusal.commentsDisabled {
            setting = .off
            await actions.failed(error, .comments)
            return false
        } catch {
            if pause.begins(after: error) { tooOften = form } else { await actions.failed(error, .comments) }
            return false
        }
    }

    /// A new reply starts without the words of the last one.
    func startReply() { if tooOften == .reply { tooOften = nil } }

    public func edit(_ comment: ViewerComment, text: String) async -> Bool {
        do {
            let saved = try await service.edit(comment.id, text: text)
            update(comment.id) {
                $0.text = saved.text
                $0.isEdited = saved.isEdited
                $0.isHeld = saved.isHeld ?? $0.isHeld
                $0.isEditHeld = saved.isEditHeld
            }
            return true
        } catch {
            await actions.failed(error, .comments)
            return false
        }
    }

    public func delete(_ comment: ViewerComment) async {
        do {
            try await service.delete(comment.id)
            if let parent = comment.replyTo {
                replies[parent]?.removeAll { $0.id == comment.id }
                update(parent) { $0.repliesCount = max(0, $0.repliesCount - 1) }
            } else {
                comments.removeAll { $0.id == comment.id }
                replies[comment.id] = nil
                total = total.map { max(0, $0 - 1) }
            }
        } catch {
            await actions.failed(error, .comments)
        }
    }

    public func toggleLike(_ comment: ViewerComment) async {
        guard await actions.ensureSignedIn() else { return }
        let liked = !comment.isLiked
        update(comment.id) {
            $0.isLiked = liked
            $0.likesCount = max(0, $0.likesCount + (liked ? 1 : -1))
        }
        do {
            let result = try await service.setLiked(liked, commentID: comment.id)
            update(comment.id) {
                $0.isLiked = result.isLiked
                if result.likesCount > 0 || !result.isLiked { $0.likesCount = result.likesCount }
            }
        } catch {
            update(comment.id) {
                $0.isLiked = comment.isLiked
                $0.likesCount = comment.likesCount
            }
            await actions.failed(error, .comments)
        }
    }

    // MARK: The channel's decisions

    /// One of the viewer's own comments here, or its new text, waits for the channel.
    public var isWaiting: Bool {
        (comments + replies.values.flatMap { $0 }).contains {
            ($0.isHeld || $0.isEditHeld)
                && $0.isWritten(by: actions.currentUserID, channelID: actions.currentChannelID)
        }
    }

    /// Shows each decision as the channel makes it, until cancelled.
    public func followReviews() async {
        for await event in actions.commentReviews.events() {
            switch event {
            case .reviewed(let review): apply(review)
            case .reconnected: await readWaitingAgain()
            }
        }
    }

    private func apply(_ review: CommentReview) {
        update(review.commentID) {
            if $0.isHeld { heldNotice = false }
            $0.text = review.text
            $0.isEdited = review.isEdited
            $0.isHeld = false
            $0.isEditHeld = false
        }
    }

    /// A decision may have been missed: the comments that wait are read again, in place.
    private func readWaitingAgain() async {
        func waits(_ comment: ViewerComment) -> Bool { comment.isHeld || comment.isEditHeld }
        var read: [ViewerComment] = []
        if comments.contains(where: waits) { read += (try? await service.comments(sort: sort, cursor: nil))?.comments ?? [] }
        for (parent, list) in replies where list.contains(where: waits) {
            read += (try? await service.replies(to: parent, cursor: nil))?.items ?? []
        }
        for comment in read { update(comment.id) { if waits($0) { $0 = comment } } }
    }

    /// Changes the comment wherever it is shown: in the list or among its parent's replies.
    private func update(_ id: String, _ change: (inout ViewerComment) -> Void) {
        if let index = comments.firstIndex(where: { $0.id == id }) { change(&comments[index]) }
        for (parent, list) in replies {
            if let index = list.firstIndex(where: { $0.id == id }) { change(&replies[parent]![index]) }
        }
    }

    /// The shown count: the server's total, or what is loaded.
    public var count: Int { total ?? comments.count }
}
