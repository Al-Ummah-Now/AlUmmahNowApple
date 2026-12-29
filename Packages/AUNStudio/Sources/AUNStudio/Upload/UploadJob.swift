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
    /// The most bytes the server was known to have. What is shown never goes back below it.
    var reached: Int64?
    /// The last day to finish, as the server said it last; nil when nothing is removed (`UploadDay`).
    var finishBy: String?
    /// The picked file as it was when the upload began, to know it again.
    var fileHash: String?
    var fileModified: Date?
    /// When the channel can take videos again, after a refusal that said so.
    var retryAt: Date?
    /// The next try asks for a new session: the last one ended.
    var asksSession: Bool?
    /// The server has the upload of another file, and this one has none of its own yet: what the server still has is not gone
    /// on with, whatever its size.
    var startsOver: Bool?
    /// The publish time passed before the video was there: it is private until a new one is chosen.
    var timePassed: Bool?
    /// The new one, in place of the form's.
    var publishAt: Date?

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
    /// How much of the file the server has. Bytes on their way do not count: a break could still lose them.
    public var fraction: Double {
        if completed || state == .done { return 1 }
        guard fileSize > 0 else { return 0 }
        return min(1, Double(max(offset, reached ?? 0)) / Double(fileSize))
    }
    /// `fraction` in whole percents, rounded down: 100% is a promise.
    public var savedFraction: Double { (fraction * 100).rounded(.down) / 100 }
    public var isActive: Bool { [.preparing, .uploading, .finishing].contains(state) }
    public var scheduleDate: Date? { publishAt ?? settings.scheduleDate(at: index) }
    var needsPublishTime: Bool { timePassed == true }
    /// Uploaded, and nothing left to do for the person.
    var isFinished: Bool { state == .done && !needsPublishTime }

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
            tags: tags.isEmpty ? nil : tags.joined(separator: ","), category: settings.category?.rawValue,
            fingerprint: fileHash.map {
                UploadFingerprint(name: sentName, size: fileSize, lastModified: mark, hash: $0)
            })
    }

    /// The file's name as the server gets it, in the fingerprint and with the upload: it takes two names for two files.
    var sentName: String { String(fileName.prefix(200)) }
    var uploadedFile: UploadedFile { UploadedFile(name: sentName, size: fileSize, hash: fileHash) }

    /// Stands for the file's date in the fingerprint and is this upload's own: asked again, the first request finds the
    /// video it made; the same file picked a second time gets a new one, as before.
    private var mark: Int64 {
        let bytes = id.uuid
        let own = Int64(bytes.0) << 16 | Int64(bytes.1) << 8 | Int64(bytes.2)
        return Int64((createdAt ?? .distantPast).timeIntervalSince1970.clamped(to: 0...4e9) * 1000) + own
    }
}

extension Comparable {
    fileprivate func clamped(to range: ClosedRange<Self>) -> Self { min(max(self, range.lowerBound), range.upperBound) }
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
