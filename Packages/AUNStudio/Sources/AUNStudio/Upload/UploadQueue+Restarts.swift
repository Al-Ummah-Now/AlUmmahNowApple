import AUNCoreBridge
import Foundation

extension UploadQueue {
    /// A saved job as a new start finds it.
    static func restarted(_ saved: UploadJob, copies: URL) -> UploadJob {
        var job = saved
        // An app update can give the app's folder another path; the copy is in it as before.
        if job.ownsFile, !FileManager.default.fileExists(atPath: job.file.path) {
            let folder = job.file.deletingLastPathComponent().lastPathComponent
            let moved = copies.appending(path: folder).appending(path: job.file.lastPathComponent)
            if FileManager.default.fileExists(atPath: moved.path) { job.file = moved }
        }
        // Earlier versions ended an upload for these. None of them is a reason to.
        if job.state == .failed, let failure = job.failure, Self.endedForNothing.contains(failure) {
            job.state = .waiting
            job.failure = nil
        }
        if job.isActive { job.state = .waiting }
        job.inFlight = 0
        // A pre-encode cut short by a relaunch is not resumed: the server encodes that file.
        if job.preEncode == .running { job.preEncode = .skipped }
        // The app was closed while it invited the channels again: the row offers it once more.
        if job.state == .done, job.invitations == nil, job.reuploadVideoID == nil, !job.settings.collaborators.isEmpty {
            job.invitations = .failed
        }
        return job
    }

    static func resolve(_ bookmark: Data) -> URL? {
        var stale = false
        #if os(macOS)
            return try? URL(resolvingBookmarkData: bookmark, options: .withSecurityScope, bookmarkDataIsStale: &stale)
        #else
            return try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale)
        #endif
    }

    private static let endedForNothing: Set<String> = [
        "studio.upload.error.stalled", "studio.upload.error.generic", "studio.error.offline", "studio.error.signIn",
    ]

    static let fileGoneKey = "studio.upload.error.gone"
    static let deletedKey = "studio.upload.error.deleted"
    static let limitKey = "studio.upload.error.limit"
    static let tooLargeKey = "studio.upload.error.large"

    /// The job's failure text, or nil when uploads are off for the account (nothing is said; the tab goes away).
    /// `hasVideo`: the server made the video already, so "not found" means it was deleted.
    static func failureKey(_ error: any Error, hasVideo: Bool = true) -> String? {
        if error is UploadFileProblem || (error as? CocoaError)?.isFileError == true { return fileGoneKey }
        if let core = error as? CoreError, core.hidesEntryPoint { return nil }
        if let refusal = (error as? CoreError)?.refusal { return StudioFailure.refusalMessage(refusal) }
        return switch error as? CoreError {
        case .notFound, .http(status: 410): hasVideo ? deletedKey : "studio.upload.error.forbidden"
        case .forbidden: "studio.upload.error.forbidden"
        case .http(status: 413): tooLargeKey
        default: "studio.upload.error.invalid"
        }
    }

    /// "Choose the video": the same file goes on from what the server has. Another one is not taken and changes nothing; it
    /// can go into the video with "Upload again". Only a file that was too large to begin with gives way to another one.
    /// False when the file was not taken for being another one.
    @discardableResult
    func choose(_ picked: PickedVideo, for id: UUID) async -> Bool {
        guard let job = job(id), tasks[id] == nil, job.state != .done else {
            if picked.ownsFile { try? FileManager.default.removeItem(at: picked.file) }
            return true
        }
        let accessing = picked.file.startAccessingSecurityScopedResource()
        defer { if accessing { picked.file.stopAccessingSecurityScopedResource() } }
        let hash = await Task.detached { UploadFingerprint.hash(of: picked.file, size: picked.fileSize) }.value
        // Uploads from before the hash was kept are known by their size and name.
        let isSame =
            picked.fileSize == job.fileSize && (job.fileHash.map { $0 == hash } ?? (picked.fileName == job.fileName))
        guard isSame || (job.failure == Self.tooLargeKey && job.ticket == nil) else {
            if picked.ownsFile { try? FileManager.default.removeItem(at: picked.file) }
            line.wrongFile.insert(id)
            return false
        }
        let before = job
        update(id) {
            $0.file = picked.file
            $0.bookmark = picked.bookmark
            $0.ownsFile = picked.ownsFile
            $0.fileHash = hash
            $0.fileModified = UploadFileProblem.modified(picked.file)
            guard !isSame else { return }
            $0.fileName = picked.fileName
            $0.fileSize = picked.fileSize
            $0.mimeType = picked.mimeType
            $0.uploadURL = nil
            $0.offset = 0
            $0.reached = nil
            $0.preEncode = nil
            $0.preEncodeFraction = nil
            $0.preEncodeRung = nil
        }
        deleteUnreferencedCopy(before)
        line.forget(id)
        if isSame, job.savedFraction > 0 { line.goingOn.insert(id) }
        resume(id)
        return true
    }

    func deleteUnreferencedCopy(_ removed: UploadJob, excluding id: UUID? = nil) {
        guard removed.ownsFile,
            !(jobs + removingJobs.values).contains(where: {
                $0.id != id && $0.file.standardizedFileURL == removed.file.standardizedFileURL
            })
        else { return }
        try? FileManager.default.removeItem(at: removed.file)
    }

    public func clearFinished(for accountID: String) {
        for job in jobs where job.accountID == accountID && job.state == .done { remove(job.id) }
    }
}

extension CocoaError {
    fileprivate var isFileError: Bool { [.fileNoSuchFile, .fileReadNoSuchFile, .fileReadNoPermission].contains(code) }
}
