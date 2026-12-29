import AUNCoreBridge
import AUNDesign
import Foundation
import Observation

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
    static let invitationAttempts = 3
    /// Before the second try; the third waits twice as long.
    var invitationDelay = Duration.seconds(3)
    let transfer: any TUSTransferring
    let store: UploadStore
    let defaults: UserDefaults
    /// Where the pause is kept per account: a throwaway suite on fixtures, so no run leaves the next one paused.
    let holdDefaults: UserDefaults
    let maxParallel: Int
    /// How the line to the server is, and how each upload stands with it.
    let line: UploadLine
    let pieces: UploadPieces
    private var surroundings: UploadSurroundings?
    /// Tells the person outside the app what an upload needs; nil where nothing is told.
    let notices: UploadNotices?
    /// A byte transfer step (token, offset, create, one chunk) with no sign of life this long has stalled (Apple #105).
    let stallLimit: Duration
    var tasks: [UUID: Task<Void, Never>] = [:]
    let preEncoder: PreEncoder?
    let encoderName: String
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
    /// The Upload page's pause, per account: "Pause new uploads" (what runs finishes, nothing new starts) or "Pause
    /// everything now" (what runs stops too). Saved per account, so it holds after a relaunch (`uploadHold(for:)`).
    var holds: [String: UploadHold] = [:]
    /// Uploads the person resumed on their own row while uploads are paused: they go.
    var letGo: Set<UUID> = []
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
        let isBack = !ids.isSubset(of: signedInAccounts) || line.waits.values.contains(.signIn)
        signedInAccounts = ids
        for job in jobs where removed.contains(job.accountID) {
            tasks[job.id]?.cancel()
            preEncodeTasks[job.id]?.cancel()
            failureReports.removeValue(forKey: job.id)?.cancel()
        }
        for accountID in removed {
            accountBlocks.removeValue(forKey: accountID)
            if let job = jobs.first(where: { $0.accountID == accountID && ($0.state == .waiting || $0.isActive) }) {
                notices?.needsSignIn(job)
            }
        }
        termsBlocked.subtract(removed)
        // Somebody signed in (again): what waited for that goes on now.
        if isBack {
            goOn()
            askFinishByOfResting()
        } else {
            kick()
        }
    }

    /// How often each upload was resumed by itself after `403 terms_required`, while the server called the Terms accepted.
    var termsResumes: [UUID: Int] = [:]
    private static let maxTermsResumes = 2

    init(
        studio: any StudioServicing, transfer: any TUSTransferring, store: UploadStore, maxParallel: Int = 2,
        preEncoder: PreEncoder? = nil, encoderName: String = PreEncoder.encoderName(),
        stallLimit: Duration = .seconds(60), defaults: UserDefaults = .standard, holdDefaults: UserDefaults? = nil,
        timing: UploadTiming = .live, notices: UploadNotices? = nil
    ) {
        line = UploadLine(timing: timing, defaults: defaults)
        pieces = UploadPieces(beside: store)
        self.notices = notices
        self.holdDefaults = holdDefaults ?? defaults
        self.stallLimit = stallLimit
        self.studio = studio
        self.transfer = transfer
        self.store = store
        self.defaults = defaults
        self.maxParallel = maxParallel
        self.preEncoder = preEncoder
        self.encoderName = encoderName
        purgedAccounts = Set(defaults.stringArray(forKey: Self.pendingPurgesKey) ?? [])
        jobs = store.load().map { Self.restarted($0, copies: store.copies) }
        line.goingOn = Set(jobs.filter { $0.state == .waiting && $0.savedFraction > 0 }.map(\.id))
        pieces.removeAll(except: Set(jobs.map(\.id)))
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
            Self.fixturePreEncoder(
                PreEncoder(packaging: $0, renditions: services.renditions, workRoot: PreEncoder.defaultWorkRoot), services)
        }
        self.init(
            studio: services.studio, transfer: services.transfer, store: store, preEncoder: preEncoder,
            stallLimit: Self.fixtureStallLimit(services) ?? .seconds(60), defaults: defaults,
            holdDefaults: services.persistsUploads ? defaults : UserDefaults(suiteName: "studio-hold-\(UUID().uuidString)"),
            notices: services.persistsUploads ? UploadNotices() : nil)
        if services.persistsUploads {
            surroundings = UploadSurroundings(self)
        } else {
            useFixtureLine()
        }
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
            var job = job
            if uploadHold(for: job.accountID) != .off {
                // Uploads are paused: what is added now waits for Resume uploads
                job.state = .paused
                job.failure = Self.heldKey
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
        line.stopped(id)
        askFinishBy(id)
    }

    public func resume(_ id: UUID) {
        failureReports.removeValue(forKey: id)?.cancel()
        termsResumes[id] = nil
        line.tries[id] = nil
        line.setWait(id, nil)
        line.wrongFile.remove(id)
        if let job = job(id), uploadHold(for: job.accountID) != .off { letGo.insert(id) }
        update(id) {
            if $0.state == .failed, $0.reuploadVideoID != nil {
                $0.ticket = nil
                $0.uploadURL = nil
            }
            $0.state = .waiting
            $0.failure = nil
            $0.retryAt = nil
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
        line.forget(id)
        notices?.forget(id)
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
            && (uploadHold(for: job.accountID) == .off || letGo.contains(job.id))
        {
            let accountID = job.accountID
            guard freeTurns > 0 else { break }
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
                self?.restWhenIdle()
            }
        }
        isRunning = !tasks.isEmpty
    }

    /// Nothing is under way: iOS may let the app sleep.
    private func restWhenIdle() {
        guard tasks.isEmpty else { return }
        line.backgroundTime.end()
        transfer.doneForNow()
    }

    // MARK: Running a job

    func job(_ id: UUID) -> UploadJob? { jobs.first { $0.id == id } }

    func update(_ id: UUID, save persist: Bool = true, _ change: (inout UploadJob) -> Void) {
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        change(&jobs[index])
        if persist { save() }
    }

    func save() { store.save(jobs) }

    private func run(_ id: UUID) async {
        line.backgroundTime.renew()
        guard !Task.isCancelled, let job = job(id), !heldAccounts.contains(job.accountID) else { return }
        let scoped = job.bookmark.flatMap(Self.resolve) ?? job.file
        let accessing = scoped.startAccessingSecurityScopedResource()
        defer { if accessing { scoped.stopAccessingSecurityScopedResource() } }

        guard await finish(id, job, file: scoped) else { return }
        update(id) {
            $0.state = .done
            $0.failure = nil
        }
        termsResumes[id] = nil
        line.forget(id)
        notices?.forget(id)
        deleteUnreferencedCopy(job, excluding: job.id)
    }

    /// Takes the upload to its end and waits through whatever waiting can mend. False when it stopped or was stopped.
    private func finish(_ id: UUID, _ job: UploadJob, file: URL) async -> Bool {
        while true {
            do {
                try await takeSteps(id, job, file: file)
                return true
            } catch is UploadGivesWay {
                putBack(id)
                return false
            } catch {
                if !Task.isCancelled, let reason = Self.wait(for: error) {
                    AUNLog.studio.info("Upload \(id, privacy: .public) waits: \(error)")
                    do {
                        try await rest(id, reason)
                        continue
                    } catch {
                        putBack(id)
                        await stopPreEncode(id)
                        return false
                    }
                }
                handleRunFailure(error, for: job)
                if let current = self.job(id), current.state == .failed, let key = current.failure {
                    if let videoID = job.reuploadVideoID {
                        reportFailure(job, videoID: videoID, reason: L10n(.en)(key))
                    }
                    notices?.stopped(current)
                }
                await stopPreEncode(id)
                return false
            }
        }
    }

    private func takeSteps(_ id: UUID, _ job: UploadJob, file: URL) async throws {
        do {
            let ticket = try await prepare(id, file: file)
            startPreEncode(id, ticket: ticket, file: file)
            try await transmit(id, ticket: ticket, file: file)
        } catch is UploadAlreadyCompleted {
            await stopPreEncode(id)
            update(id) {
                $0.completed = true
                $0.offset = $0.fileSize
                $0.inFlight = 0
            }
        }
        let videoID = self.job(id)?.ticket?.videoID ?? job.reuploadVideoID ?? job.videoID
        try await publish(id, videoID: videoID)
        try await inviteCollaborators(id, videoID: videoID)
    }

    private func putBack(_ id: UUID) {
        update(id) {
            $0.inFlight = 0
            if $0.state != .paused { $0.state = .waiting }
        }
        line.setWait(id, nil)
    }

    /// Between two requests of a job: goes no further once its account is held.
    func checkHeld(_ id: UUID) throws {
        try Task.checkCancellation()
        if let account = taskAccounts[id], heldAccounts.contains(account) { throw CancellationError() }
    }

    /// Initiate (once), then the language and playlists that initiate does not take.
    private func prepare(_ id: UUID, file: URL) async throws -> UploadTicket {
        update(id) { $0.state = .preparing }
        try await knowFile(id, file)
        try checkHeld(id)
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
            setFinishBy(id, ticket.finishBy)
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
            do {
                try await studio.addToPlaylists(
                    job.settings.playlistIDs, videoID: ticket.videoID, orderKey: job.orderKey, channelID: job.channelID,
                    accountID: job.accountID)
            } catch CoreError.notFound {
                // A playlist that was deleted meanwhile is no reason to lose the video.
                AUNLog.studio.error("Upload \(id, privacy: .public): its playlist is gone")
            }
            update(id) { $0.playlistsQueued = true }
        }
        try checkHeld(id)
        return ticket
    }

    /// Remembers what the picked file is, once, and checks that it is still there and the same.
    private func knowFile(_ id: UUID, _ file: URL) async throws {
        // With every byte there the file is not needed any more.
        guard let job = job(id), !job.completed, job.offset == 0 || job.offset < job.fileSize else { return }
        try UploadFileProblem.check(file, for: job)
        guard job.fileHash == nil else { return }
        let size = job.fileSize
        let hash = await Task.detached { UploadFingerprint.hash(of: file, size: size) }.value
        update(id) {
            $0.fileHash = hash
            $0.fileModified = UploadFileProblem.modified(file)
        }
    }

    /// The bytes, then complete (once).
    private func transmit(_ id: UUID, ticket: UploadTicket, file: URL) async throws {
        guard let job = job(id), !job.completed else { return }
        update(id) { $0.state = .uploading }
        try await sendBytes(id, file: file)
        // A pause as the last bytes arrive comes too late to stop the request; it must hold here.
        try checkHeld(id)
        update(id) { $0.state = .finishing }
        // The renditions must be complete before the original is, or the server has already encoded.
        await waitForPreEncode(id)
        try checkHeld(id)
        try await studio.completeUpload(
            videoID: ticket.videoID, fileSize: job.fileSize, channelID: job.channelID, accountID: job.accountID)
        update(id) { $0.completed = true }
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

    /// The publish time, when the batch is scheduled (once).
    func publish(_ id: UUID, videoID: String?) async throws {
        guard let job = job(id), let videoID, let date = job.scheduleDate, !job.scheduled else { return }
        try checkHeld(id)
        do {
            try await studio.schedule(
                videoID: videoID, at: date, timeZone: .current, channelID: job.channelID, accountID: job.accountID)
        } catch let error as CoreError where Refusal.publishIsSet.contains(error.refusal?.code ?? "") {
            // An earlier try arrived and its answer did not, or it was set on the website: what is there now stays.
            AUNLog.studio.info("Upload \(id, privacy: .public): its publishing is set already: \(error)")
        }
        update(id) { $0.scheduled = true }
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
        guard let key = Self.failureKey(error, hasVideo: job.reuploadVideoID != nil || self.job(id)?.ticket != nil) else {
            remove(id)
            StudioUploadAccount.$id.withValue(nil) { events?.onFeatureOff?(job.accountID) }
            return
        }
        update(id) {
            $0.state = .failed
            $0.inFlight = 0
            $0.failure = key
            $0.retryAt = (error as? CoreError)?.refusal?.retryAfter.map { Date().addingTimeInterval(Double($0)) }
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
