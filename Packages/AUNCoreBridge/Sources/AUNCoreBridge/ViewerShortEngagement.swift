import Foundation

public struct ViewerShortComment: Decodable, Identifiable, Sendable {
    public struct Author: Decodable, Sendable {
        public let displayName: String
        public let displayNameLocalized: LocalizedText?
        public let avatarUrl: URL?
    }

    public let id: String
    public let text: String
    public let author: Author
    /// `creator` or `collaborator`; see `CommentAuthorRole`.
    public var authorRole: String?
    public var role: CommentAuthorRole? { authorRole.flatMap(CommentAuthorRole.init(rawValue:)) }
}

public struct ViewerCommentPage: Decodable, Sendable {
    public let comments: [ViewerShortComment]
    public let nextCursor: String?
    public let commentSettings: String?
}

public protocol ViewerShortEngagementServing: Sendable {
    func likedVideoIDs() async throws -> Set<String>
    func setVideoLike(id: String, liked: Bool) async throws -> Int?
    func videoComments(id: String, cursor: String?) async throws -> ViewerCommentPage
}

extension FixtureCatalogService: ViewerShortEngagementServing {
    public func likedVideoIDs() async throws -> Set<String> { [] }

    public func setVideoLike(id: String, liked: Bool) async throws -> Int? {
        try await video(id: id).likesCount + (liked ? 1 : 0)
    }

    public func videoComments(id: String, cursor: String?) async throws -> ViewerCommentPage {
        let arabic = FixtureLibrary.prefersArabic()
        let credited =
            FixtureCollaborations.isOn
            ? FixtureCollaborations.comments(parentID: id, language: arabic ? .ar : .en, now: Date()).map {
                ViewerShortComment(
                    id: $0.id, text: $0.text,
                    author: .init(
                        displayName: $0.author.displayName, displayNameLocalized: $0.author.displayNameLocalized,
                        avatarUrl: $0.author.avatarURL), authorRole: $0.authorRole?.rawValue)
            } : []
        let comments: [ViewerShortComment] =
            credited + [
                .init(
                    id: "amina", text: arabic ? "أعجبني هذا التأمل." : "I appreciated this reflection.",
                    author: .init(displayName: "Amina", displayNameLocalized: .init(en: "Amina", ar: "أمينة"), avatarUrl: nil)),
                .init(
                    id: "yusuf", text: arabic ? "جزاكم الله خيرًا." : "Jazakum Allahu khayran.",
                    author: .init(displayName: "Yusuf", displayNameLocalized: .init(en: "Yusuf", ar: "يوسف"), avatarUrl: nil)),
            ]
        let shown = FixtureLongPages.repeated(comments) { comment, round in
            .init(
                id: "\(comment.id)-\(round)", text: comment.text, author: comment.author, authorRole: comment.authorRole)
        }
        return .init(comments: shown, nextCursor: nil, commentSettings: "on")
    }
}
