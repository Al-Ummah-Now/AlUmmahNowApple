import AUNCoreBridge
import AUNDesign
import Foundation
import Testing
import os

@testable import AUNStudio

/// Records what the queue asks Studio for, so a re-upload can be told from a new upload.
private actor ReuploadStudio: StudioServicing {
    var calls: [String] = []
    var reportReasons: [String] = []
    var rejectReport = false
    func rejectReports() { rejectReport = true }
    var holdReport = false
    func setHoldReport(_ held: Bool) { holdReport = held }
    var completed = false
    func markCompleted() { completed = true }
    let earlier: (id: String, size: Int64)?

    init(earlier: (id: String, size: Int64)? = nil) { self.earlier = earlier }

    func channels() async throws -> [StudioChannel] { FixtureStudioService.channels }
    func playlists(channelID: String) async throws -> [StudioPlaylist] { [] }
    func initiateUpload(_ upload: UploadInitiation, channelID: String) async throws -> UploadTicket {
        calls.append("initiate")
        return UploadTicket(videoID: "new", tusSessionID: "s", chunkSize: 1 << 20)
    }
    func resumeUpload(videoID: String, channelID: String) async throws -> UploadTicket {
        calls.append("resume:\(videoID)")
        if completed { throw UploadAlreadyCompleted() }
        return UploadTicket(
            videoID: videoID, tusSessionID: "s2", chunkSize: 1 << 20, tusUploadID: earlier?.id,
            tusUploadFileSize: earlier?.size)
    }
    func reportUploadFailure(videoID: String, reason: String, channelID: String, accountID: String?) async throws {
        reportReasons.append(reason)
        if rejectReport { throw CoreError.offline }
        calls.append("failed:\(videoID)")
        while holdReport && !Task.isCancelled { try await Task.sleep(for: .milliseconds(10)) }
    }
    func completeUpload(videoID: String, fileSize: Int64, channelID: String) async throws {
        calls.append("complete:\(videoID):\(fileSize)")
    }
    func tusEndpoint() async throws -> (url: URL, headers: [String: String]) {
        (URL(string: "https://fixtures.invalid/api/videos/tus")!, [:])
    }
    func setLanguage(_ language: VideoLanguage, videoID: String, channelID: String) async throws {}
    func addToPlaylists(_ playlistIDs: [String], videoID: String, orderKey: String, channelID: String) async throws {}
    func schedule(videoID: String, at date: Date, timeZone: TimeZone, channelID: String) async throws {
        calls.append("schedule:" + videoID)
    }
}

/// Accepts every chunk and records which uploads were created or asked about.
private final class RecordingTransfer: TUSTransferring, @unchecked Sendable {
    var onOrphanCompletion: (@Sendable () -> Void)?
    private let lock = NSLock()
    private var _log: [String] = []
    var onOffset: (@Sendable () async throws -> Void)?
    let stale: Bool
    init(stale: Bool = false) { self.stale = stale }
    var log: [String] { lock.withLock { _log } }

    func create(endpoint: URL, headers: [String: String], size: Int64, metadata: [String: String]) async throws -> URL {
        lock.withLock { _log.append("create:\(metadata["videoId"] ?? "")") }
        if stale && log.count == 1 { throw CoreError.notFound }
        return endpoint.appending(path: "fresh")
    }
    func offset(of url: URL, headers: [String: String]) async throws -> Int64 {
        lock.withLock { _log.append("offset:\(url.lastPathComponent)") }
        try await onOffset?()
        return 0
    }
    func send(
        chunk file: URL, to url: URL, offset: Int64, headers: [String: String],
        progress: @escaping @Sendable (Int64) -> Void
    ) async throws -> Int64 {
        let size = ((try? FileManager.default.attributesOfItem(atPath: file.path())[.size]) as? NSNumber)?.int64Value ?? 0
        progress(size)
        return offset + size
    }
}

@MainActor
struct ReuploadFlowTests {
    private func file(_ name: String = "khutbah.mp4", bytes: Int = 1000) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appending(path: name)
        try Data(repeating: 7, count: bytes).write(to: url)
        return url
    }

    private func queue(_ studio: ReuploadStudio, _ transfer: any TUSTransferring = FixtureTUSTransfer(delay: .zero))
        -> UploadQueue
    {
        let store = UploadStore(url: FileManager.default.temporaryDirectory.appending(path: "r-\(UUID().uuidString).json"))
        let queue = UploadQueue(
            studio: studio, transfer: transfer, store: store, defaults: UserDefaults(suiteName: UUID().uuidString)!)
        queue.accountID = "a1"
        return queue
    }

    private func settle(_ queue: UploadQueue) async throws {
        for _ in 0..<200 {
            if !queue.jobs.contains(where: { $0.state == .waiting || $0.isActive }) { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        Issue.record("queue did not settle")
    }

    @Test func aPickIsComparedAndAMismatchOnlyWarns() throws {
        let model = ReuploadModel(
            video: reuploadVideo("Friday khutbah", original: "khutbah.mp4", size: 1000), channelID: "c1", accountID: "a1",
            language: .en, queue: queue(ReuploadStudio()))
        #expect(model.lookFor == "khutbah.mp4")
        #expect(model.lookForIsFileName)
        model.picked(PickedVideo.make(file: try file("khutbah.mp4"), ownsFile: false))
        #expect(model.check?.reason == .nameAndSize)
        #expect(model.check?.warn == false)

        let other = try file("holiday.mp4", bytes: 10)
        model.picked(PickedVideo.make(file: other, ownsFile: false))
        #expect(model.check?.warn == true)
        #expect(model.picked?.fileName == "holiday.mp4")

        model.picked(nil)
        #expect(model.error == "studio.reupload.unreadable")
        model.chooseAnother()
        #expect(model.picked == nil && model.check == nil && model.error == nil)
    }

    @Test func uploadingAgainGoesIntoTheSameVideoWithoutANewOne() async throws {
        let studio = ReuploadStudio()
        let queue = queue(studio)
        let model = ReuploadModel(
            video: reuploadVideo("Friday khutbah", original: "khutbah.mp4"), channelID: "c1", accountID: "a1", language: .en,
            queue: queue)
        model.upload(language: .en)
        #expect(queue.jobs.isEmpty, "nothing picked, nothing queued")

        model.picked(PickedVideo.make(file: try file(), ownsFile: false))
        model.upload(language: .en)
        #expect(model.showsProgress)
        #expect(model.picked == nil)
        let job = try #require(model.job)
        #expect(job.reuploadVideoID == "v1")
        #expect(job.videoID == "v1")
        #expect(job.title == "Friday khutbah")
        #expect(job.settings.visibility == .private)
        #expect(job.settings.tags == ["a", "b"])
        try await settle(queue)
        #expect(queue.jobs[0].state == .done)
        #expect(await studio.calls == ["resume:v1", "complete:v1:1000"])
        // A done job of before is not this upload any more
        #expect(ReuploadModel.activeJob(for: "v1", accountID: "a1", in: queue.jobs) == nil)
    }

    @Test func anEarlierUploadOfAnotherSizeIsNotContinued() async throws {
        let studio = ReuploadStudio(earlier: ("old", 999))
        let transfer = RecordingTransfer()
        let queue = queue(studio, transfer)
        let model = ReuploadModel(video: reuploadVideo("x"), channelID: "c1", accountID: "a1", language: .en, queue: queue)
        model.picked(PickedVideo.make(file: try file(), ownsFile: false))
        model.upload(language: .en)
        try await settle(queue)
        #expect(queue.jobs[0].state == .done)
        #expect(!transfer.log.contains("offset:old"))
        #expect(transfer.log.contains("create:v1"))
    }

    @Test func anEarlierUploadOfTheSameSizeIsContinued() async throws {
        let studio = ReuploadStudio(earlier: ("old", 1000))
        let transfer = RecordingTransfer()
        let queue = queue(studio, transfer)
        let model = ReuploadModel(video: reuploadVideo("x"), channelID: "c1", accountID: "a1", language: .en, queue: queue)
        model.picked(PickedVideo.make(file: try file(), ownsFile: false))
        model.upload(language: .en)
        try await settle(queue)
        #expect(transfer.log.first == "offset:old")
        #expect(!transfer.log.contains { $0.hasPrefix("create") })
    }

    @Test func retryReopensAfterReportingFailure() async throws {
        let studio = ReuploadStudio()
        let queue = queue(studio)
        let model = ReuploadModel(video: reuploadVideo("x"), channelID: "c1", accountID: "a1", language: .en, queue: queue)
        let source = try file()
        model.picked(PickedVideo.make(file: source, ownsFile: true))
        try FileManager.default.removeItem(at: source)
        model.upload(language: .en)
        try await settle(queue)
        #expect(queue.jobs.first?.state == .failed)
        for _ in 0..<100 where queue.reportedFailures.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(await studio.calls.contains("failed:v1"))
        try Data(repeating: 7, count: 1000).write(to: source)
        model.retry()
        try await settle(queue)
        #expect(queue.jobs.first?.state == .done)
        #expect(await studio.calls.filter { $0 == "resume:v1" }.count == 2)

    }

    @Test func replacementRemovesTheOldJobAndItsOwnedCopy() throws {
        let queue = queue(ReuploadStudio())
        queue.accountID = nil
        let paused = try file()
        let model = ReuploadModel(video: reuploadVideo("x"), channelID: "c1", accountID: "a1", language: .en, queue: queue)
        model.picked(PickedVideo.make(file: paused, ownsFile: true))
        model.upload(language: .en)
        let job = try #require(model.job)
        queue.pause(job.id)
        model.chooseAnother()
        #expect(queue.jobs.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: paused.path))
        let replacement = try file()
        model.picked(PickedVideo.make(file: replacement, ownsFile: true))
        model.upload(language: .en)
        var duplicate = job
        duplicate.state = .waiting
        queue.enqueue([duplicate])
        #expect(queue.jobs.map(\.id) == [duplicate.id])
        #expect(!FileManager.default.fileExists(atPath: replacement.path))
        #expect(ReuploadModel.activeJob(for: "v1", accountID: "another", in: queue.jobs) == nil)
    }

    private func queued(_ url: URL) -> UploadJob {
        var job = UploadJob(
            batchID: UUID(), index: 0, file: url, ownsFile: true, fileSize: 1000,
            mimeType: "video/mp4", title: "Friday khutbah", settings: UploadSettings(), channelID: "c1", accountID: "a1")
        job.reuploadVideoID = "v1"
        return job
    }

    @Test func removingACopyWaitsForItsReadersAndPreservesSharedFiles() async throws {
        let queue = queue(ReuploadStudio())
        queue.accountID = nil
        let url = try file()
        let job = queued(url)
        queue.enqueue([job])
        var release = false
        let reader = Task { @MainActor in while !release { await Task.yield() } }
        queue.preEncodeTasks[job.id] = reader
        queue.remove(job.id)
        #expect(FileManager.default.fileExists(atPath: url.path))
        let replacement = queued(url)
        queue.enqueue([replacement])
        release = true
        await reader.value
        await Task.yield()
        #expect(FileManager.default.fileExists(atPath: url.path))
        queue.enqueue([queued(url)])
        #expect(FileManager.default.fileExists(atPath: url.path))
    }

    @Test func slowReportReleasesTheUploadSlotBeforeItFinishes() async throws {
        let studio = ReuploadStudio(earlier: ("", 1000))
        await studio.setHoldReport(true)
        let queue = queue(studio)
        queue.enqueue([queued(try file())])
        try await settle(queue)
        #expect(queue.jobs.first?.state == .failed)
        #expect(queue.tasks.isEmpty)
        #expect(queue.completedReuploads(accountID: "a1", channelID: "c1").isEmpty)
        #expect(queue.finishedFailureReports.isEmpty)
        #expect(queue.reportedFailures.isEmpty)
        await studio.setHoldReport(false)
        for _ in 0..<100 where queue.reportedFailures.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(queue.reportedFailures["a1"]?["c1"] == 1)
    }

    @Test func removingOneWindowsJobPreservesAnotherWindowsSource() throws {
        let source = try file()
        let store = UploadStore(url: source.deletingLastPathComponent().appending(path: "uploads.json"))
        let first = UploadQueue(studio: ReuploadStudio(), transfer: RecordingTransfer(), store: store)
        let second = UploadQueue(studio: ReuploadStudio(), transfer: RecordingTransfer(), store: store)
        let original = queued(source)
        first.enqueue([original])
        var other = queued(source)
        other.reuploadVideoID = "v2"
        second.enqueue([other])
        first.remove(original.id)
        #expect(FileManager.default.fileExists(atPath: source.path))
        second.remove(other.id)
        #expect(!FileManager.default.fileExists(atPath: source.path))
    }

    @Test func retryDoesNotReloadTheFailedFilter() {
        let id = UUID()
        #expect(!ContentView.enteredTerminalState(previous: [id], current: []))
        #expect(ContentView.enteredTerminalState(previous: [], current: [id]))
    }

    @Test func pauseBeforeTransferStartsKeepsTheJobPaused() async throws {
        let studio = ReuploadStudio()
        let queue = queue(studio)
        let job = queued(try file())
        queue.enqueue([job])
        let task = try #require(queue.tasks[job.id])
        queue.pause(job.id)
        await task.value
        #expect(queue.job(job.id)?.state == .paused)
        #expect(await studio.calls.isEmpty)
    }

    @Test func accountCancellationPutsAJobBack() throws {
        let queue = queue(ReuploadStudio())
        queue.accountID = nil
        let job = queued(try file())
        queue.enqueue([job])
        queue.handleRunFailure(CoreError.cancelled, for: job)
        #expect(queue.job(job.id)?.state == .waiting)
        #expect(queue.job(job.id)?.failure == nil)
    }

    @Test func legacyQueueDecodesAndRestorationKeepsNewestReupload() throws {
        let file = try file()
        var legacy = queued(file)
        legacy.reuploadVideoID = nil
        legacy.ticket = UploadTicket(videoID: "v1", tusSessionID: "session", chunkSize: 1024)
        let newest = queued(file)
        let store = UploadStore(url: file.deletingLastPathComponent().appending(path: "uploads.json"))
        #expect(store.save([legacy, queued(file), newest]))
        let restored = UploadQueue(studio: ReuploadStudio(), transfer: RecordingTransfer(), store: store)
        #expect(restored.jobs.map(\.id) == [legacy.id, newest.id])
        #expect(restored.jobs.first?.ticket?.tusUploadFileSize == nil)
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    @Test(arguments: ["", "../other"]) func invalidTusIDFailsWithoutCreating(_ uploadID: String) async throws {
        let transfer = RecordingTransfer()
        let queue = queue(ReuploadStudio(earlier: (uploadID, 1000)), transfer)
        queue.enqueue([queued(try file())])
        try await settle(queue)
        #expect(queue.jobs.first?.state == .failed)
        #expect(transfer.log.isEmpty)
    }

    @Test func completedResumeFinishesWithoutSendingAgain() async throws {
        let studio = ReuploadStudio()
        await studio.markCompleted()
        let queue = queue(studio)
        let source = try file()
        var job = queued(source)
        job.settings.scheduleAt = Date().addingTimeInterval(3600)
        job.inFlight = 100
        queue.enqueue([job])
        let reader = Task { @MainActor in
            while !Task.isCancelled { await Task.yield() }
            #expect(FileManager.default.fileExists(atPath: source.path))
        }
        queue.preEncodeTasks[job.id] = reader
        try await settle(queue)
        reader.cancel()
        await reader.value
        #expect(await studio.calls == ["resume:v1", "schedule:v1"])
        #expect(queue.job(job.id)?.offset == job.fileSize)
        #expect(queue.job(job.id)?.inFlight == 0)
        #expect(queue.job(job.id)?.state == .done)
        #expect(!FileManager.default.fileExists(atPath: source.path))
    }

    @Test func expiredCreateGetsANewResumeTicket() async throws {
        let studio = ReuploadStudio()
        let queue = queue(studio, RecordingTransfer(stale: true))
        let model = ReuploadModel(video: reuploadVideo("x"), channelID: "c1", accountID: "a1", language: .en, queue: queue)
        model.picked(PickedVideo.make(file: try file(), ownsFile: true))
        model.upload(language: .en)
        try await settle(queue)
        #expect(model.job?.state == .done)
        #expect(await studio.calls == ["resume:v1", "resume:v1", "complete:v1:1000"])
    }

    @Test func dismissingDiscardsAnOwnedPick() throws {
        let model = ReuploadModel(
            video: reuploadVideo("Friday khutbah"), channelID: "c1", accountID: "a1", language: .en,
            queue: queue(ReuploadStudio()))
        let staged = try file()
        model.pickedCopy(staged)
        model.discardPick()
        #expect(model.picked == nil)
        #expect(!FileManager.default.fileExists(atPath: staged.path))
    }

    @Test func searchingAFolderRanksItsVideoFiles() async throws {
        let root = try file("khutbah-2026-12-06.mp4").deletingLastPathComponent()
        try Data(repeating: 1, count: 5).write(to: root.appending(path: "notes.txt"))
        try FileManager.default.createDirectory(at: root.appending(path: "old"), withIntermediateDirectories: true)
        try Data(repeating: 1, count: 5).write(to: root.appending(path: "old/holiday.mov"))
        let model = ReuploadModel(
            video: reuploadVideo("Friday khutbah", original: "khutbah-2026-12-06.mp4"), channelID: "c1", accountID: "a1",
            language: .en, queue: queue(ReuploadStudio()))
        #expect(model.query == "khutbah-2026-12-06")
        await model.search(folder: root)
        #expect(model.folderFiles.count == 2, "the text file is left out")
        #expect(model.results.map(\.url.lastPathComponent) == ["khutbah-2026-12-06.mp4"])
        #expect(model.results[0].reason == .filename)
        let hit = model.results[0].url
        let scoped = OSAllocatedUnfairLock(initialState: false)
        await model.pickFolderHit(
            hit,
            startAccess: { folder in
                #expect(folder == root)
                scoped.withLock { $0 = true }
                return true
            },
            stopAccess: { folder in
                #expect(folder == root)
                scoped.withLock { $0 = false }
            },
            importFile: { url in
                #expect(scoped.withLock { $0 })
                #expect(!Thread.isMainThread)
                return UploadView.importFile(url)
            })
        #expect(!scoped.withLock { $0 })
        let picked = try #require(model.picked)
        #if os(macOS)
            #expect(!picked.ownsFile)
            #expect(picked.bookmark != nil)
        #else
            #expect(picked.ownsFile)
        #endif
        model.discardPick()
        #expect(model.picked == nil)
        #expect(FileManager.default.fileExists(atPath: hit.path))
        model.query = ""
        #expect(model.results.count == 2)
    }
}

extension ReuploadFlowTests {
    @Test(arguments: [UploadJob.State.done, .failed, .paused]) func sameFileCanReplaceInactiveJob(_ state: UploadJob.State) throws
    {
        let queue = queue(ReuploadStudio())
        queue.accountID = nil
        let source = try file()
        var old = queued(source)
        old.ownsFile = false
        old.state = state
        let next = queued(source)
        queue.enqueue([old, next])
        #expect(queue.jobs.map(\.id) == [next.id])
    }

    @Test func dedupeSkipsWritingAndReservesOneSlotPerVideo() throws {
        let queue = queue(ReuploadStudio())
        queue.accountID = nil
        let source = try file()
        let first = queued(source)
        let next = queued(source)
        queue.enqueue([first])
        try FileManager.default.removeItem(at: queue.store.url)
        queue.enqueue([next])
        #expect(!FileManager.default.fileExists(atPath: queue.store.url.path))
        queue.jobs.append(next)
        queue.accountID = "a1"
        #expect(Set(queue.tasks.keys) == [first.id])
        queue.accountID = nil
    }

    @Test func takeoverPreservesLiveWorkAndPeerRecords() throws {
        let first = queue(ReuploadStudio())
        let peer = UploadQueue(studio: ReuploadStudio(), transfer: RecordingTransfer(), store: first.store)
        let live = queued(try file())
        first.enqueue([live])
        var other = queued(try file())
        other.reuploadVideoID = "v2"
        peer.enqueue([other])
        let stale = queued(try file())
        #expect(first.store.save([live, other, stale]))
        #expect(first.removeJobs(of: "absent"))
        #expect(first.jobs.map(\.id) == [live.id])
        #expect(first.tasks[live.id]?.isCancelled == false)
        #expect(Set(first.store.load().map(\.id)) == [live.id, other.id])
        first.accountID = nil
    }

    @Test func aPeerCannotUnlinkAnUnwindingReadersFile() async throws {
        let first = queue(ReuploadStudio())
        first.accountID = nil
        let peer = UploadQueue(studio: ReuploadStudio(), transfer: RecordingTransfer(), store: first.store)
        let source = try file()
        let one = queued(source)
        var two = queued(source)
        two.reuploadVideoID = "v2"
        first.enqueue([one])
        peer.enqueue([two])
        let reader = Task { @MainActor in #expect(FileManager.default.fileExists(atPath: source.path)) }
        first.preEncodeTasks[one.id] = reader
        first.remove(one.id)
        peer.remove(two.id)
        await reader.value
        for _ in 0..<100 where FileManager.default.fileExists(atPath: source.path) { await Task.yield() }
        #expect(!FileManager.default.fileExists(atPath: source.path))
    }

    @Test func rejectedReportStillFinishesRefreshWithEnglishReason() async throws {
        let studio = ReuploadStudio(earlier: ("", 1000))
        await studio.rejectReports()
        let queue = queue(studio)
        let job = queued(try file())
        queue.enqueue([job])
        try await settle(queue)
        for _ in 0..<100 where queue.finishedFailureReports.isEmpty { await Task.yield() }
        #expect(queue.finishedFailureReports["a1"]?["c1"] == 1)
        #expect(queue.reportedFailures.isEmpty)
        let reason = try #require(queue.job(job.id)?.failure)
        #expect(await studio.reportReasons == [L10n(.en)(reason)])
    }

    @Test(arguments: ["hold", "switch", "purge", "signOut"]) func accountChangesCancelPendingReport(_ operation: String)
        async throws
    {
        let studio = ReuploadStudio(earlier: ("", 1000))
        await studio.setHoldReport(true)
        let queue = queue(studio)
        let job = queued(try file())
        queue.enqueue([job])
        try await settle(queue)
        let report = try #require(queue.failureReports[job.id])
        switch operation {
        case "hold": try await queue.hold("a1")
        case "switch": queue.accountID = "a2"
        case "signOut": #expect(queue.discardJobs(of: "a1"))
        default: try queue.purgeJobs(of: "a1")
        }
        #expect(report.isCancelled)
        await studio.setHoldReport(false)
        await report.value
        #expect(queue.reportedFailures.isEmpty)
    }

    @Test func expiredHeadDoesNotRestartAHeldJob() async throws {
        let transfer = RecordingTransfer()
        let studio = ReuploadStudio(earlier: ("prior", 1000))
        let queue = queue(studio, transfer)
        transfer.onOffset = { [weak queue] in
            await MainActor.run { [weak queue] in _ = queue?.heldAccounts.insert("a1") }
            throw CoreError.notFound
        }
        let job = queued(try file())
        queue.enqueue([job])
        await queue.tasks[job.id]?.value
        #expect(await studio.calls == ["resume:v1"])
        #expect(queue.job(job.id)?.state == .waiting)
    }

    @Test func browsingCopiesOffTheMainThread() async throws {
        let model = ReuploadModel(
            video: reuploadVideo("x"), channelID: "c1", accountID: "a1", language: .en, queue: queue(ReuploadStudio()))
        let source = try file()
        await model.pickFile(source) { url in
            #expect(!Thread.isMainThread)
            return PickedVideo.make(file: url, ownsFile: false)
        }
        #expect(model.picked?.file == source)
    }
}

/// The queue never calls these.
extension ReuploadStudio {
    func content(channelID: String, query: ContentQuery, cursor: String?) async throws -> ContentPage {
        ContentPage(items: [], cursor: nil)
    }
    func contentCounts(channelID: String) async throws -> ContentCounts { [:] }
    func updateVideo(_ id: String, _ edit: VideoEdit, channelID: String) async throws {}
    func deleteVideos(_ ids: [String], channelID: String) async throws -> BulkResult { BulkResult(items: []) }
    func bulkUpdate(_ ids: [String], _ changes: BulkChanges, channelID: String) async throws -> BulkResult {
        BulkResult(items: [])
    }
    func bulkSchedule(_ ids: [String], startAt: Date, intervalMinutes: Int, timeZone: TimeZone) async throws -> BulkResult {
        BulkResult(items: [])
    }
    func addToPlaylist(_ playlistID: String, videoIDs: [String], channelID: String) async throws {}
    func deletedVideos(channelID: String, cursor: String?) async throws -> (items: [DeletedVideo], cursor: String?) {
        ([], nil)
    }
    func restoreVideos(_ ids: [String]) async throws -> BulkResult { BulkResult(items: []) }
    func purgeVideos(_ ids: [String]) async throws -> BulkResult { BulkResult(items: []) }
    func channelStats(channelID: String, period: DateInterval) async throws -> ChannelStats { ChannelStats(totalViews: 0) }
    func videoStats(videoID: String, period: DateInterval) async throws -> VideoStats {
        VideoStats(videoID: videoID, title: "", views: 0)
    }
}
