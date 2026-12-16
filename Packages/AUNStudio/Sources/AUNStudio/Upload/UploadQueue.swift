import AUNCoreBridge
import AUNDesign
import Foundation
import Observation

#if canImport(UIKit)
    import UIKit
#endif

/// Uploads Studio files one step at a time, two at once, and resumes them after a relaunch.
///
/// Steps per file: initiate → language and playlists → TUS chunks through the api-videos proxy → complete →
/// schedule. Every step is saved, so a later run continues from the first step not done.
///
/// A file with `preEncode` (desktop Studio, D11) also encodes the server's renditions on this computer while its bytes
/// upload. Only the final complete waits for that, and the creator can skip the wait; whatever happens to it, the
/// upload carries on and the server encodes as usual.
@MainActor @Observable
public final class UploadQueue {
    public internal(set) var jobs: [UploadJob]
    public private(set) var isRunning = false

    let studio: any StudioServicing
    let transfer: any TUSTransferring
    let store: UploadStore
    let defaults: UserDefaults
    private let maxParallel: Int
    /// A byte transfer step (token, offset, create, one chunk) with no sign of life this long has stalled (Apple #105).
    let stallLimit: Duration
    /// A stalled chunk is asked for again once; a second stall stops the job.
    static let stallRetries = 1
    var tasks: [UUID: Task<Void, Never>] = [:]
    private let preEncoder: PreEncoder?
    private let encoderName: String
    var preEncodeTasks: [UUID: Task<Void, Never>] = [:]
    /// The account each running task belongs to, also once its job is off the list.
    private var reuploadsInFlight: [UUID: String] = [:]
    var failureReports: [UUID: Task<Void, Never>] = [:]
    var removingJobs: [UUID: UploadJob] = [:]
    var finishedFailureReports: [String: [String: Int]] = [:]
    var reportedFailures: [String: [String: Int]] = [:]
    var taskAccounts: [UUID: String] = [:]
    /// Accounts whose uploads stand still while they are being deleted, or while another account signs in for that.
    var heldAccounts: Set<String> = []
    /// Accounts whose uploads were dropped: none of theirs is taken or written back.
    var purgedAccounts: Set<String> = []
    static let pendingPurgesKey = "AUNStudioPendingUploadPurges"
    /// When this process started, near enough: touched by the first queue.
    static let started = Date()
    private(set) var signedInAccounts: Set<String> = []
    private(set) var accountBlocks: [String: Refusal] = [:]
    private(set) var termsBlocked: Set<String> = []
    weak var events: UploadQueueEvents?

    func block(_ id: String, refusal: Refusal) {
        if signedInAccounts.contains(id) { accountBlocks[id] = refusal }
    }

    func isBlocked(_ accountID: String) -> Bool { accountBlocks[accountID] != nil || termsBlocked.contains(accountID) }

    func setSignedInAccounts(_ ids: Set<String>) {
        let removed = signedInAccounts.subtracting(ids)
        signedInAccounts = ids
        for job in jobs where removed.contains(job.accountID) {
            tasks[job.id]?.cancel()
            preEncodeTasks[job.id]?.cancel()
            failureReports.removeValue(forKey: job.id)?.cancel()
        }
        for accountID in removed { accountBlocks.removeValue(forKey: accountID) }
        termsBlocked.subtract(removed)
        kick()
    }

    /// How often each upload was resumed by itself after `403 terms_required`, while the server called the Terms accepted.
    var termsResumes: [UUID: Int] = [:]
    private static let maxTermsResumes = 2

    init(
        studio: any StudioServicing, transfer: any TUSTransferring, store: UploadStore, maxParallel: Int = 2,
        preEncoder: PreEncoder? = nil, encoderName: String = PreEncoder.encoderName(),
        stallLimit: Duration = .seconds(60), defaults: UserDefaults = .standard
    ) {
        self.stallLimit = stallLimit
        self.studio = studio
        self.transfer = transfer
        self.store = store
        self.defaults = defaults
        self.maxParallel = maxParallel
        self.preEncoder = preEncoder
        self.encoderName = encoderName
        purgedAccounts = Set(defaults.stringArray(forKey: Self.pendingPurgesKey) ?? [])
        jobs = store.load().map(Self.restarted)
        deduplicateReuploads()
        // Finish what an app that was killed, or a file that could not be removed, left of a purge.
        for id in purgedAccounts { removeJobs(of: id) }
        _ = Self.started
        transfer.onOrphanCompletion = { [weak self] in Task { @MainActor in self?.kick() } }
    }

    isolated deinit { for report in failureReports.values { report.cancel() } }

    public convenience init(services: StudioServices, defaults: UserDefaults = .standard) {
        let store =
            services.persistsUploads
            ? UploadStore.live()
            : UploadStore(url: FileManager.default.temporaryDirectory.appending(path: "studio-uploads-\(UUID().uuidString).json"))
        let preEncoder = services.renditionPackaging.map {
            PreEncoder(packaging: $0, renditions: services.renditions, workRoot: PreEncoder.defaultWorkRoot)
        }
        self.init(
            studio: services.studio, transfer: services.transfer, store: store, preEncoder: preEncoder,
            stallLimit: Self.fixtureStallLimit(services) ?? .seconds(60), defaults: defaults)
    }

    /// UI tests shorten the stall limit (`-AUNUploadStallSeconds 3`) to show a stalled upload without a minute's wait. Only
    /// in a debug build, and only on fixtures (they never persist uploads); a release build ignores it.
    private static func fixtureStallLimit(_ services: StudioServices) -> Duration? {
        #if DEBUG
            guard !services.persistsUploads else { return nil }
            let seconds = UserDefaults.standard.double(forKey: "AUNUploadStallSeconds")
            return seconds > 0 ? .seconds(seconds) : nil
        #else
            return nil
        #endif
    }

    /// True when this build can pre-encode renditions (desktop Studio with Core's packaging).
    public var canPreEncode: Bool { preEncoder != nil }

    // MARK: Queue changes

    func deduplicateReuploads() {
        var newest: [String: [String: UploadJob]] = [:]
        for job in jobs {
            guard let video = job.reuploadVideoID else { continue }
            if let previous = newest[job.accountID]?[video] {
                if (previous.createdAt ?? .distantPast) > (job.createdAt ?? .distantPast) { continue }
                // The old multi-window writer could put an inactive record last. With no dates, keep unfinished work.
                if previous.createdAt == nil, job.createdAt == nil, previous.state == .waiting, job.state != .waiting { continue }
            }
            newest[job.accountID, default: [:]][video] = job
        }
        for job in jobs {
            if let video = job.reuploadVideoID, newest[job.accountID]?[video]?.id != job.id { remove(job.id) }
        }
    }

    public func enqueue(_ new: [UploadJob]) {
        var changed = false
        for job in new {
            guard !jobs.contains(where: { $0.id == job.id }) else { continue }
            if purgedAccounts.contains(job.accountID) || !signedInAccounts.contains(job.accountID) {
                // The account is gone from this device: its staged copy must not stay on disk.
                deleteUnreferencedCopy(job)
                continue
            }
            if let videoID = job.reuploadVideoID,
                jobs.contains(where: {
                    $0.reuploadVideoID == videoID && $0.accountID == job.accountID
                        && ($0.state == .waiting || $0.isActive)
                })
            {
                deleteUnreferencedCopy(job)
                continue
            }
            jobs.append(job)
            changed = true
            if let videoID = job.reuploadVideoID {
                for previous in jobs
                where previous.id != job.id && previous.reuploadVideoID == videoID && previous.accountID == job.accountID {
                    remove(previous.id)
                }
            }
        }
        guard changed else { return }
        save()
        kick()
    }

    public func pause(_ id: UUID) {
        tasks[id]?.cancel()
        preEncodeTasks[id]?.cancel()
        update(id) { $0.state = .paused }
    }

    public func resume(_ id: UUID) {
        failureReports.removeValue(forKey: id)?.cancel()
        termsResumes[id] = nil
        update(id) {
            if $0.state == .failed, $0.reuploadVideoID != nil {
                $0.ticket = nil
                $0.uploadURL = nil
            }
            $0.state = .waiting
            $0.failure = nil
        }
        kick()
    }

    /// Removes a job from the list. A started upload stays on the server as an unfinished video.
    public func remove(_ id: UUID) {
        guard let job = job(id) else { return }
        let upload = tasks[id]
        let encode = preEncodeTasks[id]
        upload?.cancel()
        encode?.cancel()
        failureReports.removeValue(forKey: id)?.cancel()
        jobs.removeAll { $0.id == id }
        termsResumes[id] = nil
        save()
        if upload == nil && encode == nil {
            deleteUnreferencedCopy(job)
        } else {
            removingJobs[id] = job
            Task {
                await upload?.value
                await encode?.value
                removingJobs[id] = nil
                deleteUnreferencedCopy(job)
            }
        }
    }

    private func deleteUnreferencedCopy(_ removed: UploadJob, excluding id: UUID? = nil) {
        guard removed.ownsFile,
            !(jobs + removingJobs.values).contains(where: {
                $0.id != id && $0.file.standardizedFileURL == removed.file.standardizedFileURL
            })
        else { return }
        try? FileManager.default.removeItem(at: removed.file)
    }

    /// The account may write again (an admin restored it): resume the jobs the refusal paused.
    func unblock(_ accountID: String) {
        guard accountBlocks.removeValue(forKey: accountID) != nil else { return }
        for job in jobs where job.accountID == accountID && job.state == .paused && job.failure == Self.accountStateKey {
            update(job.id) {
                $0.state = .waiting
                $0.failure = nil
            }
        }
        kick()
    }

    static let accountStateKey = "studio.account.pendingDeletion"
    static let termsRequiredKey = "studio.terms.title"

    /// Starts as many eligible jobs across signed-in accounts as the parallel limit allows.
    public func kick() {
        for job in jobs
        where job.state == .waiting && signedInAccounts.contains(job.accountID)
            && !isBlocked(job.accountID) && !heldAccounts.contains(job.accountID) && tasks[job.id] == nil
        {
            let accountID = job.accountID
            guard tasks.count < maxParallel else { break }
            if let videoID = job.reuploadVideoID,
                reuploadsInFlight.contains(where: { $0.value == videoID && taskAccounts[$0.key] == accountID })
            {
                continue
            }
            let id = job.id
            reuploadsInFlight[id] = job.reuploadVideoID
            taskAccounts[id] = job.accountID
            tasks[id] = Task { [weak self] in
                await StudioUploadAccount.$id.withValue(accountID) { await self?.run(id) }
                self?.reuploadsInFlight[id] = nil
                self?.tasks[id] = nil
                self?.taskAccounts[id] = nil
                self?.kick()
            }
        }
        isRunning = !tasks.isEmpty
    }

    // MARK: Running a job

    func job(_ id: UUID) -> UploadJob? { jobs.first { $0.id == id } }

    func update(_ id: UUID, save persist: Bool = true, _ change: (inout UploadJob) -> Void) {
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        change(&jobs[index])
        if persist { save() }
    }

    private func save() { store.save(jobs) }

    private func run(_ id: UUID) async {
        #if canImport(UIKit)
            let background = UIApplication.shared.beginBackgroundTask(withName: "studio-upload")
            defer { UIApplication.shared.endBackgroundTask(background) }
        #endif
        guard !Task.isCancelled, let job = job(id), !heldAccounts.contains(job.accountID) else { return }
        let scoped = job.bookmark.flatMap(Self.resolve) ?? job.file
        let accessing = scoped.startAccessingSecurityScopedResource()
        defer { if accessing { scoped.stopAccessingSecurityScopedResource() } }

        do {
            do {
                let ticket = try await prepare(id)
                startPreEncode(id, ticket: ticket, file: scoped)
                try await transmit(id, ticket: ticket, file: scoped)
            } catch is UploadAlreadyCompleted {
                preEncodeTasks[id]?.cancel()
                await waitForPreEncode(id)
                update(id) {
                    $0.completed = true
                    $0.offset = $0.fileSize
                    $0.inFlight = 0
                }
            }
            try await publish(id, videoID: self.job(id)?.ticket?.videoID ?? job.reuploadVideoID ?? job.videoID)
        } catch {
            preEncodeTasks[id]?.cancel()
            handleRunFailure(error, for: job)
            if let videoID = job.reuploadVideoID, let current = self.job(id), current.state == .failed, let key = current.failure
            {
                reportFailure(job, videoID: videoID, reason: L10n(.en)(key))
            }
            await waitForPreEncode(id)
            return
        }
        update(id) {
            $0.state = .done
            $0.failure = nil
        }
        termsResumes[id] = nil
        deleteUnreferencedCopy(job, excluding: job.id)
    }

    private func putBack(_ id: UUID) {
        update(id) {
            $0.inFlight = 0
            if $0.state != .paused { $0.state = .waiting }
        }
    }

    /// Between two requests of a job: goes no further once its account is held.
    func checkHeld(_ id: UUID) throws {
        try Task.checkCancellation()
        if let account = taskAccounts[id], heldAccounts.contains(account) { throw CancellationError() }
    }

    /// Initiate (once), then the language and playlists that initiate does not take.
    private func prepare(_ id: UUID) async throws -> UploadTicket {
        update(id) { $0.state = .preparing }
        guard var job = job(id) else { throw CancellationError() }
        if job.ticket == nil {
            // A file going back into its failed video is never initiated: its session comes from upload/resume.
            let ticket =
                if let videoID = job.reuploadVideoID {
                    try await studio.resumeUpload(videoID: videoID, channelID: job.channelID, accountID: job.accountID)
                } else {
                    try await studio.initiateUpload(job.initiation, channelID: job.channelID, accountID: job.accountID)
                }
            update(id) { $0.ticket = ticket }
            job.ticket = ticket
        }
        try checkHeld(id)
        guard let ticket = job.ticket else { throw CancellationError() }
        if let language = job.settings.language, !job.languageSet {
            try await studio.setLanguage(language, videoID: ticket.videoID, channelID: job.channelID, accountID: job.accountID)
            update(id) { $0.languageSet = true }
        }
        try checkHeld(id)
        if !job.settings.playlistIDs.isEmpty, !job.playlistsQueued {
            try await studio.addToPlaylists(
                job.settings.playlistIDs, videoID: ticket.videoID, orderKey: job.orderKey, channelID: job.channelID,
                accountID: job.accountID)
            update(id) { $0.playlistsQueued = true }
        }
        try checkHeld(id)
        return ticket
    }

    /// The bytes, then complete (once).
    private func transmit(_ id: UUID, ticket: UploadTicket, file: URL) async throws {
        guard let job = job(id), !job.completed else { return }
        update(id) { $0.state = .uploading }
        try await sendBytes(id, file: file)
        update(id) { $0.state = .finishing }
        // The renditions must be complete before the original is, or the server has already encoded.
        await waitForPreEncode(id)
        try checkHeld(id)
        try await studio.completeUpload(
            videoID: ticket.videoID, fileSize: job.fileSize, channelID: job.channelID, accountID: job.accountID)
        update(id) { $0.completed = true }
    }

    // MARK: Pre-encoded renditions (D11)

    /// Starts encoding the file's renditions alongside its upload, once per file.
    private func startPreEncode(_ id: UUID, ticket: UploadTicket, file: URL) {
        guard let preEncoder, let job = job(id), job.settings.preEncode, job.preEncode == nil, !job.completed,
            preEncodeTasks[id] == nil
        else { return }
        update(id) {
            $0.preEncode = .running
            $0.preEncodeFraction = 0
            $0.preEncodeRung = nil
        }
        let channelID = job.channelID
        let encoder = encoderName
        preEncodeTasks[id] = Task { [weak self] in
            let outcome = await preEncoder.run(
                source: file, videoID: ticket.videoID, channelID: channelID, encoder: encoder
            ) { [weak self] status in
                await self?.update(id, save: false) {
                    $0.preEncodeFraction = status.fraction
                    if case .encoding(let rung, _, _) = status.phase { $0.preEncodeRung = rung }
                    if status.phase == .uploading { $0.preEncodeRung = nil }
                }
            }
            self?.finishPreEncode(id, outcome)
        }
    }

    private func finishPreEncode(_ id: UUID, _ outcome: RenditionUploader.Outcome) {
        preEncodeTasks[id] = nil
        update(id) {
            $0.preEncode = Self.preEncodeState(outcome)
            $0.preEncodeRung = nil
            if outcome == .ready { $0.preEncodeFraction = 1 }
        }
    }

    static func preEncodeState(_ outcome: RenditionUploader.Outcome) -> UploadJob.PreEncodeState {
        switch outcome {
        case .ready: .ready
        case .tooLate, .cancelled: .skipped
        case .failed: .failed
        }
    }

    /// Waits for a running pre-encode; cancelling the upload cancels it too.
    private func waitForPreEncode(_ id: UUID) async {
        guard let task = preEncodeTasks[id] else { return }
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }

    /// Stops pre-encoding a file; its upload continues at once and the server encodes it.
    public func skipPreEncode(_ id: UUID) {
        preEncodeTasks[id]?.cancel()
    }

    /// The publish time, when the batch is scheduled (once).
    private func publish(_ id: UUID, videoID: String?) async throws {
        guard let job = job(id), let videoID, let date = job.scheduleDate, !job.scheduled else { return }
        try checkHeld(id)
        try await studio.schedule(
            videoID: videoID, at: date, timeZone: .current, channelID: job.channelID, accountID: job.accountID)
        update(id) { $0.scheduled = true }
    }

}

extension UploadQueue {
    /// A saved job as a new start finds it.
    static func restarted(_ saved: UploadJob) -> UploadJob {
        var job = saved
        if job.isActive { job.state = .waiting }
        job.inFlight = 0
        // A pre-encode cut short by a relaunch is not resumed: the server encodes that file.
        if job.preEncode == .running { job.preEncode = .skipped }
        return job
    }

    private static func resolve(_ bookmark: Data) -> URL? {
        var stale = false
        #if os(macOS)
            return try? URL(resolvingBookmarkData: bookmark, options: .withSecurityScope, bookmarkDataIsStale: &stale)
        #else
            return try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale)
        #endif
    }

    /// The job's failure text, or nil when uploads are off for the account (nothing is said; the tab goes away).
    static func failureKey(_ error: any Error) -> String? {
        if error is UploadStalled { return "studio.upload.error.stalled" }
        if let core = error as? CoreError, core.hidesEntryPoint { return nil }
        if let refusal = (error as? CoreError)?.refusal { return StudioFailure.refusalMessage(refusal) }
        return switch error as? CoreError {
        case .offline: "studio.error.offline"
        case .signInRequired: "studio.error.signIn"
        case .forbidden: "studio.upload.error.forbidden"
        case .http(let status) where status == 429: "studio.upload.error.limit"
        case .invalid: "studio.upload.error.invalid"
        default: "studio.upload.error.generic"
        }
    }

    public func clearFinished(for accountID: String) {
        for job in jobs where job.accountID == accountID && job.state == .done { remove(job.id) }
    }
}

extension UploadQueue {
    /// Resumes the uploads of `targetAccountID` that `403 terms_required` paused, and only those. `automatic` (the server
    /// calls the Terms accepted although it refused the upload) resumes each upload `maxTermsResumes` times at most.
    /// Returns whether none of them stays paused.
    @discardableResult
    func unblockTerms(forAccount targetAccountID: String, automatic: Bool = false) -> Bool {
        let paused = jobs.filter {
            $0.accountID == targetAccountID && $0.state == .paused && $0.failure == Self.termsRequiredKey
        }
        if !automatic { for job in jobs where job.accountID == targetAccountID { termsResumes[job.id] = nil } }
        let ready = automatic ? paused.filter { termsResumes[$0.id, default: 0] < Self.maxTermsResumes } : paused
        guard !ready.isEmpty || (paused.isEmpty && termsBlocked.contains(targetAccountID)) else { return paused.isEmpty }
        termsBlocked.remove(targetAccountID)
        for job in ready {
            if automatic { termsResumes[job.id, default: 0] += 1 }
            update(job.id) {
                $0.state = .waiting
                $0.failure = nil
            }
        }
        kick()
        return ready.count == paused.count
    }

    func handleRunFailure(_ error: Error, for job: UploadJob) {
        let id = job.id
        // A request that was cancelled under it says so in its own words.
        if error is CancellationError || error as? CoreError == .cancelled || Task.isCancelled { return putBack(id) }
        if let coreError = error as? CoreError, coreError.refusal?.code == Refusal.termsRequired {
            // Pause the job cleanly and reopen the Creator Terms gate for its account; accepting resumes it via `unblockTerms()`.
            termsBlocked.insert(job.accountID)
            update(id) {
                $0.state = .paused
                $0.inFlight = 0
                $0.failure = Self.termsRequiredKey
            }
            StudioUploadAccount.$id.withValue(nil) { events?.onTermsRequired?(job.accountID) }
            return
        }
        if let coreError = error as? CoreError, let refusal = coreError.refusal, refusal.isAccountState {
            // Not a failure of this file: pause it, keep its progress, and wait for the account to be restored.
            accountBlocks[job.accountID] = refusal
            update(id) {
                $0.state = .paused
                $0.inFlight = 0
                $0.failure = Self.accountStateKey
            }
            StudioUploadAccount.$id.withValue(nil) { events?.onAccountState?(job.accountID, refusal) }
            return
        }
        AUNLog.studio.error("Upload \(id, privacy: .public) failed: \(error)")
        guard let key = Self.failureKey(error) else {
            remove(id)
            StudioUploadAccount.$id.withValue(nil) { events?.onFeatureOff?(job.accountID) }
            return
        }
        update(id) {
            $0.state = .failed
            $0.inFlight = 0
            $0.failure = key
        }
    }
}

@MainActor
final class UploadQueueEvents {
    /// Called when the server refuses for the whole account (pending deletion, ban). The queue pauses rather than
    /// fails its jobs, and runs nothing until `unblock()`.
    var onAccountState: ((String, Refusal) -> Void)?
    /// Called when the server says uploads are off for the account (`feature_off`, 402, no creator tier). The job is
    /// dropped without a message and Studio reads its features again, which hides the Upload tab.
    var onFeatureOff: ((String) -> Void)?
    /// Called when an upload fails with `403 terms_required`, carrying the job's account ID so a late response from a
    /// previous account never gates the newly active account.
    var onTermsRequired: ((String) -> Void)?
}
