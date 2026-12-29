import CryptoKit
import Foundation

/// Video categories, the fixed list shared with the web (`VideoCategory`).
public enum VideoCategory: String, CaseIterable, Sendable, Codable {
    case quranRecitation = "quran_recitation", quranTafsir = "quran_tafsir", hadithStudies = "hadith_studies"
    case islamicHistory = "islamic_history", fiqh, aqeedah, dawah, khutbah
    case islamicLectures = "islamic_lectures", islamicNasheed = "islamic_nasheed", islamicKids = "islamic_kids"
    case islamicNews = "islamic_news", hajjUmrah = "hajj_umrah", ramadan, islamicLifestyle = "islamic_lifestyle"
}

/// Languages the server accepts for a video.
public enum VideoLanguage: String, CaseIterable, Sendable, Codable { case en, ar, ur, fr }

/// Who can see a new upload.
public enum UploadVisibility: String, CaseIterable, Sendable, Codable {
    case `public`, `private`, draft
}

/// A playlist of a channel (`GET /api/channels/:id/playlists`).
public struct StudioPlaylist: Identifiable, Hashable, Sendable, Codable {
    public var id: String
    public var title: String
    /// English and Arabic names, edited together (AlUmmahNow#833). Older playlists have none.
    public var titleLocalized: LocalizedText?
    public var description: String?
    public var descriptionLocalized: LocalizedText?
    public var isPublic: Bool
    /// Link-only (Unlisted): not public, yet anyone with the link can open it, so it can be shared.
    public var isUnlisted: Bool

    public init(
        id: String, title: String, titleLocalized: LocalizedText? = nil, description: String? = nil,
        descriptionLocalized: LocalizedText? = nil, isPublic: Bool = true, isUnlisted: Bool = false
    ) {
        self.id = id
        self.title = title
        self.titleLocalized = titleLocalized
        self.description = description
        self.descriptionLocalized = descriptionLocalized
        self.isPublic = isPublic
        self.isUnlisted = isUnlisted
    }

    enum CodingKeys: String, CodingKey {
        case id, title, titleLocalized, description, descriptionLocalized, isPublic, isUnlisted
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        titleLocalized = try? c.decodeIfPresent(LocalizedText.self, forKey: .titleLocalized)
        description = try? c.decodeIfPresent(String.self, forKey: .description)
        descriptionLocalized = try? c.decodeIfPresent(LocalizedText.self, forKey: .descriptionLocalized)
        isPublic = try c.decodeIfPresent(Bool.self, forKey: .isPublic) ?? true
        isUnlisted = (try? c.decodeIfPresent(Bool.self, forKey: .isUnlisted)) ?? false
    }

    /// The name in the app's language, else `title` (`localizedPlaylistText` on the web).
    public func displayTitle(_ language: AppLanguage) -> String {
        titleLocalized?.value(for: language, fallback: title) ?? title
    }

    public func displayDescription(_ language: AppLanguage) -> String? {
        descriptionLocalized?.value(for: language, fallback: description ?? "") ?? description
    }
}

/// The "set for all" values of an upload batch. Each file can still override its title.
public struct UploadSettings: Hashable, Sendable, Codable {
    /// Title with tokens such as `{{filename}}` or `{{episode}}`; see `TitlePattern`.
    public var titlePattern: String
    public var description: String
    public var category: VideoCategory?
    public var language: VideoLanguage?
    public var visibility: UploadVisibility
    public var playlistIDs: [String]
    public var tags: [String]
    /// When set, the first video is published then, and each next one `scheduleIntervalMinutes` later.
    public var scheduleAt: Date?
    public var scheduleIntervalMinutes: Int
    /// `{{episode}}` of the first file.
    public var firstEpisode: Int
    /// Encode the server's renditions on this computer too (desktop Studio, D11). Off by default.
    public var preEncode: Bool
    /// The channels to invite to every video of the batch, in order.
    public var collaborators: [UploadCollaborator]

    public init(
        titlePattern: String = TitlePattern.defaultPattern, description: String = "", category: VideoCategory? = nil,
        language: VideoLanguage? = nil, visibility: UploadVisibility = .public, playlistIDs: [String] = [],
        tags: [String] = [], scheduleAt: Date? = nil, scheduleIntervalMinutes: Int = 0, firstEpisode: Int = 1,
        preEncode: Bool = false, collaborators: [UploadCollaborator] = []
    ) {
        self.titlePattern = titlePattern
        self.description = description
        self.category = category
        self.language = language
        self.visibility = visibility
        self.playlistIDs = playlistIDs
        self.tags = tags
        self.scheduleAt = scheduleAt
        self.scheduleIntervalMinutes = scheduleIntervalMinutes
        self.firstEpisode = firstEpisode
        self.preEncode = preEncode
        self.collaborators = collaborators
    }

    /// Queues saved before a setting existed decode with its default.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        titlePattern = try c.decode(String.self, forKey: .titlePattern)
        description = try c.decode(String.self, forKey: .description)
        category = try c.decodeIfPresent(VideoCategory.self, forKey: .category)
        language = try c.decodeIfPresent(VideoLanguage.self, forKey: .language)
        visibility = try c.decode(UploadVisibility.self, forKey: .visibility)
        playlistIDs = try c.decode([String].self, forKey: .playlistIDs)
        tags = try c.decode([String].self, forKey: .tags)
        scheduleAt = try c.decodeIfPresent(Date.self, forKey: .scheduleAt)
        scheduleIntervalMinutes = try c.decode(Int.self, forKey: .scheduleIntervalMinutes)
        firstEpisode = try c.decode(Int.self, forKey: .firstEpisode)
        preEncode = try c.decodeIfPresent(Bool.self, forKey: .preEncode) ?? false
        collaborators = try c.decodeIfPresent([UploadCollaborator].self, forKey: .collaborators) ?? []
    }

    /// The publish time of the file at `index`, or nil when not scheduled.
    public func scheduleDate(at index: Int) -> Date? {
        scheduleAt.map { $0.addingTimeInterval(Double(index * max(0, scheduleIntervalMinutes)) * 60) }
    }
}

/// Title tokens, in the web's `{{name}}` template syntax.
public enum TitlePattern {
    public static let defaultPattern = "{{filename}}"

    /// Tokens offered in the editor, in display order.
    public static let tokens = [
        "filename", "episode", "n", "channel_name", "date", "year", "month", "day", "weekday", "hijri_date", "hijri_year",
        "hijri_month",
    ]

    public struct Context: Sendable {
        public var filename: String
        /// Position in the batch, from 0.
        public var index: Int
        public var firstEpisode: Int
        public var channelName: String
        public var date: Date
        public var language: AppLanguage
        public var timeZone: TimeZone

        public init(
            filename: String, index: Int = 0, firstEpisode: Int = 1, channelName: String = "", date: Date = Date(),
            language: AppLanguage = .en, timeZone: TimeZone = .current
        ) {
            self.filename = filename
            self.index = index
            self.firstEpisode = firstEpisode
            self.channelName = channelName
            self.date = date
            self.language = language
            self.timeZone = timeZone
        }
    }

    /// Replaces every known token; unknown tokens stay as typed. Never returns an empty title.
    public static func render(_ pattern: String, _ context: Context) -> String {
        let base = (context.filename as NSString).deletingPathExtension
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = context.timeZone
        var hijri = Calendar(identifier: .islamicUmmAlQura)
        hijri.timeZone = context.timeZone
        // Dates and numbers have the title's own digits: ٠–٩ in Arabic (as on the website, Android and desktop),
        // 0–9 in English. The file's and the channel's name stay as they are.
        let locale = Locale(identifier: "\(context.language.rawValue)@numbers=latn")
        func digits(_ text: String) -> String {
            guard context.language == .ar else { return text }
            return String(
                String.UnicodeScalarView(
                    text.unicodeScalars.map { ("0"..."9").contains($0) ? Unicode.Scalar($0.value - 0x30 + 0x660) ?? $0 : $0 }))
        }
        let parts = gregorian.dateComponents([.year, .month, .day], from: context.date)
        let hijriParts = hijri.dateComponents([.year, .month, .day], from: context.date)
        // swiftlint:disable:next display_format
        func two(_ value: Int?) -> String { String(format: "%02d", value ?? 0) }
        func formatted(_ calendar: Calendar, _ template: String) -> String {
            let formatter = DateFormatter()  // swiftlint:disable:this display_format
            formatter.calendar = calendar
            formatter.locale = locale
            formatter.timeZone = context.timeZone
            formatter.setLocalizedDateFormatFromTemplate(template)
            return formatter.string(from: context.date)
        }
        let values: [String: String] = [
            "filename": base,
            "episode": digits(String(context.firstEpisode + context.index)),
            "n": digits(String(context.index + 1)),
            "channel_name": context.channelName,
            "date": digits("\(parts.year ?? 0)-\(two(parts.month))-\(two(parts.day))"),
            "year": digits(String(parts.year ?? 0)),
            "month": digits(two(parts.month)),
            "day": digits(two(parts.day)),
            "weekday": formatted(gregorian, "EEEE"),
            "hijri_date": digits(formatted(hijri, "d MMMM y")),
            "hijri_year": digits(String(hijriParts.year ?? 0)),
            "hijri_month": formatted(hijri, "MMMM"),
        ]
        var result = pattern
        for (token, value) in values { result = result.replacingOccurrences(of: "{{\(token)}}", with: value) }
        let trimmed = result.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? base : String(trimmed.prefix(200))
    }
}

/// What `POST /api/videos/upload/initiate` needs for one file.
public struct UploadInitiation: Hashable, Sendable, Encodable {
    public var title: String
    public var description: String?
    public var fileSize: Int64
    public var mimeType: String
    public var isPublic: Bool
    public var isDraft: Bool?
    /// Comma-separated, as the server stores them.
    public var tags: String?
    public var category: String?
    /// Tells the server that a repeated request is about the same upload: it answers with the video it already made.
    public var fingerprint: UploadFingerprint?

    public init(
        title: String, description: String?, fileSize: Int64, mimeType: String, isPublic: Bool, isDraft: Bool?,
        tags: String?, category: String?, fingerprint: UploadFingerprint? = nil
    ) {
        self.title = title
        self.description = description
        self.fileSize = fileSize
        self.mimeType = mimeType
        self.isPublic = isPublic
        self.isDraft = isDraft
        self.tags = tags
        self.category = category
        self.fingerprint = fingerprint
    }
}

/// The mark of a file in `upload/initiate`, as the website sends it (`lib/upload/fingerprint.ts`).
public struct UploadFingerprint: Hashable, Sendable, Codable {
    public var name: String
    public var size: Int64
    /// Milliseconds since 1970.
    public var lastModified: Int64
    /// SHA-256 (hex) of the first and the last MiB, or of the whole file when it is smaller than both.
    public var hash: String

    public init(name: String, size: Int64, lastModified: Int64, hash: String) {
        self.name = name
        self.size = size
        self.lastModified = lastModified
        self.hash = hash
    }

    /// The hash of the file at `url`; nil when it cannot be read.
    public static func hash(of url: URL, size: Int64) -> String? {
        let edge = 1 << 20
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        var hash = SHA256()
        do {
            let isShort = size <= Int64(2 * edge)
            hash.update(data: try file.read(upToCount: isShort ? 2 * edge : edge) ?? Data())
            if !isShort {
                try file.seek(toOffset: UInt64(size - Int64(edge)))
                hash.update(data: try file.read(upToCount: edge) ?? Data())
            }
        } catch {
            return nil
        }
        let digits = Array("0123456789abcdef")
        return String(hash.finalize().flatMap { [digits[Int($0 >> 4)], digits[Int($0 & 15)]] })
    }
}

/// The server's answer to initiate or resume: where and how to send the bytes.
public struct UploadTicket: Hashable, Sendable, Codable {
    public var videoID: String
    public var tusSessionID: String
    public var chunkSize: Int
    /// The least a piece should have on a slow or broken line; nil from a server that does not say.
    public var minChunkSize: Int?
    /// Set when the server reuses an earlier unfinished upload: resume at `/api/videos/tus/<id>`.
    public var tusUploadID: String?
    /// The size of that earlier upload's file (resume only): another size is another file, which starts a new upload.
    public var tusUploadFileSize: Int64?
    /// That file's name and `UploadFingerprint.hash`, when the server knows them.
    public var tusUploadFileName: String?
    public var tusUploadFileHash: String?
    /// The last day to finish, a date without a time ("2027-01-11"); nil when nothing is removed.
    public var finishBy: String?

    public init(
        videoID: String, tusSessionID: String, chunkSize: Int, tusUploadID: String? = nil, tusUploadFileSize: Int64? = nil
    ) {
        self.videoID = videoID
        self.tusSessionID = tusSessionID
        self.chunkSize = chunkSize
        self.tusUploadID = tusUploadID
        self.tusUploadFileSize = tusUploadFileSize
    }

    enum CodingKeys: String, CodingKey {
        case videoID = "videoId"
        case tusSessionID = "tusSessionId"
        case tusUploadID = "tusUploadId"
        case tusUploadFileSize
        case tusUploadFileName
        case tusUploadFileHash
        case chunkSize
        case minChunkSize
        case finishBy
    }
}

/// The last day to finish an upload, a date without a time ("2027-01-11"). Nil when nothing is removed.
public struct UploadFinishBy: Hashable, Sendable, Decodable {
    public var date: String?

    public init(date: String?) { self.date = date }

    enum CodingKeys: String, CodingKey { case date = "finishBy" }
}
