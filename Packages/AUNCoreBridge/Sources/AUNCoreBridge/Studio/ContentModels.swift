import Foundation

/// Where a video is in Studio. The server derives it (`studioVideoStatus`).
public enum StudioStatus: String, CaseIterable, Sendable, Codable {
    case published, scheduled, drafts, processing
    case inReview = "in_review"
    case notApproved = "not_approved"
    case failed

    /// Review statuses are hidden on channels that have none, so empty channels stay uncluttered.
    public var isReviewStatus: Bool { self == .inReview || self == .notApproved }
}

public enum ContentSort: String, CaseIterable, Sendable { case newest, oldest, views, title }
public enum ContentVisibility: String, CaseIterable, Sendable { case all, `public`, `private` }
/// Videos or Shorts (the server's one Short rule, the `is_short` column).
public enum ContentType: String, CaseIterable, Sendable { case all, videos, shorts }

/// Length bands of the Videos filter, as the server cuts them: under 4 minutes, 4 to 20, over 20.
public enum ContentDuration: String, CaseIterable, Sendable {
    case all, short, medium, long
    public static let mediumMinutes = 4
    public static let longMinutes = 20
}

/// Uploaded within the last N days (`uploaded`, api-videos `UPLOADED_WITHIN_DAYS`).
public enum ContentUploaded: String, CaseIterable, Sendable {
    case all
    case week = "7d", month = "30d", quarter = "90d", year = "365d"
}

/// Why a video needs the creator (shared-types `STUDIO_ATTENTION_REASONS`), in the order a row lists them: the most
/// blocking first.
public enum StudioAttentionReason: String, CaseIterable, Sendable, Codable {
    case failed
    case notApproved = "not_approved"
    case stuck, delivery
    case captionFailed = "caption_failed"
    case placeholderTitle = "placeholder_title"
    case missingThumbnail = "missing_thumbnail"
    case thumbnailMismatch = "thumbnail_mismatch"
    case duplicate
}

/// A soft-deleted video in Recently deleted (`GET /api/channels/:id/content/deleted`).
public struct DeletedVideo: Identifiable, Hashable, Sendable, Decodable {
    public enum Status: String, Sendable, Decodable { case deleted, queued, purging, purged }

    /// Days a deleted video can be restored before the cleanup erases it (server rule, shown in copy).
    public static let restoreDays = 30

    public var id: String
    public var title: String
    public var deletedAt: Date?
    /// When the hourly cleanup erases it, unless restored first.
    public var purgeAfter: Date?
    public var status: Status

    public init(id: String, title: String, deletedAt: Date? = nil, purgeAfter: Date? = nil, status: Status = .deleted) {
        self.id = id
        self.title = title
        self.deletedAt = deletedAt
        self.purgeAfter = purgeAfter
        self.status = status
    }

    enum CodingKeys: String, CodingKey { case id, title, deletedAt, purgeAfter, status }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        deletedAt = try? c.decodeIfPresent(Date.self, forKey: .deletedAt)
        purgeAfter = try? c.decodeIfPresent(Date.self, forKey: .purgeAfter)
        status = (try? c.decodeIfPresent(Status.self, forKey: .status)) ?? .deleted
    }

    /// Restore is possible until permanent deletion starts.
    public var canRestore: Bool { status == .deleted || status == .queued }
}

/// Counts per Studio tab (`GET /api/channels/:id/content/summary`).
public typealias ContentCounts = [StudioStatus: Int]

/// The whole summary: counts per status, and the two counts a newer server adds. `nil` means the server does not
/// know that view yet (it predates it), so Studio leaves it out rather than send a parameter the server would ignore.
public struct ContentSummary: Hashable, Sendable {
    public var counts: ContentCounts
    /// Every video that is not deleted (`all`, the sum of the statuses).
    public var all: Int?
    /// Videos with a problem the creator can act on, whatever their status (`needs_attention`).
    public var needsAttention: Int?
    /// Videos with an open duplicate group in the channel, whatever their status (`duplicates`).
    public var duplicates: Int?

    public init(counts: ContentCounts = [:], all: Int? = nil, needsAttention: Int? = nil, duplicates: Int? = nil) {
        self.counts = counts
        self.all = all
        self.needsAttention = needsAttention
        self.duplicates = duplicates
    }

    /// The raw `counts` object: status keys, `needs_attention` and `duplicates`; unknown keys are ignored.
    public init(raw: [String: Int]) {
        self.init(
            counts: Dictionary(
                uniqueKeysWithValues: raw.compactMap { key, value in StudioStatus(rawValue: key).map { ($0, value) } }),
            all: raw[ContentQuery.allStatus], needsAttention: raw[ContentQuery.needsAttentionStatus],
            duplicates: raw["duplicates"])
    }
}

/// One row of the Studio content list.
public struct StudioVideo: Identifiable, Hashable, Sendable, Decodable {
    public var id: String
    public var title: String
    public var titleLocalized: LocalizedText?
    public var description: String?
    public var descriptionLocalized: LocalizedText?
    public var thumbnailURL: URL?
    public var channelID: String?
    public var isPublic: Bool
    public var isDraft: Bool
    public var tags: [String]
    public var category: String?
    public var language: String?
    public var durationSeconds: Double?
    public var views: Int
    public var likes: Int
    public var comments: Int
    public var dateCreated: Date?
    public var uploadStatus: String?
    public var studioStatus: StudioStatus?
    public var failureKind: String?
    public var scheduledPublishDate: Date?
    /// Why it needs the creator, most blocking first; empty when nothing does or the server predates it.
    public var attention: [StudioAttentionReason]
    /// The open duplicate group it is in, so its Duplicate reason opens that review.
    public var duplicateGroupID: String?
    /// A title suggested from its captions waits for review (the web's "Has title suggestion").
    public var captionTitleReady: Bool

    /// The name of the file it was first uploaded with, when the API keeps it ("Look for" when uploading it again).
    public var originalFilename: String?
    /// That file's size in bytes, when the API keeps it (a picked file is compared with it).
    public var fileSize: Int64?
    /// What fixes a failed video (`processingFailure.recovery`): "process_again", "upload_again" or "contact_team".
    public var failureRecovery: String?
    /// Why it failed (`processingFailure.reason`), a code of ``failureReasons`` or a newer one.
    public var failureReason: String?
    /// Its channels are named without links or Subscribe.
    public var madeForKids = false

    enum CodingKeys: String, CodingKey {
        case id, title, titleLocalized, description, descriptionLocalized, isPublic, isDraft, tags, category, language
        case views, dateCreated, uploadStatus, studioStatus, failureKind, scheduledPublishDate, attention, captionTitleReady
        case originalFilename, fileSize, processingFailure, madeForKids
        case duplicateGroupID = "duplicateGroupId"
        case thumbnailURL = "thumbnailUrl"
        case channelID = "channelId"
        case durationSeconds = "duration"
        case likes = "likesCount"
        case comments = "commentsCount"
    }

    public init(
        id: String, title: String, titleLocalized: LocalizedText? = nil, description: String? = nil,
        descriptionLocalized: LocalizedText? = nil, thumbnailURL: URL? = nil, channelID: String? = nil, isPublic: Bool = true,
        isDraft: Bool = false, tags: [String] = [], category: String? = nil, language: String? = nil,
        durationSeconds: Double? = nil, views: Int = 0, likes: Int = 0, comments: Int = 0, dateCreated: Date? = nil,
        uploadStatus: String? = "ready", studioStatus: StudioStatus? = .published, failureKind: String? = nil,
        scheduledPublishDate: Date? = nil, attention: [StudioAttentionReason] = [], duplicateGroupID: String? = nil,
        captionTitleReady: Bool = false, originalFilename: String? = nil, fileSize: Int64? = nil,
        failureRecovery: String? = nil, failureReason: String? = nil
    ) {
        self.id = id
        self.title = title
        self.titleLocalized = titleLocalized
        self.description = description
        self.descriptionLocalized = descriptionLocalized
        self.thumbnailURL = thumbnailURL
        self.channelID = channelID
        self.isPublic = isPublic
        self.isDraft = isDraft
        self.tags = tags
        self.category = category
        self.language = language
        self.durationSeconds = durationSeconds
        self.views = views
        self.likes = likes
        self.comments = comments
        self.dateCreated = dateCreated
        self.uploadStatus = uploadStatus
        self.studioStatus = studioStatus
        self.failureKind = failureKind
        self.scheduledPublishDate = scheduledPublishDate
        self.attention = attention
        self.duplicateGroupID = duplicateGroupID
        self.captionTitleReady = captionTitleReady
        self.originalFilename = originalFilename
        self.fileSize = fileSize
        self.failureRecovery = failureRecovery
        self.failureReason = failureReason
    }

    private struct ProcessingFailure: Decodable { var reason, recovery: String? }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        titleLocalized = try? c.decodeIfPresent(LocalizedText.self, forKey: .titleLocalized)
        description = try c.decodeIfPresent(String.self, forKey: .description)
        descriptionLocalized = try? c.decodeIfPresent(LocalizedText.self, forKey: .descriptionLocalized)
        thumbnailURL = try? c.decodeIfPresent(URL.self, forKey: .thumbnailURL)
        channelID = try c.decodeIfPresent(String.self, forKey: .channelID)
        madeForKids = (try? c.decodeIfPresent(Bool.self, forKey: .madeForKids)) ?? false
        isPublic = try c.decodeIfPresent(Bool.self, forKey: .isPublic) ?? true
        isDraft = try c.decodeIfPresent(Bool.self, forKey: .isDraft) ?? false
        // Older records store tags as a comma-separated string.
        if let list = try? c.decodeIfPresent([String].self, forKey: .tags) {
            tags = TagRules.cleaned(list)
        } else if let text = try? c.decodeIfPresent(String.self, forKey: .tags) {
            tags = TagRules.cleaned(text.split(separator: ",").map(String.init))
        } else {
            tags = []
        }
        category = try? c.decodeIfPresent(String.self, forKey: .category)
        language = try? c.decodeIfPresent(String.self, forKey: .language)
        durationSeconds = try? c.decodeIfPresent(Double.self, forKey: .durationSeconds)
        views = (try? c.decodeIfPresent(Int.self, forKey: .views)) ?? 0
        likes = (try? c.decodeIfPresent(Int.self, forKey: .likes)) ?? 0
        comments = (try? c.decodeIfPresent(Int.self, forKey: .comments)) ?? 0
        dateCreated = try? c.decodeIfPresent(Date.self, forKey: .dateCreated)
        uploadStatus = try? c.decodeIfPresent(String.self, forKey: .uploadStatus)
        studioStatus = try? c.decodeIfPresent(StudioStatus.self, forKey: .studioStatus)
        failureKind = try? c.decodeIfPresent(String.self, forKey: .failureKind)
        scheduledPublishDate = try? c.decodeIfPresent(Date.self, forKey: .scheduledPublishDate)
        // A reason this app does not know yet is left out, not a failure of the whole row.
        let reasons = (try? c.decodeIfPresent([String].self, forKey: .attention)) ?? []
        attention = reasons.compactMap(StudioAttentionReason.init(rawValue:))
        duplicateGroupID = try? c.decodeIfPresent(String.self, forKey: .duplicateGroupID)
        captionTitleReady = (try? c.decodeIfPresent(Bool.self, forKey: .captionTitleReady)) == true
        let name = (try? c.decodeIfPresent(String.self, forKey: .originalFilename))?.trimmingCharacters(in: .whitespaces)
        originalFilename = name?.isEmpty == false ? name : nil
        let size =
            (try? c.decodeIfPresent(Int64.self, forKey: .fileSize))
            ?? (try? c.decodeIfPresent(Double.self, forKey: .fileSize)).map { Int64($0) }
        fileSize = size.flatMap { $0 > 0 ? $0 : nil }
        let failure = try? c.decodeIfPresent(ProcessingFailure.self, forKey: .processingFailure)
        failureRecovery = failure?.recovery
        failureReason = failure?.reason
    }

    /// A failed upload whose only fix is sending the file again (Studio's "Upload again", as on the web and Desktop).
    public var needsUploadAgain: Bool {
        failureKind == "upload" && failureRecovery == "upload_again" && (studioStatus ?? .failed) == .failed
    }

    /// The reasons of the web's `VIDEO_FAILURE_REASONS`; the apps have words for each.
    public static let failureReasons = [
        "audio_only", "half_written", "unreadable", "colour_unsupported", "too_long", "source_changed", "source_missing",
        "upload_missing", "container_start_failed", "capacity_full", "container_refused", "source_not_ready", "launch_lost",
        "container_stopped", "container_restarted", "attempt_timeout", "container_silent", "upload_failed", "start_failed",
        "stalled", "no_video_stream", "encode_failed", "bunny_failed", "unknown",
    ]

    /// What a failed video can be asked to do again without its file.
    public enum FailureRetry: Sendable { case processAgain, publishAgain }

    public var failureRetry: FailureRetry? {
        guard (studioStatus ?? .failed) == .failed else { return nil }
        if failureKind == "publish" { return .publishAgain }
        return failureKind == "upload" && failureRecovery == "process_again" ? .processAgain : nil
    }

    public func displayTitle(_ language: AppLanguage) -> String {
        titleLocalized?.value(for: language, fallback: title) ?? title
    }
}

/// What the server did when asked to process a failed video again.
public enum ReprocessOutcome: String, Decodable, Sendable {
    case queued, cooldown, teamReview = "team_review", uploadAgain = "upload_again", skipped, unavailable
}

/// One page request of the Videos list, with the web Studio's parameters (`GET /api/channels/:id/content`).
public struct ContentQuery: Hashable, Sendable {
    /// The `status` value of the Needs attention view: every video with a problem, whatever its own status.
    public static let needsAttentionStatus = "needs_attention"
    /// The `status` value of every video that is not deleted, whatever its status.
    public static let allStatus = "all"

    public var status: StudioStatus
    /// Lists Needs attention instead of `status` (only for a server whose summary counts it).
    public var needsAttention: Bool
    /// Lists every status instead of `status` (only for a server whose summary counts `all`).
    public var allStatuses: Bool
    public var text: String
    public var visibility: ContentVisibility
    public var type: ContentType
    public var duration: ContentDuration
    public var uploaded: ContentUploaded
    /// A `VideoCategory` raw value; nil for any.
    public var category: String?
    /// A `VideoLanguage` raw value; nil for any.
    public var language: String?
    public var hasTitleSuggestion: Bool
    /// Only videos with an open duplicate group.
    public var duplicates: Bool
    public var sort: ContentSort
    public var limit: Int

    public init(
        status: StudioStatus = .published, needsAttention: Bool = false, allStatuses: Bool = false, text: String = "",
        visibility: ContentVisibility = .all, type: ContentType = .all, duration: ContentDuration = .all,
        uploaded: ContentUploaded = .all, category: String? = nil, language: String? = nil, hasTitleSuggestion: Bool = false,
        duplicates: Bool = false, sort: ContentSort = .newest, limit: Int = 30
    ) {
        self.status = status
        self.needsAttention = needsAttention
        self.allStatuses = allStatuses
        self.text = text
        self.visibility = visibility
        self.type = type
        self.duration = duration
        self.uploaded = uploaded
        self.category = category
        self.language = language
        self.hasTitleSuggestion = hasTitleSuggestion
        self.duplicates = duplicates
        self.sort = sort
        self.limit = limit
    }

    /// The `status` parameter: a video status, or one of the two views.
    public var statusValue: String {
        needsAttention ? Self.needsAttentionStatus : allStatuses ? Self.allStatus : status.rawValue
    }

    /// The query string, as the web sends it: a filter at its default is left out.
    public var queryItems: [URLQueryItem] {
        var items = [
            URLQueryItem(name: "status", value: statusValue),
            URLQueryItem(name: "sort", value: sort.rawValue), URLQueryItem(name: "limit", value: String(limit)),
        ]
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { items.append(URLQueryItem(name: "q", value: String(trimmed.prefix(200)))) }
        if visibility != .all { items.append(URLQueryItem(name: "visibility", value: visibility.rawValue)) }
        if type != .all { items.append(URLQueryItem(name: "type", value: type.rawValue)) }
        if duration != .all { items.append(URLQueryItem(name: "duration", value: duration.rawValue)) }
        if uploaded != .all { items.append(URLQueryItem(name: "uploaded", value: uploaded.rawValue)) }
        if let category, !category.isEmpty { items.append(URLQueryItem(name: "category", value: category)) }
        if let language, !language.isEmpty { items.append(URLQueryItem(name: "language", value: language)) }
        if hasTitleSuggestion { items.append(URLQueryItem(name: "hasTitleSuggestion", value: "true")) }
        if duplicates { items.append(URLQueryItem(name: "duplicates", value: "true")) }
        return items
    }
}

public struct ContentPage: Hashable, Sendable {
    public var items: [StudioVideo]
    public var cursor: String?

    public init(items: [StudioVideo], cursor: String?) {
        self.items = items
        self.cursor = cursor
    }
}

/// Fields a single-video edit can change. `nil` leaves a field as it is.
public struct VideoEdit: Hashable, Sendable, Encodable {
    public var title: String?
    public var description: String?
    public var isPublic: Bool?
    public var category: String?
    public var tags: [String]?
    public var language: String?

    public init(
        title: String? = nil, description: String? = nil, isPublic: Bool? = nil, category: String? = nil,
        tags: [String]? = nil, language: String? = nil
    ) {
        self.title = title
        self.description = description
        self.isPublic = isPublic
        self.category = category
        self.tags = tags
        self.language = language
    }
}

/// Changes applied to many videos at once (`POST /api/videos/bulk-update`).
public struct BulkChanges: Hashable, Sendable, Encodable {
    public var isPublic: Bool?
    public var category: String?
    public var addTags: [String]?
    public var removeTags: [String]?
    /// The whole list, in place of the one each video has. Not together with the other two.
    public var replaceTags: [String]?

    public init(
        isPublic: Bool? = nil, category: String? = nil, addTags: [String]? = nil, removeTags: [String]? = nil,
        replaceTags: [String]? = nil
    ) {
        self.isPublic = isPublic
        self.category = category
        self.addTags = addTags
        self.removeTags = removeTags
        self.replaceTags = replaceTags
    }

    public var isEmpty: Bool {
        isPublic == nil && category == nil && (addTags ?? []).isEmpty && (removeTags ?? []).isEmpty
            && (replaceTags ?? []).isEmpty
    }
}

/// Per-video outcome of a bulk action.
public struct BulkResult: Hashable, Sendable {
    public struct Item: Hashable, Sendable {
        public var videoID: String
        public var success: Bool
        public var error: String?

        public init(videoID: String, success: Bool, error: String? = nil) {
            self.videoID = videoID
            self.success = success
            self.error = error
        }
    }

    public var items: [Item]
    public init(items: [Item]) { self.items = items }
    public var succeeded: Int { items.filter(\.success).count }
    public var failed: [Item] { items.filter { !$0.success } }
}
