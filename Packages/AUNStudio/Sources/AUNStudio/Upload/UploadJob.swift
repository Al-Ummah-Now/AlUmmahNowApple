import AUNCoreBridge
import Foundation

/// One file on its way to a channel. Saved to disk after every step, so uploads resume after a relaunch.
public struct UploadJob: Identifiable, Hashable, Sendable, Codable {
    public enum State: String, Hashable, Sendable, Codable {
        case waiting, preparing, uploading, finishing, done, failed, paused
    }

    /// Pre-encoded renditions of this file (D11). Anything but `ready` means the server encodes as usual.
    public enum PreEncodeState: String, Hashable, Sendable, Codable {
        case running
        /// Sent; the server verifies them before use.
        case ready
        /// Cancelled, or the server had already started encoding.
        case skipped
        case failed
    }

    public enum Invitations: Hashable, Sendable, Codable {
        /// The channels the server would not invite; the others were.
        case sent(refused: [CollaborationChannel])
        case failed
    }

    public let id: UUID
    /// Older saved jobs have no timestamp; their saved order breaks ties during restoration.
    public var createdAt: Date?
    public let batchID: UUID
    public let index: Int
    /// The file to send: a copy in the app's container (iOS) or the picked file (Mac).
    public var file: URL
    /// Security-scoped bookmark of a picked file on the Mac.
    public var bookmark: Data?
    /// Studio made the copy and deletes it when done.
    public var ownsFile: Bool
    public var fileName: String
    public var fileSize: Int64
    public var mimeType: String
    public var title: String
    public var settings: UploadSettings
    public var channelID: String
    public var accountID: String

    public var state: State = .waiting
    /// L10n key of the last failure.
    public var failure: String?
    public var ticket: UploadTicket?
    public var uploadURL: URL?
    public var offset: Int64 = 0
    /// Bytes of the chunk in flight, for progress only.
    public var inFlight: Int64 = 0
    public var languageSet = false
    public var playlistsQueued = false
    public var completed = false
    public var scheduled = false
    /// What became of the channels to invite; nil until they were asked (optional so older saved queues decode).
    public var invitations: Invitations?
    /// Nil until pre-encoding starts (or when it was not asked for).
    public var preEncode: PreEncodeState?
    /// Progress of a running pre-encode, 0…1, and the rung being encoded (optional so older saved queues decode).
    public var preEncodeFraction: Double?
    public var preEncodeRung: String?
    /// Upload this file again into this existing (failed) video instead of creating a new one: its session comes from
    /// `upload/resume/{id}`, never from initiate, as Desktop and the web do; the video keeps its details.
    public var reuploadVideoID: String?

    public init(
        batchID: UUID, index: Int, file: URL, bookmark: Data? = nil, ownsFile: Bool, fileSize: Int64, mimeType: String,
        title: String, settings: UploadSettings, channelID: String, accountID: String
    ) {
        id = UUID()
        self.createdAt = Date()
        self.batchID = batchID
        self.index = index
        self.file = file
        self.bookmark = bookmark
        self.ownsFile = ownsFile
        fileName = file.lastPathComponent
        self.fileSize = fileSize
        self.mimeType = mimeType
        self.title = title
        self.settings = settings
        self.channelID = channelID
        self.accountID = accountID
    }

    public var videoID: String? { ticket?.videoID ?? reuploadVideoID }
    public var fraction: Double {
        guard fileSize > 0 else { return state == .done ? 1 : 0 }
        return min(1, Double(offset + inFlight) / Double(fileSize))
    }
    public var isActive: Bool { [.preparing, .uploading, .finishing].contains(state) }
    public var scheduleDate: Date? { settings.scheduleDate(at: index) }

    // swiftlint:disable display_format
    /// Upload position within the batch, so playlists keep the batch's order.
    public var orderKey: String { "\(batchID.uuidString.lowercased())-\(String(format: "%04d", index))" }
    // swiftlint:enable display_format

    /// What initiate sends: a scheduled video stays private until its time; a draft is always private.
    public var initiation: UploadInitiation {
        let tags = TagRules.cleaned(settings.tags)
        let description = settings.description.trimmingCharacters(in: .whitespacesAndNewlines)
        return UploadInitiation(
            title: title, description: description.isEmpty ? nil : description, fileSize: fileSize, mimeType: mimeType,
            isPublic: settings.visibility == .public && scheduleDate == nil,
            isDraft: settings.visibility == .draft ? true : nil,
            tags: tags.isEmpty ? nil : tags.joined(separator: ","), category: settings.category?.rawValue)
    }
}

/// Saves the queue as JSON in Application Support.
struct UploadStore: Sendable {
    let url: URL

    static func live() -> UploadStore {
        let directory = URL.applicationSupportDirectory.appending(path: "Studio", directoryHint: .isDirectory)
        return UploadStore(url: directory.appending(path: "uploads.json"))
    }

    /// Where Studio keeps copies of picked videos until they are uploaded.
    static var filesDirectory: URL {
        URL.applicationSupportDirectory.appending(path: "Studio/Uploads", directoryHint: .isDirectory)
    }

    func load() -> [UploadJob] { (try? read()) ?? [] }

    /// Throws when there is a saved queue that can't be read: it must not be taken for an empty one.
    func read() throws -> [UploadJob] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try JSONDecoder().decode([UploadJob].self, from: Data(contentsOf: url))
    }

    /// Where the copies of picked videos are, beside the saved queue.
    var copies: URL { url.deletingLastPathComponent().appending(path: "Uploads", directoryHint: .isDirectory) }

    /// False when the queue could not be written.
    @discardableResult
    func save(_ jobs: [UploadJob]) -> Bool {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(jobs).write(
                to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return true
        } catch {
            AUNLog.studio.error("Saving the upload queue failed: \(error)")
            return false
        }
    }
}
