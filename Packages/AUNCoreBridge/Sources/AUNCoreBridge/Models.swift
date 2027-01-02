import Foundation

public enum AppLanguage: String, CaseIterable, Codable, Hashable, Sendable {
    case en, ar

    public var isRTL: Bool { self == .ar }
    /// The locale for display formatting. Arabic always uses Eastern Arabic (Hindi) numerals ٠–٩ (owner decision
    /// 2026-11-15), whatever the device region or numbering settings; `Locale(identifier: "ar")` alone gives 0–9 on
    /// some systems. Format through `DisplayFormat` in AUNDesign.
    public var locale: Locale { Locale(identifier: self == .ar ? "ar@numbers=arab" : rawValue) }

    /// Where the person's choice is stored: a language, or nothing while the app matches the device.
    public static let choiceKey = "AUNLanguage"

    /// The language "Match device" means (`DeviceLanguage`).
    public static func device(_ preferred: [String] = Locale.preferredLanguages) -> AppLanguage {
        DeviceLanguage.isArabic(preferred) ? .ar : .en
    }

    /// The app's language outside its views: the person's choice, else the device's.
    public static func current(
        defaults: UserDefaults = .standard, preferredLanguages: [String] = Locale.preferredLanguages
    ) -> AppLanguage {
        defaults.string(forKey: choiceKey).flatMap(AppLanguage.init(rawValue:)) ?? device(preferredLanguages)
    }
}

/// A date from the server that never fails the video it belongs to: a missing or malformed one is no date. It reads
/// its own text, so it works with every decoder of the app.
public struct ServerDate: Decodable, Hashable, Sendable {
    public let value: Date?

    public init(_ value: Date?) { self.value = value }

    public init(from decoder: any Decoder) throws {
        value = try? ViewerDates.decode(decoder)
    }

    /// The date a video was published: the publish date, else the upload. The server sends the start of 1970 for a
    /// video without a date, which is no date either.
    static func published(_ publishedAt: ServerDate?, _ dateCreated: ServerDate?) -> Date? {
        [publishedAt?.value, dateCreated?.value].compactMap(\.self).first { $0.timeIntervalSince1970 > 0 }
    }
}

/// Server text with per-language variants. Empty variants count as missing.
public struct LocalizedText: Codable, Hashable, Sendable {
    public var en: String?
    public var ar: String?

    public init(en: String? = nil, ar: String? = nil) {
        self.en = en
        self.ar = ar
    }

    public func value(for language: AppLanguage, fallback: String) -> String {
        text(for: language) ?? fallback
    }

    /// The variant in `language`, trimmed; nil when it is missing or empty.
    public func text(for language: AppLanguage) -> String? {
        let preferred = (language == .ar ? ar : en)?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let preferred, !preferred.isEmpty else { return nil }
        return preferred
    }
}

public struct Video: Identifiable, Hashable, Sendable, Decodable {
    public var id: String
    public var title: String
    public var titleLocalized: LocalizedText?
    public var description: String?
    public var descriptionLocalized: LocalizedText?
    public var thumbnailURL: URL?
    public var playURL: URL?
    public var channelID: String?
    public var channelName: String?
    public var channelNameLocalized: LocalizedText?
    /// The channel's logo (`channelAvatarUrl`); nil when it has none, and the page shows its initial instead.
    public var channelAvatarURL: URL?
    public var likesCount: Int = 0
    public var commentsCount: Int = 0
    public var views: Int
    public var durationSeconds: Double?
    public var category: String?
    public var dateCreated: Date?
    public var publishedAt: Date?
    /// The date cards show: the publish date, else the upload; nil when neither is known.
    public var publishedDate: Date? { ServerDate.published(ServerDate(publishedAt), ServerDate(dateCreated)) }
    public var availableResolutions: [String]
    public var uploadStatus: String?
    public var isLive: Bool
    public var isShort: Bool = false
    public private(set) var isPrivate: Bool = false
    /// The channels credited beside the video's own, in its owner's order; empty when there are none.
    public var collaborators: [VideoCollaborator] = []
    /// Made for kids: channels are names only, without links, counts or Subscribe.
    public var madeForKids: Bool = false
    /// The server's word that this video's page may have one of our ads. Only the page's own read carries it.
    public var adsAllowed = false

    enum CodingKeys: String, CodingKey {
        case id, title, titleLocalized, description, descriptionLocalized, channelName, channelNameLocalized, views, category
        case likesCount, commentsCount
        case dateCreated, publishedAt, availableResolutions, uploadStatus, isLive, isShort, isPublic, isUnlisted
        case collaborators, madeForKids, adsAllowed
        case thumbnailURL = "thumbnailUrl"
        case playURL = "playUrl"
        case channelID = "channelId"
        case channelAvatarURL = "channelAvatarUrl"
        case durationSeconds = "duration"
    }

    public init(
        id: String, title: String, titleLocalized: LocalizedText? = nil, description: String? = nil,
        descriptionLocalized: LocalizedText? = nil, thumbnailURL: URL? = nil, playURL: URL? = nil,
        channelID: String? = nil, channelName: String? = nil, channelNameLocalized: LocalizedText? = nil,
        channelAvatarURL: URL? = nil, views: Int = 0, durationSeconds: Double? = nil,
        category: String? = nil, dateCreated: Date? = nil, publishedAt: Date? = nil, availableResolutions: [String] = [],
        uploadStatus: String? = "ready", isLive: Bool = false
    ) {
        self.id = id
        self.title = title
        self.titleLocalized = titleLocalized
        self.description = description
        self.descriptionLocalized = descriptionLocalized
        self.thumbnailURL = thumbnailURL
        self.playURL = playURL
        self.channelID = channelID
        self.channelName = channelName
        self.channelNameLocalized = channelNameLocalized
        self.channelAvatarURL = channelAvatarURL
        self.views = views
        self.durationSeconds = durationSeconds
        self.category = category
        self.dateCreated = dateCreated
        self.publishedAt = publishedAt
        self.availableResolutions = availableResolutions
        self.uploadStatus = uploadStatus
        self.isLive = isLive
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        titleLocalized = try c.decodeIfPresent(LocalizedText.self, forKey: .titleLocalized)
        description = try c.decodeIfPresent(String.self, forKey: .description)
        descriptionLocalized = try c.decodeIfPresent(LocalizedText.self, forKey: .descriptionLocalized)
        thumbnailURL = try? c.decodeIfPresent(URL.self, forKey: .thumbnailURL)
        playURL = try? c.decodeIfPresent(URL.self, forKey: .playURL)
        channelID = try c.decodeIfPresent(String.self, forKey: .channelID)
        channelName = try c.decodeIfPresent(String.self, forKey: .channelName)
        channelNameLocalized = try c.decodeIfPresent(LocalizedText.self, forKey: .channelNameLocalized)
        channelAvatarURL = try? c.decodeIfPresent(URL.self, forKey: .channelAvatarURL)
        views = try c.decodeIfPresent(Int.self, forKey: .views) ?? 0
        likesCount = try c.decodeIfPresent(Int.self, forKey: .likesCount) ?? 0
        commentsCount = try c.decodeIfPresent(Int.self, forKey: .commentsCount) ?? 0
        durationSeconds = try c.decodeIfPresent(Double.self, forKey: .durationSeconds)
        category = try c.decodeIfPresent(String.self, forKey: .category)
        dateCreated = try c.decodeIfPresent(Date.self, forKey: .dateCreated)
        publishedAt = (try? c.decodeIfPresent(ServerDate.self, forKey: .publishedAt))?.value
        availableResolutions = try c.decodeIfPresent([String].self, forKey: .availableResolutions) ?? []
        uploadStatus = try c.decodeIfPresent(String.self, forKey: .uploadStatus)
        isLive = try c.decodeIfPresent(Bool.self, forKey: .isLive) ?? false
        isShort = try c.decodeIfPresent(Bool.self, forKey: .isShort) ?? false
        let isPublic = try c.decodeIfPresent(Bool.self, forKey: .isPublic)
        let isUnlisted = try c.decodeIfPresent(Bool.self, forKey: .isUnlisted)
        isPrivate = isPublic == false && isUnlisted != true
        collaborators = (try c.decodeIfPresent(VideoCredits.self, forKey: .collaborators))?.channels ?? []
        madeForKids = (try? c.decodeIfPresent(Bool.self, forKey: .madeForKids)) ?? false
        adsAllowed = (try? c.decodeIfPresent(Bool.self, forKey: .adsAllowed)) ?? false
    }

    public var isPlayable: Bool { uploadStatus == "ready" && playURL != nil }
    /// Uploaded, and not ready to play yet; it did not fail either.
    public var isBeingProcessed: Bool { uploadStatus.map { !["ready", "failed", "error"].contains($0) } ?? false }

    /// This card with the channels a list credits on it (the lists' own row types carry them separately).
    func crediting(_ credits: VideoCredits?, madeForKids: Bool?, channelID: String?, avatar: URL?) -> Video {
        guard let credits, !credits.channels.isEmpty else { return self }
        var card = self
        card.collaborators = credits.channels
        card.madeForKids = madeForKids == true
        card.channelID = channelID
        card.channelAvatarURL = avatar
        return card
    }

    public func displayTitle(_ language: AppLanguage) -> String {
        titleLocalized?.value(for: language, fallback: title) ?? title
    }

    public func displayDescription(_ language: AppLanguage) -> String {
        let plain = description ?? ""
        return descriptionLocalized?.value(for: language, fallback: plain) ?? plain
    }

    /// The channel name in `language`, falling back to the plain `channelName`. Nil when the video has no channel name.
    public func displayChannelName(_ language: AppLanguage) -> String? {
        guard let plain = channelName else { return channelNameLocalized?.value(for: language, fallback: "").nilIfEmpty }
        return channelNameLocalized?.value(for: language, fallback: plain) ?? plain
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

public enum HomeRailKind: String, CaseIterable, Hashable, Sendable {
    case trending, recommended, popular, recent
}

public struct HomeRail: Identifiable, Hashable, Sendable {
    public var kind: HomeRailKind
    public var videos: [Video]
    public var rankingID: String?
    public var rankingLabel: String?
    public var categoryLabel: LocalizedText?
    public var id: String { rankingID ?? kind.rawValue }

    public init(kind: HomeRailKind, videos: [Video]) {
        self.kind = kind
        self.videos = videos
    }
}

public struct SubtitleTrack: Identifiable, Hashable, Sendable, Decodable {
    public var id: String
    public var language: String
    public var label: String
    public var url: URL
    public var isDefault: Bool

    public init(id: String, language: String, label: String, url: URL, isDefault: Bool = false) {
        self.id = id
        self.language = language
        self.label = label
        self.url = url
        self.isDefault = isDefault
    }

    enum CodingKeys: String, CodingKey { case id, language, label, url, isDefault }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        language = try c.decode(String.self, forKey: .language)
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? language
        url = try c.decode(URL.self, forKey: .url)
        isDefault = try c.decodeIfPresent(Bool.self, forKey: .isDefault) ?? false
    }
}

public struct Chapter: Identifiable, Hashable, Sendable, Decodable {
    public var id: String
    public var startTime: Double
    public var endTime: Double?
    public var title: String
    public var titleLocalized: LocalizedText?

    public init(id: String, startTime: Double, endTime: Double? = nil, title: String, titleLocalized: LocalizedText? = nil) {
        self.id = id
        self.startTime = startTime
        self.endTime = endTime
        self.title = title
        self.titleLocalized = titleLocalized
    }

    public func displayTitle(_ language: AppLanguage) -> String {
        titleLocalized?.value(for: language, fallback: title) ?? title
    }
}
