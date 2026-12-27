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
        let comments: [ViewerShortComment] = [
            .init(
                id: "amina", text: arabic ? "أعجبني هذا التأمل." : "I appreciated this reflection.",
                author: .init(displayName: "Amina", displayNameLocalized: .init(en: "Amina", ar: "أمينة"), avatarUrl: nil)),
            .init(
                id: "yusuf", text: arabic ? "جزاكم الله خيرًا." : "Jazakum Allahu khayran.",
                author: .init(displayName: "Yusuf", displayNameLocalized: .init(en: "Yusuf", ar: "يوسف"), avatarUrl: nil)),
        ]
        let shown = FixtureLongPages.repeated(comments) { comment, round in
            .init(id: "\(comment.id)-\(round)", text: comment.text, author: comment.author)
        }
        return .init(comments: shown, nextCursor: nil, commentSettings: "on")
    }
}
