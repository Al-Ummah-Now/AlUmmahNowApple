import AUNCoreBridge
import Foundation

/// Which list the Videos screen shows: one status, Needs attention (every video with a problem, whatever its status),
/// or Trash (Recently deleted). The web Studio's status menu (`VideosStatus`).
enum ContentList: Hashable, Sendable {
    /// Every video that is not deleted, whatever its status (owner 2026-12-15: the default).
    case all
    case status(StudioStatus)
    case needsAttention
    case trash

    var id: String {
        switch self {
        case .all: ContentQuery.allStatus
        case .status(let status): status.rawValue
        case .needsAttention: ContentQuery.needsAttentionStatus
        case .trash: "deleted"
        }
    }
}

/// The Videos filters, as the web Studio holds them (`lib/studio/filter-state.ts`): one value each, a filter at its
/// default is not set. Sort is not a filter (it orders what the filters leave), and neither are the status and the
/// search: they are never chips and never counted.
struct VideoFilters: Equatable, Sendable {
    enum Key: String, CaseIterable, Sendable {
        case visibility, type, duration, uploaded, category, language, duplicates, hasTitleSuggestion
    }

    var visibility: ContentVisibility = .all
    var type: ContentType = .all
    var duration: ContentDuration = .all
    var uploaded: ContentUploaded = .all
    var category: VideoCategory?
    var language: VideoLanguage?
    var duplicates = false
    var hasTitleSuggestion = false

    func isSet(_ key: Key) -> Bool {
        switch key {
        case .visibility: visibility != .all
        case .type: type != .all
        case .duration: duration != .all
        case .uploaded: uploaded != .all
        case .category: category != nil
        case .language: language != nil
        case .duplicates: duplicates
        case .hasTitleSuggestion: hasTitleSuggestion
        }
    }

    /// The filters that are set, in menu order: one removable chip each.
    var active: [Key] { Key.allCases.filter(isSet) }

    static func isToggle(_ key: Key) -> Bool { key == .duplicates || key == .hasTitleSuggestion }

    /// Each choice of a filter as its API value, "All" (the default) first. A yes/no filter is `""` or `"true"`.
    static func values(_ key: Key) -> [String] {
        switch key {
        case .visibility: ContentVisibility.allCases.map(\.rawValue)
        case .type: ContentType.allCases.map(\.rawValue)
        case .duration: ContentDuration.allCases.map(\.rawValue)
        case .uploaded: ContentUploaded.allCases.map(\.rawValue)
        case .category: [""] + VideoCategory.allCases.map(\.rawValue)
        case .language: [""] + VideoLanguage.allCases.map(\.rawValue)
        case .duplicates, .hasTitleSuggestion: ["", "true"]
        }
    }

    /// The chosen value of a filter, as its API value.
    func value(_ key: Key) -> String {
        switch key {
        case .visibility: visibility.rawValue
        case .type: type.rawValue
        case .duration: duration.rawValue
        case .uploaded: uploaded.rawValue
        case .category: category?.rawValue ?? ""
        case .language: language?.rawValue ?? ""
        case .duplicates: duplicates ? "true" : ""
        case .hasTitleSuggestion: hasTitleSuggestion ? "true" : ""
        }
    }

    /// Chooses a value; an unknown one reads as the default, as the web's parser does.
    mutating func set(_ key: Key, _ value: String) {
        switch key {
        case .visibility: visibility = ContentVisibility(rawValue: value) ?? .all
        case .type: type = ContentType(rawValue: value) ?? .all
        case .duration: duration = ContentDuration(rawValue: value) ?? .all
        case .uploaded: uploaded = ContentUploaded(rawValue: value) ?? .all
        case .category: category = VideoCategory(rawValue: value)
        case .language: language = VideoLanguage(rawValue: value)
        case .duplicates: duplicates = value == "true"
        case .hasTitleSuggestion: hasTitleSuggestion = value == "true"
        }
    }

    /// A tap on a choice: picks it, or, when it is already the choice, puts the filter back to All (owner 2026-12-15:
    /// any selected filter can be deselected by tapping it again).
    mutating func toggle(_ key: Key, _ value: String) {
        if self.value(key) == value { clear(key) } else { set(key, value) }
    }

    /// What a chip's × does.
    mutating func clear(_ key: Key) {
        let none = VideoFilters()
        switch key {
        case .visibility: visibility = none.visibility
        case .type: type = none.type
        case .duration: duration = none.duration
        case .uploaded: uploaded = none.uploaded
        case .category: category = none.category
        case .language: language = none.language
        case .duplicates: duplicates = none.duplicates
        case .hasTitleSuggestion: hasTitleSuggestion = none.hasTitleSuggestion
        }
    }

    /// The page request for one list with these filters. Filters the server does not offer are never sent.
    func query(
        list: ContentList, text: String, sort: ContentSort, offered: Set<Key>, limit: Int = 30
    ) -> ContentQuery {
        func value<T>(_ key: Key, _ set: T, _ none: T) -> T { offered.contains(key) ? set : none }
        let status: StudioStatus = if case .status(let status) = list { status } else { .published }
        return ContentQuery(
            status: status, needsAttention: list == .needsAttention, allStatuses: list == .all, text: text,
            visibility: value(.visibility, visibility, .all), type: value(.type, type, .all),
            duration: value(.duration, duration, .all), uploaded: value(.uploaded, uploaded, .all),
            category: value(.category, category?.rawValue, nil), language: value(.language, language?.rawValue, nil),
            hasTitleSuggestion: value(.hasTitleSuggestion, hasTitleSuggestion, false),
            duplicates: value(.duplicates, duplicates, false), sort: sort, limit: limit)
    }
}

/// Where each Needs attention reason is fixed (the web's `attentionHref`): the list that holds the recovery action,
/// the video's own edit sheet, or the channel's duplicates review.
enum AttentionTarget: Equatable {
    case list(ContentList)
    case edit
    case duplicates

    init(_ reason: StudioAttentionReason) {
        switch reason {
        // Upload again / Process again live on the Failed list.
        case .failed: self = .list(.status(.failed))
        // Appeal and Resubmit live on the Not approved list.
        case .notApproved: self = .list(.status(.notApproved))
        // Processing shows the transcode step.
        case .stuck: self = .list(.status(.processing))
        case .duplicate: self = .duplicates
        // Title, thumbnail, captions and playback are fixed from the video itself.
        case .captionFailed, .placeholderTitle, .missingThumbnail, .thumbnailMismatch, .delivery: self = .edit
        }
    }
}
