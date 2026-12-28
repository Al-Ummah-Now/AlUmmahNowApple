import Foundation

/// A channel's community post (`/api/community/channels/:channelId/posts`). Text, images, a video link and polls are
/// shown; quizzes and articles show their text.
public struct CommunityPost: Identifiable, Hashable, Sendable, Decodable {
    public struct Image: Hashable, Sendable, Decodable {
        public var url: URL
        public var width: Double?
        public var height: Double?
    }

    public struct PollOption: Identifiable, Hashable, Sendable, Decodable {
        public var id: String
        public var text: String?
        public var votes: Int
        public var percentage: Double

        public init(id: String, text: String?, votes: Int = 0, percentage: Double = 0) {
            self.id = id
            self.text = text
            self.votes = votes
            self.percentage = percentage
        }

        enum CodingKeys: String, CodingKey { case id, text, votes, percentage }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id)
            text = try? c.decodeIfPresent(String.self, forKey: .text)
            votes = (try? c.decodeIfPresent(Int.self, forKey: .votes)) ?? 0
            percentage = (try? c.decodeIfPresent(Double.self, forKey: .percentage)) ?? 0
        }
    }

    public struct Poll: Hashable, Sendable, Decodable {
        public var question: String
        public var options: [PollOption]
        public var totalVotes: Int
        public var multipleChoice: Bool

        public init(question: String, options: [PollOption], totalVotes: Int = 0, multipleChoice: Bool = false) {
            self.question = question
            self.options = options
            self.totalVotes = totalVotes
            self.multipleChoice = multipleChoice
        }

        enum CodingKeys: String, CodingKey { case question, options, totalVotes, multipleChoice }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            question = (try? c.decodeIfPresent(String.self, forKey: .question)) ?? ""
            options = (try? c.decodeIfPresent([PollOption].self, forKey: .options)) ?? []
            totalVotes = (try? c.decodeIfPresent(Int.self, forKey: .totalVotes)) ?? 0
            multipleChoice = (try? c.decodeIfPresent(Bool.self, forKey: .multipleChoice)) ?? false
        }
    }

    /// `content` as it is read.
    public var text: String { PostCommentText.shown(content, type: type, isPoll: poll != nil) }

    public var id: String
    public var channelID: String
    public var userID: String?
    public var type: String
    public var content: String
    public var images: [Image]
    public var videoID: String?
    public var poll: Poll?
    public var likes: Int
    public var comments: Int
    public var createdAt: Date?
    public var pinned: Bool
    public var commentsEnabled: Bool
    public var channelName: String
    public var channelNameLocalized: LocalizedText?
    public var channelAvatar: URL?
    public var viewerHasLiked: Bool
    public var viewerPollVote: [String]

    enum CodingKeys: String, CodingKey {
        case id, type, content, images, poll, likes, comments, createdAt, pinned, commentsEnabled, channelName
        case channelNameLocalized, channelAvatar, viewerHasLiked, viewerPollVote
        case channelID = "channelId"
        case userID = "userId"
        case videoID = "videoId"
    }

    public init(
        id: String, channelID: String, type: String = "text", content: String, images: [Image] = [], videoID: String? = nil,
        poll: Poll? = nil, likes: Int = 0, comments: Int = 0, createdAt: Date? = nil, pinned: Bool = false,
        commentsEnabled: Bool = true, channelName: String, channelNameLocalized: LocalizedText? = nil,
        channelAvatar: URL? = nil, viewerHasLiked: Bool = false, viewerPollVote: [String] = []
    ) {
        self.id = id
        self.channelID = channelID
        self.type = type
        self.content = content
        self.images = images
        self.videoID = videoID
        self.poll = poll
        self.likes = likes
        self.comments = comments
        self.createdAt = createdAt
        self.pinned = pinned
        self.commentsEnabled = commentsEnabled
        self.channelName = channelName
        self.channelNameLocalized = channelNameLocalized
        self.channelAvatar = channelAvatar
        self.viewerHasLiked = viewerHasLiked
        self.viewerPollVote = viewerPollVote
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        channelID = (try? c.decodeIfPresent(String.self, forKey: .channelID)) ?? ""
        userID = try? c.decodeIfPresent(String.self, forKey: .userID)
        type = (try? c.decodeIfPresent(String.self, forKey: .type)) ?? "text"
        content = (try? c.decodeIfPresent(String.self, forKey: .content)) ?? ""
        images = (try? c.decodeIfPresent([Lenient<Image>].self, forKey: .images))?.compactMap(\.value) ?? []
        videoID = try? c.decodeIfPresent(String.self, forKey: .videoID)
        poll = try? c.decodeIfPresent(Poll.self, forKey: .poll)
        likes = (try? c.decodeIfPresent(Int.self, forKey: .likes)) ?? 0
        comments = (try? c.decodeIfPresent(Int.self, forKey: .comments)) ?? 0
        createdAt = try? c.decodeIfPresent(Date.self, forKey: .createdAt)
        pinned = (try? c.decodeIfPresent(Bool.self, forKey: .pinned)) ?? false
        commentsEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .commentsEnabled)) ?? true
        channelName = (try? c.decodeIfPresent(String.self, forKey: .channelName)) ?? ""
        channelNameLocalized = try? c.decodeIfPresent(LocalizedText.self, forKey: .channelNameLocalized)
        channelAvatar = try? c.decodeIfPresent(URL.self, forKey: .channelAvatar)
        viewerHasLiked = (try? c.decodeIfPresent(Bool.self, forKey: .viewerHasLiked)) ?? false
        viewerPollVote = (try? c.decodeIfPresent([String].self, forKey: .viewerPollVote)) ?? []
    }

    public func displayChannelName(_ language: AppLanguage) -> String {
        channelNameLocalized?.value(for: language, fallback: channelName) ?? channelName
    }
}

/// Community posts: a channel's list, like, poll votes, and each post's comments. Reads work for guests; writes need a
/// signed-in viewer.
public protocol CommunityServicing: Sendable {
    /// A channel's videos, newest first (`GET /api/channels/:id/videos`).
    func channelVideos(channelID: String, cursor: String?) async throws -> ViewerPage<Video>
    func posts(channelID: String, page: Int) async throws -> ViewerPage<CommunityPost>
    func post(channelID: String, id: String) async throws -> CommunityPost
    /// The channel of a post this viewer may open, from the post's id alone (`GET /api/community/posts/:id`).
    func channelID(ofPost id: String) async throws -> String
    func createPost(channelID: String, content: String) async throws
    func editPost(_ post: CommunityPost, content: String) async throws
    func deletePost(_ post: CommunityPost) async throws
    func setLiked(_ liked: Bool, post: CommunityPost) async throws -> LikeResult
    func vote(_ optionIDs: [String], post: CommunityPost) async throws -> CommunityPost.Poll
    func comments(of post: CommunityPost) -> any CommentsServicing
}

public struct NativeCommunityService: CommunityServicing {
    private let http: ViewerHTTP

    public init(baseURL: URL, auth: any AuthSessionProviding, session: URLSession = .shared) {
        http = ViewerHTTP(baseURL: baseURL, auth: auth, session: session)
    }

    static func postPath(_ post: CommunityPost) throws -> String {
        guard SafeInput.isSafePathSegment(post.channelID), SafeInput.isSafePathSegment(post.id) else {
            throw CoreError.notFound
        }
        return "/api/community/channels/\(post.channelID)/posts/\(post.id)"
    }

    private struct VideosBody: Decodable {
        var cursor: String?
        var data: [Lenient<Video>]?
    }

    public func channelVideos(channelID: String, cursor: String?) async throws -> ViewerPage<Video> {
        guard SafeInput.isSafePathSegment(channelID) else { throw CoreError.notFound }
        var query = [URLQueryItem(name: "sort", value: "latest"), URLQueryItem(name: "limit", value: "24")]
        if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        let body: VideosBody = try await http.get("/api/channels/\(channelID)/videos", query: query)
        return ViewerPage(
            items: (body.data ?? []).compactMap(\.value), next: body.cursor.flatMap { $0.isEmpty ? nil : $0 })
    }

    private struct ListBody: Decodable {
        struct Pagination: Decodable { var hasNext: Bool? }
        var posts: [Lenient<CommunityPost>]
        var pagination: Pagination?
    }

    public func posts(channelID: String, page: Int) async throws -> ViewerPage<CommunityPost> {
        guard SafeInput.isSafePathSegment(channelID) else { throw CoreError.notFound }
        let body: Wrapped<ListBody> = try await http.get(
            "/api/community/channels/\(channelID)/posts",
            query: [URLQueryItem(name: "page", value: String(page)), URLQueryItem(name: "limit", value: "20")])
        let posts = body.value.posts.compactMap(\.value)
        return ViewerPage(items: posts, next: body.value.pagination?.hasNext == true ? String(page + 1) : nil)
    }

    public func post(channelID: String, id: String) async throws -> CommunityPost {
        guard SafeInput.isSafePathSegment(channelID), SafeInput.isSafePathSegment(id) else { throw CoreError.notFound }
        let body: Wrapped<CommunityPost> = try await http.get("/api/community/channels/\(channelID)/posts/\(id)")
        return body.value
    }

    private struct Located: Decodable { var channelId: String }

    public func channelID(ofPost id: String) async throws -> String {
        guard SafeInput.isSafePathSegment(id) else { throw CoreError.notFound }
        let body: Located = try await http.get("/api/community/posts/\(id)")
        return body.channelId
    }

    private struct PostContent: Encodable {
        var type: String?
        var content: String
    }

    public func createPost(channelID: String, content: String) async throws {
        guard SafeInput.isSafePathSegment(channelID) else { throw CoreError.notFound }
        let text = try CommentText.validated(content, limit: 5_000)
        try await http.perform(
            "POST", "/api/community/channels/\(channelID)/posts", body: PostContent(type: "text", content: text))
    }

    public func editPost(_ post: CommunityPost, content: String) async throws {
        let text = try CommentText.validated(content, limit: 5_000)
        try await http.perform("PUT", try Self.postPath(post), body: PostContent(content: text))
    }

    public func deletePost(_ post: CommunityPost) async throws {
        try await http.perform("DELETE", try Self.postPath(post))
    }

    private struct Liked: Decodable {
        var liked: Bool?
        var totalLikes: Int?
    }

    public func setLiked(_ liked: Bool, post: CommunityPost) async throws -> LikeResult {
        let body: Liked = try await http.send(liked ? "POST" : "DELETE", try Self.postPath(post) + "/like")
        return LikeResult(isLiked: body.liked ?? liked, likesCount: body.totalLikes ?? post.likes)
    }

    private struct VoteBody: Encodable { var optionIds: [String] }

    private struct Voted: Decodable {
        struct Results: Decodable {
            var totalVotes: Int?
            var options: [CommunityPost.PollOption]?
        }
        var results: Results?
    }

    public func vote(_ optionIDs: [String], post: CommunityPost) async throws -> CommunityPost.Poll {
        guard var poll = post.poll, !optionIDs.isEmpty else { throw CoreError.invalid("vote") }
        let body: Voted = try await http.send(
            "POST", try Self.postPath(post) + "/vote", body: VoteBody(optionIds: Array(optionIDs.prefix(5))))
        let counts = Dictionary(uniqueKeysWithValues: (body.results?.options ?? []).map { ($0.id, $0) })
        poll.options = poll.options.map { option in
            guard let result = counts[option.id] else { return option }
            return CommunityPost.PollOption(
                id: option.id, text: option.text, votes: result.votes, percentage: result.percentage)
        }
        poll.totalVotes = body.results?.totalVotes ?? poll.totalVotes
        return poll
    }

    public func comments(of post: CommunityPost) -> any CommentsServicing {
        NativePostCommentsService(post: post, http: http)
    }
}

/// Post comments (`…/posts/:postId/comments`), on the same shape as video comments.
struct NativePostCommentsService: CommentsServicing {
    let post: CommunityPost
    let http: ViewerHTTP

    private func base() throws -> String { try NativeCommunityService.postPath(post) + "/comments" }

    private func path(_ commentID: String, _ tail: String = "") throws -> String {
        guard SafeInput.isSafePathSegment(commentID) else { throw CoreError.notFound }
        return try base() + "/\(commentID)" + tail
    }

    struct Raw: Decodable {
        var id: String
        var parentCommentId: String?
        var userId: String?
        var channelId: String?
        var content: String?
        var userDisplayName: String?
        var userDisplayNameLocalized: LocalizedText?
        var userAvatarUrl: String?
        var userHandle: String?
        var likes: Int?
        var repliesCount: Int?
        var isPinned: Bool?
        var isEdited: Bool?
        var isHeartedByCreator: Bool?
        var isLikedByViewer: Bool?
        var status: String?
        var isHeld: Bool?
        var isEditHeld: Bool?
        var createdAt: Date?

        func comment(postID: String) -> ViewerComment {
            ViewerComment(
                id: id, parentID: postID, replyTo: parentCommentId.flatMap { $0.isEmpty ? nil : $0 },
                author: CommentAuthor(
                    userID: userId, channelID: channelId, displayName: userDisplayName ?? "",
                    displayNameLocalized: userDisplayNameLocalized, avatarURL: userAvatarUrl.flatMap(URL.init(string:)),
                    handle: userHandle),
                text: content ?? "", createdAt: createdAt, likesCount: likes ?? 0,
                repliesCount: repliesCount ?? 0, isLiked: isLikedByViewer ?? false, isEdited: isEdited ?? false,
                isPinned: isPinned ?? false, isHearted: isHeartedByCreator ?? false, isHeld: isHeld ?? (status == "held"),
                isEditHeld: isEditHeld ?? false)
        }
    }

    private struct ListBody: Decodable {
        struct Pagination: Decodable {
            var cursor: String?
            var hasNext: Bool?
        }
        var comments: [Lenient<Raw>]
        var pagination: Pagination?

        var next: String? { pagination?.hasNext == true ? pagination?.cursor : nil }
    }

    func comments(sort: CommentSort, cursor: String?) async throws -> CommentsPage {
        var query = [URLQueryItem(name: "sortBy", value: sort.rawValue), URLQueryItem(name: "limit", value: "20")]
        if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        let body: ListBody = try await http.get(try base(), query: query)
        let comments = body.comments.compactMap(\.value).filter { $0.status != "deleted" }.map { $0.comment(postID: post.id) }
        return CommentsPage(comments: comments, next: body.next, setting: post.commentsEnabled ? .on : .off)
    }

    func replies(to commentID: String, cursor: String?) async throws -> ViewerPage<ViewerComment> {
        var query = [URLQueryItem(name: "limit", value: "20")]
        if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        let body: ListBody = try await http.get(try path(commentID, "/replies"), query: query)
        let replies = body.comments.compactMap(\.value).filter { $0.status != "deleted" }.map { $0.comment(postID: post.id) }
        return ViewerPage(items: replies, next: body.next)
    }

    private struct PostBody: Encodable {
        var content: String
        var parentCommentId: String?
    }

    private struct Created: Decodable { var comment: Raw }

    func post(_ text: String, replyTo commentID: String?) async throws -> ViewerComment {
        let clean = try CommentText.validated(text, limit: ViewerText.commentLimit)
        let body: Created = try await http.send("POST", try base(), body: PostBody(content: clean, parentCommentId: commentID))
        return body.comment.comment(postID: post.id)
    }

    private struct EditBody: Encodable { var content: String }

    func edit(_ commentID: String, text: String) async throws -> SavedCommentEdit {
        let clean = try CommentText.validated(text, limit: ViewerText.commentLimit)
        let data = try await http.send("PUT", try path(commentID), body: EditBody(content: clean), requireSession: true)
        // Saved, whatever the answer looks like.
        guard let saved = (try? http.decode(data) as Created)?.comment else { return SavedCommentEdit(text: clean) }
        return SavedCommentEdit(
            text: saved.content ?? clean, isEdited: saved.isEdited ?? true, isHeld: saved.isHeld,
            isEditHeld: saved.isEditHeld ?? false)
    }

    func delete(_ commentID: String) async throws { try await http.perform("DELETE", try path(commentID)) }

    private struct Liked: Decodable {
        var liked: Bool?
        var totalLikes: Int?
    }

    func setLiked(_ liked: Bool, commentID: String) async throws -> LikeResult {
        let body: Liked = try await http.send(liked ? "POST" : "DELETE", try path(commentID, "/like"))
        return LikeResult(isLiked: body.liked ?? liked, likesCount: body.totalLikes ?? 0)
    }
}

/// A post's text is sanitized HTML where only links survive: shown as plain text. A comment, and the text of a poll or a
/// quiz, is plain already: what looks like a tag there is what the person typed.
public enum PostCommentText {
    /// The text of a post of this kind.
    static func shown(_ content: String, type: String?, isPoll: Bool) -> String {
        isPoll || type == "poll" || type == "quiz" ? content : plain(content)
    }

    public static func plain(_ html: String) -> String {
        guard html.contains("<") || html.contains("&") else { return html }
        var text = html.replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: .regularExpression)
        text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        for (entity, value) in [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&nbsp;", " "), ("&amp;", "&")] {
            text = text.replacingOccurrences(of: entity, with: value)
        }
        return text
    }
}

/// Posts in memory, for UI tests, snapshots and previews: a pinned poll and a thank-you post, in the app's language.
public actor FixtureCommunityService: CommunityServicing {
    private var storedPosts: [String: [CommunityPost]] = [:]

    private func channelPosts(_ id: String) -> [CommunityPost] {
        storedPosts[id] ?? Self.samplePosts(channelID: id, language: language)
    }

    public func createPost(channelID: String, content: String) throws {
        let text = try CommentText.validated(content, limit: 5_000)
        let channel = FixtureStudioService.channels.first { $0.id == channelID }
        let post = CommunityPost(
            id: UUID().uuidString, channelID: channelID, content: text, createdAt: Date(),
            channelName: channel?.name ?? "", channelNameLocalized: channel?.nameLocalized,
            channelAvatar: channel?.avatarURL)
        storedPosts[channelID] = [post] + channelPosts(channelID)
    }

    public func editPost(_ post: CommunityPost, content: String) throws {
        var posts = channelPosts(post.channelID)
        guard let index = posts.firstIndex(where: { $0.id == post.id }) else { throw CoreError.notFound }
        posts[index].content = try CommentText.validated(content, limit: 5_000)
        storedPosts[post.channelID] = posts
    }

    public func deletePost(_ post: CommunityPost) {
        storedPosts[post.channelID] = channelPosts(post.channelID).filter { $0.id != post.id }
    }

    public func post(channelID: String, id: String) throws -> CommunityPost {
        guard let post = posts(channelID: channelID, page: 1).items.first(where: { $0.id == id }) else {
            throw CoreError.notFound
        }
        return post
    }

    /// Every sample post is on the fixture channel.
    public func channelID(ofPost id: String) throws -> String {
        let channel = storedPosts.first { $0.value.contains { $0.id == id } }?.key ?? "fixture-channel"
        return try post(channelID: channel, id: id).channelID
    }

    private var liked: [String: Bool] = [:]
    private var votes: [String: [String]] = [:]
    private let language: AppLanguage
    private nonisolated let registry: FixtureCommentsRegistry

    public init(language: AppLanguage = .en, registry: FixtureCommentsRegistry = FixtureCommentsRegistry()) {
        self.language = language
        self.registry = registry
    }

    public static func samplePosts(channelID: String, language: AppLanguage = .en) -> [CommunityPost] {
        let now = Date(timeIntervalSince1970: 1_797_000_000)
        func text(_ en: String, _ ar: String) -> String { language == .ar ? ar : en }
        let name = FixtureLibrary.channelName
        return [
            CommunityPost(
                id: "post-1", channelID: channelID, type: "poll",
                content: text(
                    "A new series starts on Friday. Which topic should come first?",
                    "تبدأ سلسلة جديدة يوم الجمعة، فبأي موضوع نبدأ؟"),
                poll: .init(
                    question: text("Which topic first?", "بأي موضوع نبدأ؟"),
                    options: [
                        .init(id: "o1", text: text("Patience", "الصبر"), votes: 42, percentage: 60),
                        .init(id: "o2", text: text("Gratitude", "الشكر"), votes: 28, percentage: 40),
                    ], totalVotes: 70),
                likes: 31, comments: 3, createdAt: now.addingTimeInterval(-7_200), pinned: true,
                channelName: name.en ?? "", channelNameLocalized: name),
            CommunityPost(
                id: "post-2", channelID: channelID,
                content: text(
                    "Thank you for watching and sharing. New videos every Friday.",
                    "شكرًا لكم على المشاهدة والمشاركة، مرئيات جديدة كل جمعة."),
                videoID: "fixture-1", likes: 120, comments: 3, createdAt: now.addingTimeInterval(-86_400 * 3),
                channelName: name.en ?? "", channelNameLocalized: name),
        ]
    }

    public func channelVideos(channelID: String, cursor: String?) -> ViewerPage<Video> {
        ViewerPage(items: FixtureCatalogService.videos)
    }

    public func posts(channelID: String, page: Int) -> ViewerPage<CommunityPost> {
        ViewerPage(
            items: channelPosts(channelID).map { post in
                var post = post
                if let isLiked = liked[post.id] {
                    post.viewerHasLiked = isLiked
                    post.likes += isLiked ? 1 : 0
                }
                if let vote = votes[post.id], var poll = post.poll {
                    post.viewerPollVote = vote
                    poll = Self.counted(poll, adding: vote)
                    post.poll = poll
                }
                return post
            })
    }

    public func setLiked(_ value: Bool, post: CommunityPost) -> LikeResult {
        let base = post.likes - (post.viewerHasLiked ? 1 : 0)
        liked[post.id] = value
        return LikeResult(isLiked: value, likesCount: max(0, base + (value ? 1 : 0)))
    }

    public func vote(_ optionIDs: [String], post: CommunityPost) throws -> CommunityPost.Poll {
        guard let poll = post.poll, !optionIDs.isEmpty else { throw CoreError.invalid("vote") }
        guard votes[post.id] == nil else { throw CoreError.conflict("already_voted") }
        votes[post.id] = optionIDs
        return Self.counted(poll, adding: optionIDs)
    }

    static func counted(_ poll: CommunityPost.Poll, adding optionIDs: [String]) -> CommunityPost.Poll {
        var poll = poll
        poll.totalVotes += 1
        let total = Double(max(1, poll.options.reduce(0) { $0 + $1.votes } + optionIDs.count))
        poll.options = poll.options.map { option in
            let votes = option.votes + (optionIDs.contains(option.id) ? 1 : 0)
            return .init(id: option.id, text: option.text, votes: votes, percentage: (Double(votes) / total * 100).rounded())
        }
        return poll
    }

    nonisolated public func comments(of post: CommunityPost) -> any CommentsServicing {
        registry.service(for: post.id)
    }
}
