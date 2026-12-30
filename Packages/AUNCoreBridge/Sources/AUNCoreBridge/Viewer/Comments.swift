import Foundation

/// Who wrote a comment, as the API shows them.
public struct CommentAuthor: Hashable, Sendable, Decodable {
    public var userID: String?
    public var channelID: String?
    public var displayName: String
    public var displayNameLocalized: LocalizedText?
    public var avatarURL: URL?
    public var handle: String?

    enum CodingKeys: String, CodingKey {
        case userID = "userId"
        case channelID = "channelId"
        case displayName, displayNameLocalized, handle
        case avatarURL = "avatarUrl"
    }

    public init(
        userID: String?, channelID: String? = nil, displayName: String, displayNameLocalized: LocalizedText? = nil,
        avatarURL: URL? = nil, handle: String? = nil
    ) {
        self.userID = userID
        self.channelID = channelID
        self.displayName = displayName
        self.displayNameLocalized = displayNameLocalized
        self.avatarURL = avatarURL
        self.handle = handle
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        userID = try? c.decodeIfPresent(String.self, forKey: .userID)
        channelID = try? c.decodeIfPresent(String.self, forKey: .channelID)
        displayName = (try? c.decodeIfPresent(String.self, forKey: .displayName)) ?? ""
        displayNameLocalized = try? c.decodeIfPresent(LocalizedText.self, forKey: .displayNameLocalized)
        avatarURL = try? c.decodeIfPresent(URL.self, forKey: .avatarURL)
        handle = try? c.decodeIfPresent(String.self, forKey: .handle)
    }

    public func name(_ language: AppLanguage) -> String {
        displayNameLocalized?.value(for: language, fallback: displayName) ?? displayName
    }
}

/// A comment or a reply under a video or a post. Post comments are mapped onto the same shape.
public struct ViewerComment: Identifiable, Hashable, Sendable {
    public var id: String
    /// The video or the post it is under.
    public var parentID: String
    /// The comment it answers; nil for a top-level comment.
    public var replyTo: String?
    public var author: CommentAuthor
    public var text: String
    public var createdAt: Date?
    public var likesCount: Int
    public var repliesCount: Int
    public var isLiked: Bool
    public var isEdited: Bool
    public var isPinned: Bool
    public var isHearted: Bool
    /// Held for review: only its author sees it.
    public var isHeld: Bool
    /// The writer's own new text, waiting for the channel: everyone else still reads the earlier one.
    public var isEditHeld: Bool
    /// The author is the video's own channel, or one credited on it.
    public var authorRole: CommentAuthorRole?

    public init(
        id: String, parentID: String, replyTo: String? = nil, author: CommentAuthor, text: String, createdAt: Date? = nil,
        likesCount: Int = 0, repliesCount: Int = 0, isLiked: Bool = false, isEdited: Bool = false, isPinned: Bool = false,
        isHearted: Bool = false, isHeld: Bool = false, isEditHeld: Bool = false, authorRole: CommentAuthorRole? = nil
    ) {
        self.id = id
        self.parentID = parentID
        self.replyTo = replyTo
        self.author = author
        self.text = text
        self.createdAt = createdAt
        self.likesCount = likesCount
        self.repliesCount = repliesCount
        self.isLiked = isLiked
        self.isEdited = isEdited
        self.isPinned = isPinned
        self.isHearted = isHearted
        self.isHeld = isHeld
        self.isEditHeld = isEditHeld
        self.authorRole = authorRole
    }

    /// Whether `userID` wrote it, so it may be edited and deleted.
    public func isWritten(by userID: String?, channelID: String? = nil) -> Bool {
        guard let userID else { return false }
        if let channelID { return author.channelID == channelID }
        return (author.channelID == nil || author.channelID == userID) && author.userID == userID
    }
}

public enum CommentSort: String, CaseIterable, Sendable { case top, newest }

/// Whether the channel takes comments on this video: on, held for review first, or off.
public enum CommentSetting: String, Decodable, Sendable { case on, held, off }

public struct CommentsPage: Sendable {
    public var comments: [ViewerComment]
    public var next: String?
    public var total: Int?
    public var setting: CommentSetting

    public init(comments: [ViewerComment], next: String? = nil, total: Int? = nil, setting: CommentSetting = .on) {
        self.comments = comments
        self.next = next
        self.total = total
        self.setting = setting
    }
}

/// A like's answer: the count after it and whether the viewer likes it now.
public struct LikeResult: Hashable, Sendable {
    public var isLiked: Bool
    public var likesCount: Int

    public init(isLiked: Bool, likesCount: Int) {
        self.isLiked = isLiked
        self.likesCount = likesCount
    }
}

/// What an edit left: the text as saved, and whether it waits for the channel.
public struct SavedCommentEdit: Hashable, Sendable {
    public var text: String
    public var isEdited: Bool
    public var isHeld: Bool?
    public var isEditHeld: Bool

    public init(text: String, isEdited: Bool = true, isHeld: Bool? = nil, isEditHeld: Bool = false) {
        self.text = text
        self.isEdited = isEdited
        self.isHeld = isHeld
        self.isEditHeld = isEditHeld
    }
}

/// Comments under one thing (a video, or a post): list, reply, write, like, edit and delete one's own. Reads work for
/// guests; writes need a signed-in viewer.
public protocol CommentsServicing: Sendable {
    func comments(sort: CommentSort, cursor: String?) async throws -> CommentsPage
    func replies(to commentID: String, cursor: String?) async throws -> ViewerPage<ViewerComment>
    func post(_ text: String, replyTo commentID: String?) async throws -> ViewerComment
    func edit(_ commentID: String, text: String) async throws -> SavedCommentEdit
    func delete(_ commentID: String) async throws
    func setLiked(_ liked: Bool, commentID: String) async throws -> LikeResult
}

/// Video comments (`/api/videos/:id/comments`).
public struct NativeVideoCommentsService: CommentsServicing {
    private let http: ViewerHTTP
    private let videoID: String

    public init(videoID: String, baseURL: URL, auth: any AuthSessionProviding, session: URLSession = .shared) {
        http = ViewerHTTP(baseURL: baseURL, auth: auth, session: session)
        self.videoID = videoID
    }

    private func base() throws -> String {
        guard SafeInput.isSafePathSegment(videoID) else { throw CoreError.notFound }
        return "/api/videos/\(videoID)/comments"
    }

    private func path(_ commentID: String, _ tail: String = "") throws -> String {
        guard SafeInput.isSafePathSegment(commentID) else { throw CoreError.notFound }
        return try base() + "/\(commentID)" + tail
    }

    struct Raw: Decodable {
        var id: String
        var videoId: String?
        var parentCommentId: String?
        var userId: String?
        var channelId: String?
        var text: String?
        var dateCreated: Date?
        var likesCount: Int?
        var repliesCount: Int?
        var isLiked: Bool?
        var isEdited: Bool?
        var isPinned: Bool?
        var isHearted: Bool?
        var isHeld: Bool?
        var isEditHeld: Bool?
        var isDeleted: Bool?
        var authorRole: String?
        var author: CommentAuthor?

        func comment(videoID: String) -> ViewerComment {
            ViewerComment(
                id: id, parentID: videoId ?? videoID, replyTo: parentCommentId.flatMap { $0.isEmpty ? nil : $0 },
                author: author ?? CommentAuthor(userID: userId, channelID: channelId, displayName: ""),
                text: text ?? "", createdAt: dateCreated, likesCount: likesCount ?? 0, repliesCount: repliesCount ?? 0,
                isLiked: isLiked ?? false, isEdited: isEdited ?? false, isPinned: isPinned ?? false,
                isHearted: isHearted ?? false, isHeld: isHeld ?? false, isEditHeld: isEditHeld ?? false,
                authorRole: authorRole.flatMap(CommentAuthorRole.init(rawValue:)))
        }
    }

    private struct ListBody: Decodable {
        var comments: [Lenient<Raw>]
        var nextCursor: String?
        var total: Int?
        var commentSettings: CommentSetting?
    }

    public func comments(sort: CommentSort, cursor: String?) async throws -> CommentsPage {
        var query = [URLQueryItem(name: "sort", value: sort.rawValue), URLQueryItem(name: "limit", value: "20")]
        if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        let body: Wrapped<ListBody> = try await http.get(try base(), query: query)
        let comments = body.value.comments.compactMap(\.value).filter { $0.isDeleted != true }.map {
            $0.comment(videoID: videoID)
        }
        return CommentsPage(
            comments: comments, next: body.value.nextCursor.flatMap { $0.isEmpty ? nil : $0 }, total: body.value.total,
            setting: body.value.commentSettings ?? .on)
    }

    private struct RepliesBody: Decodable {
        var replies: [Lenient<Raw>]
        var nextCursor: String?
    }

    public func replies(to commentID: String, cursor: String?) async throws -> ViewerPage<ViewerComment> {
        var query = [URLQueryItem(name: "limit", value: "20")]
        if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        let body: Wrapped<RepliesBody> = try await http.get(try path(commentID, "/replies"), query: query)
        let replies = body.value.replies.compactMap(\.value).filter { $0.isDeleted != true }.map {
            $0.comment(videoID: videoID)
        }
        return ViewerPage(items: replies, next: body.value.nextCursor.flatMap { $0.isEmpty ? nil : $0 })
    }

    private struct PostBody: Encodable {
        var text: String
        var parentCommentId: String?
    }

    private struct Created: Decodable { var comment: Raw }

    public func post(_ text: String, replyTo commentID: String?) async throws -> ViewerComment {
        let clean = try CommentText.validated(text, limit: ViewerText.commentLimit)
        let body: Wrapped<Created> = try await http.send(
            "POST", try base(), body: PostBody(text: clean, parentCommentId: commentID))
        return body.value.comment.comment(videoID: videoID)
    }

    private struct EditBody: Encodable { var text: String }

    public func edit(_ commentID: String, text: String) async throws -> SavedCommentEdit {
        let clean = try CommentText.validated(text, limit: ViewerText.commentLimit)
        let data = try await http.send("PUT", try path(commentID), body: EditBody(text: clean), requireSession: true)
        // Saved, whatever the answer looks like.
        guard let saved = (try? http.decode(data) as Wrapped<Created>)?.value.comment else {
            return SavedCommentEdit(text: clean)
        }
        return SavedCommentEdit(
            text: saved.text ?? clean, isEdited: saved.isEdited ?? true, isHeld: saved.isHeld,
            isEditHeld: saved.isEditHeld ?? false)
    }

    public func delete(_ commentID: String) async throws { try await http.perform("DELETE", try path(commentID)) }

    private struct Reaction: Decodable {
        var likesCount: Int?
        var isLiked: Bool?
    }

    public func setLiked(_ liked: Bool, commentID: String) async throws -> LikeResult {
        let body: Wrapped<Reaction> = try await http.send(liked ? "POST" : "DELETE", try path(commentID, "/likes"))
        return LikeResult(isLiked: body.value.isLiked ?? liked, likesCount: body.value.likesCount ?? 0)
    }
}

/// Comment text before it is sent: trimmed, not empty, within the limit.
public enum CommentText {
    public static func validated(_ text: String, limit: Int) throws -> String {
        let clean = ViewerText.trimmed(text)
        guard !clean.isEmpty else { throw CoreError.refused(Refusal(code: "empty")) }
        guard ViewerText.length(clean) <= limit else { throw CoreError.refused(Refusal(code: "too_long")) }
        return clean
    }
}

extension CommentAuthor {
    /// The fixture viewer («مريم صديقي»), the same account as `ViewerAccountServices.fixtureViewer`.
    public static let fixtureViewer = CommentAuthor(
        userID: ViewerAccountServices.fixtureViewer.id, displayName: "Maryam Siddiqui",
        displayNameLocalized: LocalizedText(en: "Maryam Siddiqui", ar: "مريم صديقي"))
}

/// Comments in memory, for UI tests, snapshots and previews: a few by others, and whatever the viewer writes.
public actor FixtureCommentsService: CommentsServicing {
    private var stored: [ViewerComment]
    private let parentID: String
    private let auth: (any AuthSessionProviding)?
    private let viewer: CommentAuthor
    private let setting: CommentSetting
    private var next = 1

    public init(
        parentID: String, viewer: CommentAuthor = .fixtureViewer, setting: CommentSetting = .on,
        language: AppLanguage = .en, comments: [ViewerComment]? = nil, auth: (any AuthSessionProviding)? = nil
    ) {
        self.parentID = parentID
        self.auth = auth
        self.viewer = viewer
        self.setting = setting
        stored = comments ?? Self.sample(parentID: parentID, language: language)
        // Where comments wait, one of the viewer's own is public already, so that changing it can be seen to wait.
        if comments == nil, setting == .held {
            stored.append(
                ViewerComment(
                    id: "c-own", parentID: parentID, author: viewer,
                    text: language == .ar ? "بارك الله فيكم." : "Barakallahu feekum.",
                    createdAt: Date(timeIntervalSince1970: 1_796_900_000), likesCount: 1))
        }
    }

    public static func sample(parentID: String, language: AppLanguage = .en) -> [ViewerComment] {
        let day: TimeInterval = 86_400
        let now = Date(timeIntervalSince1970: 1_797_000_000)
        func text(_ en: String, _ ar: String) -> String { language == .ar ? ar : en }
        if FixtureCollaborations.isOn { return FixtureCollaborations.comments(parentID: parentID, language: language, now: now) }
        return [
            ViewerComment(
                id: "c-1", parentID: parentID,
                author: CommentAuthor(
                    userID: "u-amina", displayName: "Amina Yusuf",
                    displayNameLocalized: LocalizedText(en: "Amina Yusuf", ar: "أمينة يوسف")),
                text: text(
                    "Thank you for sharing this. The part about patience stayed with me.",
                    "جزاكم الله خيرًا على هذا المرئي، بقي معي ما قيل عن الصبر."),
                createdAt: now.addingTimeInterval(-2 * day), likesCount: 24, repliesCount: 1, isPinned: true),
            ViewerComment(
                id: "c-1-r1", parentID: parentID, replyTo: "c-1",
                author: CommentAuthor(
                    userID: "u-omar", displayName: "Omar Haddad",
                    displayNameLocalized: LocalizedText(en: "Omar Haddad", ar: "عمر حداد")),
                text: text("Same here.", "وأنا كذلك."), createdAt: now.addingTimeInterval(-day), likesCount: 3),
            ViewerComment(
                id: "c-2", parentID: parentID,
                author: CommentAuthor(
                    userID: "u-khalid", displayName: "Khalid Mansour",
                    displayNameLocalized: LocalizedText(en: "Khalid Mansour", ar: "خالد منصور")),
                text: text("Is there a part two?", "هل هناك جزء ثانٍ؟"), createdAt: now.addingTimeInterval(-3 * day),
                likesCount: 7),
        ]
    }

    public func comments(sort: CommentSort, cursor: String?) -> CommentsPage {
        var top = stored.filter { $0.replyTo == nil && (!$0.isHeld || $0.author.userID == viewer.userID) }
        top.sort { a, b in
            if a.isPinned != b.isPinned { return a.isPinned }
            return sort == .top
                ? a.likesCount > b.likesCount : (a.createdAt ?? .distantPast) > (b.createdAt ?? .distantPast)
        }
        return CommentsPage(comments: top, total: top.count, setting: setting)
    }

    public func replies(to commentID: String, cursor: String?) -> ViewerPage<ViewerComment> {
        ViewerPage(items: stored.filter { $0.replyTo == commentID })
    }

    public func post(_ text: String, replyTo commentID: String?) async throws -> ViewerComment {
        guard setting != .off else { throw CoreError.refused(Refusal(code: Refusal.commentsDisabled)) }
        try Refusal.fixtureTooOften()
        let clean = try CommentText.validated(text, limit: ViewerText.commentLimit)
        var viewer = self.viewer
        if let id = try await auth?.viewerCredentials().channelID,
            let channel = FixtureStudioService.channels.first(where: { $0.id == id })
        {
            viewer.channelID = id
            viewer.displayName = channel.name
            viewer.displayNameLocalized = channel.nameLocalized
            viewer.avatarURL =
                channel.id == "fixture-channel"
                ? Bundle.module.url(forResource: "channel-logo", withExtension: "png", subdirectory: "thumbs") : nil
        }
        let comment = ViewerComment(
            id: "mine-\(next)", parentID: parentID, replyTo: commentID, author: viewer, text: clean,
            createdAt: Date(), isHeld: setting == .held)
        next += 1
        stored.append(comment)
        if let commentID, let index = stored.firstIndex(where: { $0.id == commentID }) {
            stored[index].repliesCount += 1
        }
        return comment
    }

    public func edit(_ commentID: String, text: String) throws -> SavedCommentEdit {
        guard let index = stored.firstIndex(where: { $0.id == commentID }) else { throw CoreError.notFound }
        guard stored[index].author.userID == viewer.userID else { throw CoreError.forbidden }
        stored[index].text = try CommentText.validated(text, limit: ViewerText.commentLimit)
        stored[index].isEdited = true
        // Where comments wait, so does a new text for one that is already public.
        if setting == .held, !stored[index].isHeld { stored[index].isEditHeld = true }
        let saved = stored[index]
        return SavedCommentEdit(text: saved.text, isHeld: saved.isHeld, isEditHeld: saved.isEditHeld)
    }

    public func delete(_ commentID: String) throws {
        guard let comment = stored.first(where: { $0.id == commentID }) else { throw CoreError.notFound }
        guard comment.author.userID == viewer.userID else { throw CoreError.forbidden }
        stored.removeAll { $0.id == commentID || $0.replyTo == commentID }
        if let parent = comment.replyTo, let index = stored.firstIndex(where: { $0.id == parent }) {
            stored[index].repliesCount = max(0, stored[index].repliesCount - 1)
        }
    }

    public func setLiked(_ liked: Bool, commentID: String) throws -> LikeResult {
        guard let index = stored.firstIndex(where: { $0.id == commentID }) else { throw CoreError.notFound }
        if stored[index].isLiked != liked { stored[index].likesCount += liked ? 1 : -1 }
        stored[index].isLiked = liked
        return LikeResult(isLiked: liked, likesCount: stored[index].likesCount)
    }
}

/// One fixture comments store per video or post, so what the viewer writes is still there when the page opens again.
/// `fixture-4` holds comments for review and `fixture-5` has them off, for the screens that say so.
public final class FixtureCommentsRegistry: @unchecked Sendable {
    private var services: [String: FixtureCommentsService] = [:]
    private let lock = NSLock()
    private let auth: (any AuthSessionProviding)?
    private let viewer: CommentAuthor
    private let language: AppLanguage

    public init(viewer: CommentAuthor = .fixtureViewer, language: AppLanguage = .en, auth: (any AuthSessionProviding)? = nil) {
        self.auth = auth
        self.viewer = viewer
        self.language = language
    }

    public func service(for parentID: String) -> FixtureCommentsService {
        lock.withLock {
            if let service = services[parentID] { return service }
            let setting: CommentSetting =
                switch parentID {
                case "fixture-4": .held
                case "fixture-5": .off
                default: .on
                }
            let service = FixtureCommentsService(
                parentID: parentID, viewer: viewer, setting: setting, language: language, auth: auth)
            services[parentID] = service
            return service
        }
    }
}
