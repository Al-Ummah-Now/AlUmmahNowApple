import Foundation

/// A tag the server offers. Never added without a tap.
public struct TagSuggestion: Hashable, Sendable, Decodable {
    public enum Source: String, Sendable, Decodable {
        case channel, glossary, title, description, transcript, translation
    }

    public var tag: String
    public var language: AppLanguage?
    /// nil for a source this version does not know.
    public var source: Source?

    public init(tag: String, language: AppLanguage? = nil, source: Source? = nil) {
        self.tag = tag
        self.language = language
        self.source = source
    }

    enum CodingKeys: String, CodingKey { case tag, language, source }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tag = try c.decode(String.self, forKey: .tag)
        language = (try? c.decodeIfPresent(String.self, forKey: .language)).flatMap(AppLanguage.init(rawValue:))
        source = (try? c.decodeIfPresent(String.self, forKey: .source)).flatMap(Source.init(rawValue:))
    }
}

/// What a video or stream says about itself: where "From this video" looks.
public struct TagContext: Hashable, Sendable {
    public var videoID: String?
    public var title: LocalizedText
    public var description: LocalizedText

    public init(videoID: String? = nil, title: LocalizedText = LocalizedText(), description: LocalizedText = LocalizedText()) {
        self.videoID = videoID
        self.title = title
        self.description = description
    }

    /// From a form's one title and one description.
    public init(title: String, description: String) {
        self.init(title: Self.localized(title), description: Self.localized(description))
    }

    /// The same for a video that is being edited. The form's text takes the place of the one it opened with, in whichever
    /// language it is now; the video's version in the other language stays. An emptied text leaves nothing.
    public init(video: StudioVideo, title: String, description: String) {
        self.init(
            videoID: video.id, title: Self.edited(title, from: video.title, video.titleLocalized),
            description: Self.edited(description, from: video.description ?? "", video.descriptionLocalized))
    }

    private static func localized(_ text: String) -> LocalizedText {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return LocalizedText() }
        return TagRules.isRightToLeft(text) ? LocalizedText(ar: text) : LocalizedText(en: text)
    }

    private static func edited(_ text: String, from old: String, _ stored: LocalizedText?) -> LocalizedText {
        let new = localized(text)
        guard hasText(new) else { return new }
        let old = localized(old)
        func version(_ language: AppLanguage) -> String? {
            if let text = new.text(for: language) { return text }
            return old.text(for: language) == nil ? stored?.text(for: language) : nil
        }
        return LocalizedText(en: version(.en), ar: version(.ar))
    }

    public var isEmpty: Bool { videoID == nil && !Self.hasText(title) && !Self.hasText(description) }

    static func hasText(_ text: LocalizedText) -> Bool { text.text(for: .en) != nil || text.text(for: .ar) != nil }
}

/// Tags found in a video. `isPending`: more may come, so ask again.
public struct VideoTagSuggestions: Hashable, Sendable, Decodable {
    public var isPending: Bool
    public var suggestions: [TagSuggestion]

    public init(isPending: Bool, suggestions: [TagSuggestion]) {
        self.isPending = isPending
        self.suggestions = suggestions
    }

    enum CodingKeys: String, CodingKey { case status, suggestions }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        isPending = try c.decodeIfPresent(String.self, forKey: .status) == "pending"
        suggestions = try c.decode([TagSuggestion].self, forKey: .suggestions)
    }
}

/// A tag's word in the other language; `counterpart` is nil when there is none.
public struct TagCounterpart: Hashable, Sendable, Decodable {
    public var tag: String
    public var counterpart: String?
    public var counterpartLanguage: AppLanguage?

    public init(tag: String, counterpart: String?, counterpartLanguage: AppLanguage?) {
        self.tag = tag
        self.counterpart = counterpart
        self.counterpartLanguage = counterpartLanguage
    }

    enum CodingKeys: String, CodingKey { case tag, counterpart, counterpartLanguage }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tag = try c.decode(String.self, forKey: .tag)
        counterpart = try c.decodeIfPresent(String.self, forKey: .counterpart)
        counterpartLanguage = (try? c.decodeIfPresent(String.self, forKey: .counterpartLanguage))
            .flatMap(AppLanguage.init(rawValue:))
    }
}

/// Suggestions for a tag field. Every failure leaves the field working without them.
public protocol TagSuggesting: Sendable {
    /// The channel's own tags, most used first, then the glossary. An empty query: the most used.
    func tagSuggestions(channelID: String, query: String, limit: Int, accountID: String?) async throws -> [TagSuggestion]
    /// Tags found in the video's title, description, captions and translations. `tags`: already on it.
    func tagSuggestions(
        channelID: String, for context: TagContext, tags: [String], accountID: String?
    ) async throws -> VideoTagSuggestions
    /// The same tags in the other language, in the order asked.
    func tagCounterparts(channelID: String, tags: [String], accountID: String?) async throws -> [TagCounterpart]
}

/// The wrapper of the tag routes: `data`, where most Studio routes have `result`.
struct TagAnswer<T: Decodable>: Decodable { let data: T }
struct TagSuggestionList: Decodable { let suggestions: [TagSuggestion] }
struct TagCounterpartList: Decodable { let counterparts: [TagCounterpart] }

extension NativeStudioService: TagSuggesting {
    private struct VideoBody: Encodable {
        var videoId: String?
        var title: LocalizedText?
        var description: LocalizedText?
        var tags: [String]?
    }
    private struct CounterpartBody: Encodable { let tags: [String] }

    private static func tagPath(_ channelID: String, _ tail: String) throws -> String {
        "/api/channels/\(try checkedSegment(channelID))/\(tail)"
    }

    public func tagSuggestions(
        channelID: String, query: String, limit: Int, accountID: String?
    ) async throws -> [TagSuggestion] {
        var items = [URLQueryItem(name: "limit", value: String(limit))]
        if !query.isEmpty { items.insert(URLQueryItem(name: "q", value: query), at: 0) }
        return try await client.send(
            .get, Self.tagPath(channelID, "tag-suggestions"), query: items, channelID: channelID, accountID: accountID,
            as: TagAnswer<TagSuggestionList>.self
        ).data.suggestions
    }

    public func tagSuggestions(
        channelID: String, for context: TagContext, tags: [String], accountID: String?
    ) async throws -> VideoTagSuggestions {
        // For a video an empty text is sent as empty: left out, the server reads the one it has stored.
        func sent(_ text: LocalizedText) -> LocalizedText? {
            context.videoID != nil || TagContext.hasText(text) ? text : nil
        }
        let body = VideoBody(
            videoId: context.videoID, title: sent(context.title), description: sent(context.description),
            tags: tags.isEmpty ? nil : tags)
        return try await client.send(
            .post, Self.tagPath(channelID, "tag-suggestions"), channelID: channelID, body: body, accountID: accountID,
            as: TagAnswer<VideoTagSuggestions>.self
        ).data
    }

    public func tagCounterparts(channelID: String, tags: [String], accountID: String?) async throws -> [TagCounterpart] {
        try await client.send(
            .post, Self.tagPath(channelID, "tag-counterparts"), channelID: channelID, body: CounterpartBody(tags: tags),
            accountID: accountID, as: TagAnswer<TagCounterpartList>.self
        ).data.counterparts
    }
}
