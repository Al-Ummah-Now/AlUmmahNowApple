import AUNCoreBridge
import Foundation
import Observation

/// A message by L10n key with its values, as `MessageBanner` shows it.
typealias StudioMessage = (key: String, values: [String])

/// The versions of one language, newest first, and the one viewers see.
struct CaptionLanguageGroup: Identifiable, Equatable {
    static let recent = 3

    let language: String
    let versions: [CaptionVersion]
    var id: String { language }
    var published: CaptionVersion? { versions.first(where: \.published) }

    /// The short list: the newest three with captions in them, every run under way, and a failure nothing came after.
    /// So a failed run never pushes a good version out.
    var shortlist: [CaptionVersion] {
        var ready = 0
        return versions.filter { version in
            switch version.state {
            case .inProgress: return true
            case .failed: return ready == 0
            case .ready:
                ready += 1
                return ready <= Self.recent
            }
        }
    }

    var hasMore: Bool { shortlist.count < versions.count }
}

/// One video's caption versions, the runs that make them and the caption minutes (E19 19.4).
@MainActor @Observable
final class CaptionsModel {
    enum Load: Equatable { case loading, loaded, failed }

    let videoID: String
    let channelID: String
    /// The language spoken in the video, listed first.
    let videoLanguage: String?
    let services: StudioServices
    private(set) var load: Load = .loading
    private(set) var list = CaptionVersionList(versions: [])
    private(set) var jobs: [CaptionJob] = []
    private(set) var minutes: CaptionMinutes?
    private(set) var busy = false
    var message: StudioMessage?
    /// A downloaded version, ready for the save panel.
    var export: CaptionExport?
    /// Polling waits 2 s, 4 s, 8 s… up to 30 s while a run is under way.
    private(set) var pollDelay: Duration = .seconds(2)
    /// Tests skip the waits.
    var pause: @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }

    init(videoID: String, channelID: String, videoLanguage: String? = nil, services: StudioServices) {
        self.videoID = videoID
        self.channelID = channelID
        self.videoLanguage = videoLanguage
        self.services = services
    }

    private var captions: any CaptionsServicing { services.captions }

    // MARK: What is shown

    /// The run that makes a version, by either side's id.
    func job(of version: CaptionVersion) -> CaptionJob? {
        jobs.first { $0.versionID == version.id || $0.id == version.jobID }
    }

    /// Every version with the state its run is in now, and a run whose version the list does not have yet.
    var versions: [CaptionVersion] {
        let listed = list.versions.compactMap { version -> CaptionVersion? in
            guard version.state != .ready, let job = job(of: version) else { return version }
            var version = version
            switch job.status {
            case .cancelled: return nil
            case .failed: version.state = .failed
            case .ready: break
            default: version.state = .inProgress
            }
            return version
        }
        let started = jobs.filter { job in
            job.isActive && !list.versions.contains { $0.id == job.versionID || $0.jobID == job.id }
        }
        return started.map(Self.unlisted) + listed
    }

    private static func unlisted(_ job: CaptionJob) -> CaptionVersion {
        CaptionVersion(
            id: job.versionID ?? "job:\(job.id)", number: 0, language: job.language,
            kind: job.kind == .translate ? .translate : .transcribe, state: .inProgress, createdAt: job.createdAt,
            jobID: job.id, sourceVersionID: job.sourceVersionID, sourceLanguage: job.sourceLanguage)
    }

    /// The video's own language first, then the others by code, so a language never moves when a run ends.
    var groups: [CaptionLanguageGroup] {
        Dictionary(grouping: versions, by: \.language).map { CaptionLanguageGroup(language: $0.key, versions: $0.value) }
            .sorted { ($0.language != videoLanguage ? 1 : 0, $0.language) < ($1.language != videoLanguage ? 1 : 0, $1.language) }
    }

    /// Something the server is still doing that will change the list.
    var isWorking: Bool {
        versions.contains { $0.state == .inProgress } || list.claims.contains { $0.status == .queued }
    }

    /// What a translation can start from. A translation is never translated again: the server refuses it.
    var translationSources: [CaptionVersion] { versions.filter(canTranslate(from:)) }

    private func canTranslate(from version: CaptionVersion) -> Bool {
        version.state == .ready && version.cueCount > 0 && version.kind != .translate
    }

    /// Whether the version's own menu offers to translate it.
    func offersTranslation(of version: CaptionVersion) -> Bool { canTranslate && canTranslate(from: version) }

    /// The published version of the video's own language, else its newest; another language only when it has none.
    var defaultSource: CaptionVersion? {
        let sources = translationSources
        let spoken = sources.filter { $0.language == videoLanguage }
        for candidates in [spoken, sources] where !candidates.isEmpty {
            return candidates.first(where: \.published) ?? candidates.first
        }
        return nil
    }

    var canTranslate: Bool { minutes?.translation != nil && !translationSources.isEmpty }

    // MARK: Loading

    func refresh() async {
        do {
            async let versions = captions.captionVersions(videoID: videoID, channelID: channelID)
            async let jobs = captions.captionJobs(videoID: videoID, channelID: channelID)
            list = try await versions
            self.jobs = (try? await jobs) ?? self.jobs
            load = .loaded
        } catch is CancellationError {
        } catch {
            AUNLog.studio.error("Caption versions failed: \(error)")
            if load != .loaded { load = .failed }
        }
        if let fresh = try? await captions.captionMinutes(videoID: videoID, channelID: channelID) { minutes = fresh }
    }

    /// Reloads with backoff while the server works, so a finished run shows up on its own.
    func poll() async {
        while !Task.isCancelled {
            await refresh()
            guard isWorking else {
                pollDelay = .seconds(2)
                return
            }
            do { try await pause(pollDelay) } catch { return }
            pollDelay = min(pollDelay * 2, .seconds(30))
        }
    }

    // MARK: Actions

    @discardableResult
    private func run(_ action: () async throws -> Void) async -> Bool {
        busy = true
        defer { busy = false }
        do {
            try await action()
            return true
        } catch {
            AUNLog.studio.error("Caption action failed: \(error)")
            message = Self.message(for: error)
            // Deleted or changed somewhere else: show what is there now.
            let stale: [CoreError] = [
                .notFound, .conflict("draft_conflict"), .conflict("version_published"), .conflict("version_in_progress"),
                .conflict("version_not_ready"),
            ]
            if let error = error as? CoreError, stale.contains(error) {
                await refresh()
            }
            return false
        }
    }

    /// Sends one press. When the connection drops before the answer, the same press goes once more with its own id, so
    /// it starts one run whether or not the first one arrived.
    private func press<T: Sendable>(_ send: (UUID) async throws -> T) async throws -> T {
        let request = UUID()
        do {
            return try await send(request)
        } catch CoreError.offline {
            try await pause(.seconds(1))
            return try await send(request)
        }
    }

    private func started(_ new: [CaptionJob]) async {
        jobs.removeAll { job in new.contains { $0.id == job.id } }
        jobs.insert(contentsOf: new, at: 0)
        pollDelay = .seconds(2)
        await refresh()
    }

    /// Always a new version, also while another run is under way.
    func transcribe(language: String) async {
        await run {
            let job = try await press {
                try await captions.startCaptionJob(
                    videoID: videoID, language: language, requestID: $0, channelID: channelID)
            }
            await started([job])
        }
    }

    @discardableResult
    func translate(from source: CaptionVersion, into languages: [String]) async -> Bool {
        await run {
            let jobs = try await press {
                try await captions.startCaptionTranslations(
                    videoID: videoID, source: source, languages: languages, requestID: $0, channelID: channelID)
            }
            message = ("studio.captions.translate.started", [])
            await started(jobs)
        }
    }

    /// Whether a failed run can be started again from here: its input is on the server.
    func canRetry(_ version: CaptionVersion) -> Bool {
        switch version.kind {
        case .transcribe: true
        case .translate: retrySource(of: version) != nil
        default: false
        }
    }

    private func retrySource(of version: CaptionVersion) -> CaptionVersion? {
        translationSources.first { $0.id == version.sourceVersionID }
            ?? translationSources.first { $0.isDraft && $0.language == version.sourceLanguage }
    }

    /// Starts the failed run again as a new version; the failed one stays in the list until it is deleted.
    func retry(_ version: CaptionVersion) async {
        if version.kind == .transcribe {
            await transcribe(language: version.language)
        } else if let source = retrySource(of: version) {
            await translate(from: source, into: [version.language])
        }
    }

    func cancel(_ job: CaptionJob) async {
        await run {
            let cancelled = try await captions.cancelCaptionJob(videoID: videoID, jobID: job.id, channelID: channelID)
            if let index = jobs.firstIndex(where: { $0.id == job.id }) { jobs[index] = cancelled }
            message = ("studio.captions.jobs.cancelled", [])
            await refresh()
        }
    }

    func publish(_ version: CaptionVersion) async {
        await run {
            _ = try await captions.publishCaptionVersion(
                videoID: videoID, id: version.id, baseVersion: version.revision, channelID: channelID)
            message = ("studio.captions.published", [])
            await refresh()
        }
    }

    func unpublish(_ version: CaptionVersion) async {
        await run {
            _ = try await captions.unpublishCaptionVersion(videoID: videoID, id: version.id, channelID: channelID)
            message = ("studio.captions.unpublished", [])
            await refresh()
        }
    }

    func delete(_ version: CaptionVersion) async {
        await run {
            try await captions.deleteCaptionVersion(videoID: videoID, id: version.id, channelID: channelID)
            list.versions.removeAll { $0.id == version.id }
            message = ("studio.captions.deleted", [])
        }
    }

    func download(_ version: CaptionVersion, as format: CaptionFileFormat) async {
        await run {
            let data = try await captions.downloadCaptionVersion(
                videoID: videoID, id: version.id, format: format, channelID: channelID)
            let number = version.isDraft ? "" : "-v\(version.number)"
            export = CaptionExport(file: CaptionFile(data: data), format: format, name: "captions-\(version.language)\(number)")
        }
    }

    /// Sends a transcript made on this computer; it becomes a new version. The transcript carries its own id, so sending
    /// it again after a failure never makes two.
    func submit(_ transcript: OnDeviceTranscript, language: String) async -> Bool {
        await run {
            _ = try await captions.submitOnDeviceTranscript(
                videoID: videoID, language: language, transcript: transcript, channelID: channelID)
            message = ("studio.captions.onDevice.sent", [])
            pollDelay = .seconds(2)
            await refresh()
        }
    }

    static func message(for error: any Error) -> StudioMessage? {
        let key: String
        switch error as? CoreError {
        case .conflict("claim_pending", _): key = "studio.error.captions.pending"
        case .conflict("draft_conflict", _): key = "studio.error.captions.conflict"
        case .conflict("version_published", _): key = "studio.error.captions.published"
        case .conflict("source_is_translation", _): key = "studio.error.captions.sourceIsTranslation"
        case .conflict("language_cap", _): key = "studio.error.captions.languages"
        case .conflict("job_finishing", _): key = "studio.error.captions.finishing"
        case .conflict("version_in_progress", _), .conflict("version_not_ready", _): key = "studio.error.captions.notReady"
        case .invalid("draft_empty"): key = "studio.error.captions.empty"
        // Only a server without versions refuses these: nothing was lost, and the message says what to do.
        case .conflict("draft_exists", _): key = "studio.error.captions.draftKept"
        case .conflict("replaces_upload", _): key = "studio.error.captions.uploadKept"
        case .notFound: key = "studio.error.captions.gone"
        case .refused(let refusal) where refusal.code == Refusal.upgradeRequired: key = "studio.error.captions.minutes"
        case .http(status: 402): key = "studio.error.captions.minutes"
        case .invalid("invalid_transcript"): key = "studio.error.captions.transcript"
        case .invalid("language_not_offered"), .invalid("unsupported_language"): key = "studio.error.captions.language"
        default:
            return StudioFailure.message(error)
        }
        return (key, [])
    }

    /// Why a run failed, in words; the server's codes are never shown.
    static func failureKey(_ version: CaptionVersion, _ job: CaptionJob?) -> String {
        let known = [
            "audio_unavailable", "transcription_failed", "no_speech", "language_unsupported", "video_gone", "source_missing",
            "source_changed", "translation_failed", "transcript_gone",
        ]
        if let error = version.error ?? job?.error, known.contains(error) { return "studio.captions.failed.\(error)" }
        return version.kind == .translate ? "studio.captions.failed.translation_failed" : "studio.captions.failed.failed"
    }
}

/// The cue editor of one version: undo/redo over the cues, save over the loaded version, publish what is saved.
@MainActor @Observable
final class CaptionEditorModel {
    enum Save: Equatable { case saved, unsaved, saving, failed, conflict }

    let videoID: String
    let channelID: String
    /// The version as the list had it; editing changes this one and no other.
    let opened: CaptionVersion
    let services: StudioServices
    private(set) var version: CaptionVersion?
    private(set) var history = SnapshotHistory<[CaptionCue]>([])
    private(set) var save: Save = .saved
    private(set) var loadFailed = false
    var selection: CaptionCue.ID?
    var message: StudioMessage?
    /// The cues the server has: what was loaded, then what each save sent. Anything else on screen is unsaved.
    private var savedCues: [CaptionCue] = []
    /// The save or publish on its way. Each one names the revision it builds on, so they go one at a time.
    private var underWay: Task<Bool, Never>?

    init(videoID: String, channelID: String, version: CaptionVersion, services: StudioServices) {
        self.videoID = videoID
        self.channelID = channelID
        opened = version
        self.services = services
    }

    var language: String { opened.language }
    /// The last save did not go through, so leaving throws edits away.
    var losesEdits: Bool { [.failed, .conflict].contains(save) }
    var cues: [CaptionCue] { history.current }
    var selectedIndex: Int? { selection.flatMap { id in cues.firstIndex { $0.id == id } } }

    /// `selectsFirst`: where the list and the caption are side by side, the first one is open from the start.
    func load(selectsFirst: Bool = true) async {
        do {
            let text = try await services.captions.captionVersion(videoID: videoID, id: opened.id, channelID: channelID)
            version = text.version
            history.reset(text.cues)
            savedCues = text.cues
            save = .saved
            loadFailed = false
            if selection == nil, selectsFirst { selection = text.cues.first?.id }
        } catch is CancellationError {
        } catch {
            AUNLog.studio.error("Caption version failed: \(error)")
            loadFailed = version == nil
        }
    }

    /// Counts edits, so the view can save a moment after the last one.
    private(set) var editCount = 0
    private var typing: (cue: String, segment: Int, at: Date)?

    /// Applies an edit to a copy of the cues; recorded only when something changed.
    func edit(amending: Bool = false, _ change: (inout [CaptionCue]) -> Void) {
        var next = cues
        change(&next)
        guard next != cues else { return }
        if amending { history.amend(next) } else { history.record(next) }
        if !amending { typing = nil }
        save = .unsaved
        editCount += 1
    }

    /// Typing in one segment within a second and a half of the last keystroke is one undo step.
    func setText(_ text: String, cue index: Int, segment: Int, now: Date = Date()) {
        guard cues.indices.contains(index) else { return }
        let id = cues[index].id
        let continuing = typing.map { $0.cue == id && $0.segment == segment && now.timeIntervalSince($0.at) < 1.5 } ?? false
        edit(amending: continuing) { CueEditing.setText(text, cue: index, segment: segment, in: &$0) }
        typing = (id, segment, now)
    }

    func split(at offset: Int, segment: Int) {
        guard let index = selectedIndex else { return }
        edit { CueEditing.split(cue: index, segment: segment, at: offset, in: &$0) }
    }

    func mergeWithNext() {
        guard let index = selectedIndex else { return }
        edit { CueEditing.mergeWithNext(cue: index, in: &$0) }
    }

    func nudge(_ edge: CueEditing.Edge, by delta: Int) {
        guard let index = selectedIndex else { return }
        edit { CueEditing.nudge(edge, by: delta, cue: index, in: &$0) }
    }

    func deleteSelected() {
        guard let index = selectedIndex else { return }
        edit { CueEditing.delete(cue: index, in: &$0) }
        selection = cues.indices.contains(index) ? cues[index].id : cues.last?.id
    }

    func undo() {
        guard history.undo() != nil else { return }
        typing = nil
        save = .unsaved
        editCount += 1
    }

    func redo() {
        guard history.redo() != nil else { return }
        typing = nil
        save = .unsaved
        editCount += 1
    }

    var canUndo: Bool { history.canUndo }
    var canRedo: Bool { history.canRedo }

    /// Saves the cues as they are now. An edit made while the save is on its way stays unsaved.
    @discardableResult
    func saveNow() async -> Bool {
        await request { await self.send() }
    }

    /// Saves until nothing is left unsaved, edits made on the way included.
    func saveAll() async -> Bool {
        await request { await self.sendAll() }
    }

    /// Called after each edit, in a task the next edit cancels: only the wait is cancelled, never a save on its way.
    func saveAfterEdit(delay: Duration = .seconds(2)) async {
        try? await Task.sleep(for: delay)
        guard !Task.isCancelled, save != .conflict else { return }
        await saveNow()
    }

    /// Saves everything first, then publishes the saved version.
    func publish() async -> Bool {
        await request {
            guard await self.sendAll(), let version = self.version else { return false }
            do {
                self.version = try await self.services.captions.publishCaptionVersion(
                    videoID: self.videoID, id: self.opened.id, baseVersion: version.revision, channelID: self.channelID)
                self.message = ("studio.captions.published", [])
                return true
            } catch {
                AUNLog.studio.error("Publishing captions failed: \(error)")
                self.message = CaptionsModel.message(for: error)
                return false
            }
        }
    }

    /// Runs after the request under way, in a task of the model's own that no view can cancel.
    private func request(_ work: @escaping @MainActor () async -> Bool) async -> Bool {
        while let underWay { _ = await underWay.value }
        let task = Task {
            let done = await work()
            underWay = nil
            return done
        }
        underWay = task
        return await task.value
    }

    private func sendAll() async -> Bool {
        while cues != savedCues {
            guard await send() else { return false }
        }
        return true
    }

    private func send() async -> Bool {
        guard let version else { return false }
        let sent = cues
        guard sent != savedCues else {
            save = .saved
            return true
        }
        save = .saving
        do {
            self.version = try await services.captions.saveCaptionVersion(
                videoID: videoID, id: opened.id, baseVersion: version.revision, cues: sent, channelID: channelID)
            savedCues = sent
            save = cues == sent ? .saved : .unsaved
            return true
        } catch CoreError.conflict("draft_conflict", _) {
            save = .conflict
        } catch {
            AUNLog.studio.error("Saving captions failed: \(error)")
            save = .failed
            message = CaptionsModel.message(for: error)
        }
        return false
    }
}
