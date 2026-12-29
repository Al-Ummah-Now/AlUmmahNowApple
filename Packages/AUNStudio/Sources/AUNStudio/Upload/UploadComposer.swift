import AUNCoreBridge
import Foundation
import Observation
import UniformTypeIdentifiers

enum StudioVideoFileTypes {
    static let matroskaExtension = "mkv"
    static let matroskaMIMEType = "video/x-matroska"
    static let allowed: [UTType] = [
        .movie,
        UTType(filenameExtension: matroskaExtension) ?? UTType(importedAs: "org.matroska.mkv", conformingTo: .movie),
    ]
}

/// A video picked for upload, before it joins the queue.
public struct PickedVideo: Identifiable, Hashable, Sendable {
    public let id = UUID()
    public var file: URL
    public var bookmark: Data?
    public var ownsFile: Bool
    public var fileSize: Int64
    public var mimeType: String
    /// A title typed for this file only; otherwise the pattern decides.
    public var titleOverride: String?
    /// The account it was picked under.
    var accountID: String?

    public var fileName: String { file.lastPathComponent }

    /// Reads size and type; nil when the file is not a video.
    public static func make(file: URL, ownsFile: Bool, bookmark: Data? = nil) -> PickedVideo? {
        let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        guard size > 0 else { return nil }
        let ext = file.pathExtension.lowercased()
        let mime: String
        if ext == StudioVideoFileTypes.matroskaExtension {
            mime = StudioVideoFileTypes.matroskaMIMEType
        } else {
            guard let type = UTType(filenameExtension: ext), type.conforms(to: .movie) || type.conforms(to: .video) else {
                return nil
            }
            mime = type.preferredMIMEType.flatMap { $0.hasPrefix("video/") ? $0 : nil } ?? "video/mp4"
        }
        return PickedVideo(file: file, bookmark: bookmark, ownsFile: ownsFile, fileSize: size, mimeType: mime)
    }
}

/// The upload form: picked files and the values set for all of them.
@MainActor @Observable
public final class UploadComposer {
    public var files: [PickedVideo] = []
    public var settings = UploadSettings()
    public var scheduleEnabled = false {
        didSet { if scheduleEnabled, settings.scheduleAt == nil { settings.scheduleAt = Self.earliestSchedule() } }
    }
    let tags = TagFieldModel()
    public private(set) var playlists: [StudioPlaylist] = []
    public private(set) var playlistsFailed = false
    public private(set) var playlistsLoading = false
    /// The server refuses a publish time less than 5 minutes ahead; the form asks for 10.
    public static let minimumLead: TimeInterval = 10 * 60

    /// The account that is picking now.
    var accountID: String?
    private(set) var pickGeneration = UUID()
    private struct Draft {
        var files: [PickedVideo] = []
        var settings = UploadSettings()
        var scheduleEnabled = false
        var tags: [String] = []
        var tagsText = ""
        var playlistChannel: String?
    }
    private var drafts: [String: Draft] = [:]
    private var playlistsTask: Task<Void, Never>?
    private var playlistsGeneration = 0
    private var playlistsChannelID: String?
    /// Every form of this process, to tell a picked copy from one nobody has any more.
    private static let forms = NSHashTable<UploadComposer>.weakObjects()
    static var pickedFiles: [URL] { forms.allObjects.flatMap { $0.allFiles.map(\.file) } }

    private var allFiles: [PickedVideo] { files + drafts.values.flatMap(\.files) }

    public init() { Self.forms.add(self) }

    /// Isolates staged files and resets channel-scoped playlists when the active account changes.
    func switchAccount(to nextAccountID: String?) {
        guard nextAccountID == nil || nextAccountID != accountID else { return }
        if nextAccountID == nil, let previous = accountID {
            discard(of: previous)
            return
        }
        if let previous = accountID {
            drafts[previous] = Draft(
                files: files, settings: settings, scheduleEnabled: scheduleEnabled,
                tags: tags.tags, tagsText: tags.text, playlistChannel: playlistsChannelID)
        }
        resetPlaylists()
        pickGeneration = UUID()
        accountID = nextAccountID
        restore(nextAccountID.flatMap { drafts.removeValue(forKey: $0) } ?? Draft())
    }

    private func restore(_ draft: Draft) {
        files = draft.files
        settings = draft.settings
        scheduleEnabled = draft.scheduleEnabled
        tags.reset(tags: draft.tags, text: draft.tagsText)
        playlistsChannelID = draft.playlistChannel
    }

    private func resetPlaylists() {
        playlistsTask?.cancel()
        playlistsTask = nil
        playlistsGeneration += 1
        playlistsChannelID = nil
        playlists = []
        playlistsFailed = false
        playlistsLoading = false
        settings.playlistIDs = []
        settings.collaborators = []
    }

    /// Drops what an account that left this device had picked and not sent, with its copies.
    func discard(of accountID: String) {
        let removedFromActive = files.filter { $0.accountID == accountID }
        let removedFromStash = drafts.removeValue(forKey: accountID)?.files ?? []
        for file in removedFromActive + removedFromStash where file.ownsFile {
            do {
                try FileManager.default.removeItem(at: file.file)
            } catch {
                AUNLog.studio.error("Removing a picked copy failed: \(error)")
            }
        }
        files.removeAll { $0.accountID == accountID }
        if self.accountID == accountID {
            self.accountID = nil
            pickGeneration = UUID()
            resetPlaylists()
            restore(Draft())
        }
    }

    /// The time offered first: a full hour, 30 to 90 minutes ahead, so there is time left to save it.
    public static func earliestSchedule(from now: Date = Date()) -> Date {
        let start = now.addingTimeInterval(90 * 60)
        let hour = Calendar.current.dateInterval(of: .hour, for: start)?.start ?? start
        return hour
    }

    func add(_ picked: [PickedVideo], from generation: UUID?) {
        guard accountID != nil, generation == pickGeneration else {
            for file in picked where file.ownsFile { try? FileManager.default.removeItem(at: file.file) }
            return
        }
        add(picked)
    }

    public func add(_ picked: [PickedVideo]) {
        let known = Set(files.map(\.file))
        files += picked.filter { !known.contains($0.file) }.map { file in
            var file = file
            file.accountID = accountID
            return file
        }
    }

    public func remove(_ id: UUID) {
        if let file = files.first(where: { $0.id == id }), file.ownsFile { try? FileManager.default.removeItem(at: file.file) }
        files.removeAll { $0.id == id }
    }

    struct PlaylistRequest: Equatable {
        let generation: UUID
        let accountID: String
        let channelID: String
    }

    func playlistRequest(channelID: String?) -> PlaylistRequest? {
        guard let accountID, let channelID else { return nil }
        return PlaylistRequest(generation: pickGeneration, accountID: accountID, channelID: channelID)
    }

    public func loadPlaylists(channelID: String, studio: any StudioServicing) async {
        guard let expectedAccount = accountID else { return }
        if playlistsChannelID == channelID, let playlistsTask { return await playlistsTask.value }
        playlistsTask?.cancel()
        playlistsGeneration += 1
        let generation = playlistsGeneration
        if playlistsChannelID != channelID {
            playlists = []
            settings.playlistIDs = []
            settings.collaborators = []
            playlistsChannelID = channelID
        }
        playlistsLoading = true
        playlistsFailed = false
        let task = Task { [weak self] in
            guard let self else { return }
            defer {
                if playlistsGeneration == generation {
                    playlistsLoading = false
                    playlistsTask = nil
                }
            }
            do {
                let fetched = try await studio.playlists(channelID: channelID, accountID: expectedAccount)
                guard !Task.isCancelled, self.playlistsGeneration == generation, self.accountID == expectedAccount,
                    self.playlistsChannelID == channelID
                else { return }
                self.playlists = fetched
                self.playlistsFailed = false
                self.settings.playlistIDs = self.settings.playlistIDs.filter { id in fetched.contains { $0.id == id } }
            } catch is CancellationError {
                return
            } catch let error as CoreError where error == .cancelled {
                return
            } catch {
                guard !Task.isCancelled, self.playlistsGeneration == generation, self.accountID == expectedAccount,
                    self.playlistsChannelID == channelID
                else { return }
                self.playlistsFailed = true
            }
        }
        playlistsTask = task
        await task.value
    }

    public func togglePlaylist(_ id: String) {
        if let index = settings.playlistIDs.firstIndex(of: id) {
            settings.playlistIDs.remove(at: index)
        } else {
            settings.playlistIDs.append(id)
        }
    }

    public func title(at index: Int, channelName: String, language: AppLanguage, now: Date = Date()) -> String {
        guard files.indices.contains(index) else { return "" }
        if let custom = files[index].titleOverride?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            return custom
        }
        return TitlePattern.render(
            settings.titlePattern,
            .init(
                filename: files[index].fileName, index: index, firstEpisode: settings.firstEpisode, channelName: channelName,
                date: now, language: language))
    }

    /// Where tags for this form are looked for: the title only when it is one video's, the description they all share.
    func tagContext(channelName: String, language: AppLanguage) -> TagContext? {
        guard !files.isEmpty else { return nil }
        return TagContext(
            title: files.count == 1 ? title(at: 0, channelName: channelName, language: language) : "",
            description: settings.description)
    }

    /// Why the form cannot be sent yet, as an L10n key; nil when it can.
    public func problem(now: Date = Date()) -> String? {
        if files.isEmpty { return "studio.upload.problem.noFiles" }
        if scheduleEnabled, let date = settings.scheduleAt, date < now.addingTimeInterval(Self.minimumLead) {
            return "studio.upload.problem.scheduleSoon"
        }
        return nil
    }

    /// Turns the form into queue jobs and clears it.
    public func makeJobs(channel: StudioChannel, accountID: String, language: AppLanguage, now: Date = Date()) -> [UploadJob] {
        var values = settings
        tags.commit()
        values.tags = tags.tags
        if !scheduleEnabled { values.scheduleAt = nil }
        let batch = UUID()
        let channelName = channel.displayName(language)
        let jobs = files.enumerated().map { index, file in
            UploadJob(
                batchID: batch, index: index, file: file.file, bookmark: file.bookmark, ownsFile: file.ownsFile,
                fileSize: file.fileSize, mimeType: file.mimeType,
                title: title(at: index, channelName: channelName, language: language, now: now), settings: values,
                channelID: channel.id, accountID: accountID)
        }
        files = []
        tags.forgetSuggestions()
        // An invitation is for these videos, never for the next ones picked.
        settings.collaborators = []
        return jobs
    }
}
