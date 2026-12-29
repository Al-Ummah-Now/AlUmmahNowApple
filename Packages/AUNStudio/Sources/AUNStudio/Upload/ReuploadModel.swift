import AUNCoreBridge
import Foundation
import Observation

/// "Upload again" for one failed video (as Desktop and the web): the creator picks the file, it is compared with the
/// video's original name and size (`ReuploadMatcher`) and a mismatch is warned about, never refused; the file then goes
/// through the same resumable queue as new uploads, into this same video (`UploadJob.reuploadVideoID`).
@MainActor @Observable
public final class ReuploadModel {
    public let video: StudioVideo
    public let channelID: String
    public let accountID: String
    /// What to look for in the picker: the original file name, else the title.
    public let lookFor: String
    /// `lookFor` is a file name (shown left to right in every language), not the title.
    public let lookForIsFileName: Bool
    public private(set) var picked: PickedVideo?
    public private(set) var check: ReuploadCheck?
    /// L10n key of what went wrong with the last pick.
    public var error: String?
    /// The last pick did not fit on the device: shown instead of [error].
    private(set) var noRoom: NotEnoughSpace?
    /// The job queued from here.
    public private(set) var jobID: UUID?

    /// A searched folder (Mac and iPad, Desktop's "Find file"): its video files and the search.
    public private(set) var folder: URL?
    public private(set) var folderFiles: [(url: URL, size: Int64)] = []
    public var query: String

    private let queue: UploadQueue

    public init(video: StudioVideo, channelID: String, accountID: String, language: AppLanguage, queue: UploadQueue) {
        self.video = video
        self.channelID = channelID
        self.accountID = accountID
        self.queue = queue
        jobID = Self.activeJob(for: video.id, accountID: accountID, in: queue.jobs)?.id
        let target = ReuploadMatcher.lookFor(video, language: language)
        lookFor = target.text
        lookForIsFileName = target.isFileName
        query = ReuploadMatcher.initialQuery(video, language: language)
    }

    /// The queue's job of this video's file: the one queued from here, else one still going from before.
    public var job: UploadJob? {
        if let jobID, let job = queue.jobs.first(where: { $0.id == jobID }) { return job }
        return Self.activeJob(for: video.id, accountID: accountID, in: queue.jobs)
    }

    /// A job going back into `videoID` that has not ended (done jobs of before are not this upload).
    public static func activeJob(for videoID: String, accountID: String?, in jobs: [UploadJob]) -> UploadJob? {
        jobs.last { $0.accountID == accountID && $0.reuploadVideoID == videoID && $0.state != .done }
    }

    /// The job's progress (or its end) is shown instead of the picker.
    public var showsProgress: Bool { job != nil }

    /// The picker's answer; nil when nothing could be read from it.
    public func picked(_ file: PickedVideo?) {
        noRoom = nil
        guard let file else {
            error = "studio.reupload.unreadable"
            return
        }
        discardPick()
        picked = file
        check = ReuploadMatcher.check(video, name: file.fileName, size: file.fileSize)
        error = nil
        AUNLog.studio.info("Re-upload file picked (warn: \(self.check?.warn ?? false))")
    }

    /// The picked file is too big for the space left on the device: nothing was kept.
    func picked(noRoom: NotEnoughSpace) {
        error = nil
        self.noRoom = noRoom
        AUNLog.studio.info("Re-upload file does not fit on the device")
    }

    /// Back to choosing a file.
    public func chooseAnother() {
        discardPick()
        error = nil
        if let job, job.state == .failed || job.state == .paused { queue.remove(job.id) }
        jobID = nil
    }

    /// A copy Studio made for a pick that was not uploaded goes away.
    public func discardPick() {
        if let picked, picked.ownsFile { try? FileManager.default.removeItem(at: picked.file) }
        picked = nil
        check = nil
    }

    /// Queues the picked file into the video, with the video's own details.
    public func upload(language: AppLanguage) {
        guard !queue.isBlocked(accountID), let file = picked, job == nil else { return }
        let settings = UploadSettings(
            description: video.description?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
            visibility: video.isPublic ? .public : .private,
            tags: TagRules.cleaned(video.tags))
        let title = video.title.trimmingCharacters(in: .whitespacesAndNewlines)
        var job = UploadJob(
            batchID: UUID(), index: 0, file: file.file, bookmark: file.bookmark, ownsFile: file.ownsFile,
            fileSize: file.fileSize, mimeType: file.mimeType,
            title: title.isEmpty ? video.displayTitle(language) : title, settings: settings, channelID: channelID,
            accountID: accountID)
        job.reuploadVideoID = video.id
        job.reuploadFileName = video.originalFilename
        queue.enqueue([job])
        jobID = job.id
        // The queue owns the copy now.
        picked = nil
        check = nil
        AUNLog.studio.info("Re-upload queued")
    }

    // MARK: Searching a folder (Desktop's "Find file")

    /// Reads a folder's video files (its subfolders too) off the main thread.
    public func search(folder: URL) async {
        let accessing = folder.startAccessingSecurityScopedResource()
        let scan = Task.detached { Self.videoFiles(in: folder) }
        let files = await withTaskCancellationHandler {
            await scan.value
        } onCancel: {
            scan.cancel()
        }
        if accessing { folder.stopAccessingSecurityScopedResource() }
        guard !Task.isCancelled else { return }
        self.folder = folder
        folderFiles = files
    }

    private var importTask: Task<UploadView.ImportOutcome, Never>?
    var importingHit: Bool { importTask != nil }

    func pickFolderHit(
        _ url: URL,
        startAccess: (URL) -> Bool = { $0.startAccessingSecurityScopedResource() },
        stopAccess: (URL) -> Void = { $0.stopAccessingSecurityScopedResource() },
        importFile: @Sendable @escaping (URL) throws -> PickedVideo? = UploadView.importFile
    ) async {
        guard !Task.isCancelled, let folder else { return }
        let scoped = startAccess(folder)
        defer { if scoped { stopAccess(folder) } }
        await pickFile(url, importFile: importFile)
    }

    func pickFile(_ url: URL, importFile: @Sendable @escaping (URL) throws -> PickedVideo? = UploadView.importFile) async {
        guard !Task.isCancelled else { return }
        importTask?.cancel()
        let task = Task.detached { Task.isCancelled ? .file(nil) : UploadView.ImportOutcome { try importFile(url) } }
        importTask = task
        let outcome = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        if importTask == task { importTask = nil }
        if Task.isCancelled || task.isCancelled {
            if case .file(let file?) = outcome, file.ownsFile { try? FileManager.default.removeItem(at: file.file) }
        } else {
            switch outcome {
            case .file(let file): picked(file)
            case .noRoom(let noRoom): picked(noRoom: noRoom)
            }
        }
    }

    func pickedCopy(_ url: URL?) {
        let file = url.flatMap { PickedVideo.make(file: $0, ownsFile: true) }
        if file == nil, let url { try? FileManager.default.removeItem(at: url) }
        picked(file)
    }

    /// The folder's files that fit the search, best first (at most 200, as Desktop).
    public var results: [ReuploadFileHit] {
        Array(ReuploadMatcher.rank(folderFiles, video: video, query: query, root: folder).prefix(200))
    }

    /// The video files of `folder` and its subfolders, hidden ones and links to folders left out.
    nonisolated static func videoFiles(in folder: URL) -> [(url: URL, size: Int64)] {
        let keys: [URLResourceKey] = [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]
        guard
            let walk = FileManager.default.enumerator(
                at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants])
        else { return [] }
        var found: [(url: URL, size: Int64)] = []
        for case let url as URL in walk {
            if Task.isCancelled { break }
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true,
                PickedVideo.make(file: url, ownsFile: false) != nil
            else { continue }
            found.append((url, Int64(values.fileSize ?? 0)))
        }
        return found
    }
}
