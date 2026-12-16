import AUNCoreBridge
import AUNDesign
import Foundation
import Testing
import os

@testable import AUNStudio

private func video(
    _ title: String, original: String? = nil, size: Int64? = nil, localized: LocalizedText? = nil,
    status: StudioStatus = .failed, kind: String? = "upload", recovery: String? = "upload_again"
) -> StudioVideo {
    StudioVideo(
        id: "v1", title: title, titleLocalized: localized, description: "About it", isPublic: false,
        tags: ["a", " ", "b "], uploadStatus: "failed", studioStatus: status, failureKind: kind,
        originalFilename: original, fileSize: size, failureRecovery: recovery)
}

private func f(_ path: String, _ size: Int64 = 100) -> (url: URL, size: Int64) { (URL(filePath: path), size) }

private func names(_ hits: [ReuploadFileHit]) -> [String] { hits.map(\.url.lastPathComponent) }

/// The re-upload matcher, on the same cases as Desktop's ReuploadFileSearchTests (AlUmmahNowDesktop#200) and Android's
/// ReuploadMatcherTest, so a file is judged the same on every platform; then the after-pick check mobile adds.
struct ReuploadMatcherTests {
    @Test func looksForTheOriginalFileNameElseTheTitle() {
        let named = ReuploadMatcher.lookFor(video("Seerah 11", original: " seerah-ep11 final.MP4 "), language: .en)
        #expect(named.text == "seerah-ep11 final.MP4")
        #expect(named.isFileName)
        #expect(
            ReuploadMatcher.initialQuery(video("Seerah 11", original: "seerah-ep11 final.MP4"), language: .en)
                == "seerah-ep11 final")
        #expect(ReuploadMatcher.lookFor(video("Seerah 11"), language: .en) == ("Seerah 11", false))
        #expect(ReuploadMatcher.lookFor(video("Seerah 11", original: "   "), language: .en) == ("Seerah 11", false))
        let both = video("Seerah 11", localized: LocalizedText(en: "Seerah 11", ar: "السيرة ١١"))
        #expect(ReuploadMatcher.lookFor(both, language: .ar).text == "السيرة ١١")
        #expect(ReuploadMatcher.initialQuery(both, language: .ar) == "السيرة ١١")
    }

    @Test(arguments: [
        ("إيمان", "ايمان"), ("آيات القرآن", "ايات القران"), ("خطبة الجمعة", "خطبه الجمعه"), ("فتاوى", "فتاوي"),
        ("مسؤول", "مسوول"), ("ٱلرَّحْمَٰن", "الرحمن"), ("الحلقة ١٢", "الحلقه 12"), ("Part_۳", "part 3"),
    ])
    func foldsTheLettersWrittenEitherWay(text: String, expected: String) {
        #expect(ReuploadMatcher.key(text) == expected)
    }

    @Test func findsArabicNamesWrittenAnotherWay() {
        let hits = ReuploadMatcher.rank(
            [f("/v/خطبه الجمعه الحلقه 3.mp4"), f("/v/other.mp4")], video: video("x"), query: "خُطْبَة الجُمُعَة الحلقة ٣")
        #expect(names(hits) == ["خطبه الجمعه الحلقه 3.mp4"])
    }

    @Test func theSameFileNameComesFirstThenTheTitleThenTheMostWords() {
        let v = video("Seerah the Makkan years episode 11", original: "seerah-ep11.mp4")
        let files = [
            f("/v/seerah episode 2.mp4"), f("/v/Seerah the Makkan years episode 11.mov"), f("/v/seerah_ep11.mp4"),
            f("/v/seerah the makkan years.mp4"), f("/v/holiday.mp4"),
        ]
        let hits = ReuploadMatcher.rank(files, video: v, query: "seerah episode 11")
        // One searched word of three is too few: "seerah the makkan years" and "holiday" are left out
        #expect(names(hits) == ["seerah_ep11.mp4", "Seerah the Makkan years episode 11.mov", "seerah episode 2.mp4"])
        #expect(hits[0].reason == .filename)
        #expect(hits[1].reason == .title)
        #expect(hits[2].reason == nil)
    }

    @Test func theSizeTheServerKeptRaisesAFileAndKeepsItListed() {
        let files = [f("/v/khutbah a.mp4", 10), f("/v/VID_0042.mp4", 5000), f("/v/khutbah b.mp4", 20)]
        let hits = ReuploadMatcher.rank(files, video: video("Friday khutbah", size: 5000), query: "khutbah")
        #expect(names(hits).first == "VID_0042.mp4")
        #expect(hits[0].reason == .size)
        #expect(hits.count == 3)
    }

    @Test func nameAndSizeTogetherIsTheStrongest() {
        let v = video("Friday khutbah", original: "khutbah.mp4", size: 5000)
        let hits = ReuploadMatcher.rank([f("/v/other.mp4", 5000), f("/v/khutbah.mp4", 5000)], video: v, query: "")
        #expect(names(hits).first == "khutbah.mp4")
        #expect(hits[0].reason == .nameAndSize)
    }

    @Test func anEmptySearchListsEveryFileInNaturalOrder() {
        let hits = ReuploadMatcher.rank(
            [f("/v/part 10.mp4"), f("/v/part 2.mp4"), f("/v/part 1.mp4")], video: video("x"), query: "  ")
        #expect(names(hits) == ["part 1.mp4", "part 2.mp4", "part 10.mp4"])
    }

    @Test func leavesOutFilesWithTooFewOfTheWords() {
        #expect(
            names(ReuploadMatcher.rank([f("/v/kahf.mp4"), f("/v/seerah.mp4")], video: video("x"), query: "Kahf")) == ["kahf.mp4"])
        #expect(ReuploadMatcher.rank([f("/v/kahf.mp4")], video: video("x"), query: "nothing like it").isEmpty)
    }

    @Test func aFolderNameCountsForLess() {
        let hits = ReuploadMatcher.rank(
            [f("/v/kahf/part 1.mp4"), f("/v/kahf part 1.mp4")], video: video("x"), query: "kahf part 1",
            root: URL(filePath: "/v"))
        #expect(names(hits) == ["kahf part 1.mp4", "part 1.mp4"])
        #expect(hits[0].folder == "")
        #expect(hits[1].folder == "kahf")
    }

    @Test func arabicDigitsMatchLatinDigits() {
        let hits = ReuploadMatcher.rank([f("/v/الحلقة 11.mp4"), f("/v/الحلقة 12.mp4")], video: video("x"), query: "الحلقة ١١")
        #expect(names(hits).first == "الحلقة 11.mp4")
    }

    @Test func theTitleMatchesArabicNamesWrittenAnotherWay() {
        let check = ReuploadMatcher.check(video("خطبة الجمعة: الصبر"), name: "خطبه الجمعه الصبر.mp4", size: 100)
        #expect(check.reason == .title)
        #expect(!check.warn)
    }

    // MARK: After a pick

    @Test func theSameNameAndSizeIsNotWarnedAbout() {
        let check = ReuploadMatcher.check(
            video("Friday khutbah", original: "Khutbah 12.MP4", size: 5000), name: "khutbah_12.mp4", size: 5000)
        #expect(check.reason == .nameAndSize)
        #expect(!check.warn)
    }

    @Test func aRenamedFileOfTheKeptSizeIsNotWarnedAbout() {
        // Photos gives its own names: the size vouches for it
        let check = ReuploadMatcher.check(
            video("Friday khutbah", original: "khutbah.mp4", size: 5000), name: "IMG_4021.MOV", size: 5000)
        #expect(check.reason == .size)
        #expect(!check.warn)
    }

    @Test func anotherSizeIsWarnedAboutEvenWithTheSameName() {
        let check = ReuploadMatcher.check(
            video("Friday khutbah", original: "khutbah.mp4", size: 5000), name: "khutbah.mp4", size: 4000)
        #expect(check.reason == .filename)
        #expect(check.sizeDiffers)
        #expect(check.warn)
    }

    @Test func anotherNameWithNoKeptSizeIsWarnedAbout() {
        let check = ReuploadMatcher.check(video("Friday khutbah", original: "khutbah.mp4"), name: "holiday.mp4", size: 4000)
        #expect(check.reason == nil)
        #expect(check.nameDiffers)
        #expect(!check.sizeDiffers)
        #expect(check.warn)
    }

    @Test func theTitleInAnyLanguageIsAName() {
        let v = video("Friday khutbah", localized: LocalizedText(ar: "خطبة الجمعة"))
        #expect(!ReuploadMatcher.check(v, name: "خطبه الجمعه.mov", size: 1).warn)
    }

    @Test func onlyAFailedUploadNeedsUploadingAgain() {
        #expect(video("x").needsUploadAgain)
        #expect(!video("x", recovery: "process_again").needsUploadAgain)
        #expect(!video("x", kind: "publish").needsUploadAgain)
        #expect(!video("x", status: .published).needsUploadAgain)
    }

    /// The sizes the warning compares, as the creator reads them: Arabic digits, and a decimal point that is U+066B
    /// «٫» (SF Arabic draws it like a comma, so only its code point tells).
    @Test func sizesReadAsTheCreatorWritesThem() {
        #expect(DisplayFormat.fileSize(512_000_000, .ar) == "٥١٢ ميغابايت")
        #expect(DisplayFormat.fileSize(734_003_200, .ar) == "٧٣٤ ميغابايت")
        #expect(DisplayFormat.fileSize(512_000_000, .en) == "512 MB")
        let decimal = DisplayFormat.fileSize(1_400_000_000, .ar)
        #expect(decimal == "١٫٤ غيغابايت")
        #expect(decimal.unicodeScalars.contains("\u{066B}"))
        #expect(!decimal.unicodeScalars.contains(","))
        #expect(!decimal.unicodeScalars.contains("\u{060C}"))
    }

    @Test func readsTheFieldsTheServerKept() throws {
        let json = """
            {"id":"v9","title":"T","originalFilename":"a.mp4","fileSize":42,"failureKind":"upload",
             "processingFailure":{"recovery":"upload_again"},"studioStatus":"failed"}
            """
        let v = try JSONDecoder().decode(StudioVideo.self, from: Data(json.utf8))
        #expect(v.originalFilename == "a.mp4")
        #expect(v.fileSize == 42)
        #expect(v.failureRecovery == "upload_again")
    }
}

/// Records what the queue asks Studio for, so a re-upload can be told from a new upload.
private actor ReuploadStudio: StudioServicing {
    var calls: [String] = []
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
    func schedule(videoID: String, at date: Date, timeZone: TimeZone, channelID: String) async throws {}
}

/// Accepts every chunk and records which uploads were created or asked about.
private final class RecordingTransfer: TUSTransferring, @unchecked Sendable {
    var onOrphanCompletion: (@Sendable () -> Void)?
    private let lock = NSLock()
    private var _log: [String] = []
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
        let queue = UploadQueue(studio: studio, transfer: transfer, store: store)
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
            video: video("Friday khutbah", original: "khutbah.mp4", size: 1000), channelID: "c1", accountID: "a1",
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
            video: video("Friday khutbah", original: "khutbah.mp4"), channelID: "c1", accountID: "a1", language: .en,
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
        let model = ReuploadModel(video: video("x"), channelID: "c1", accountID: "a1", language: .en, queue: queue)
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
        let model = ReuploadModel(video: video("x"), channelID: "c1", accountID: "a1", language: .en, queue: queue)
        model.picked(PickedVideo.make(file: try file(), ownsFile: false))
        model.upload(language: .en)
        try await settle(queue)
        #expect(transfer.log.first == "offset:old")
        #expect(!transfer.log.contains { $0.hasPrefix("create") })
    }

    @Test func retryReopensAfterReportingFailure() async throws {
        let studio = ReuploadStudio()
        let queue = queue(studio)
        let model = ReuploadModel(video: video("x"), channelID: "c1", accountID: "a1", language: .en, queue: queue)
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
        let model = ReuploadModel(video: video("x"), channelID: "c1", accountID: "a1", language: .en, queue: queue)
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
        let model = ReuploadModel(video: video("x"), channelID: "c1", accountID: "a1", language: .en, queue: queue)
        let source = try file()
        model.picked(PickedVideo.make(file: source, ownsFile: true))
        model.upload(language: .en)
        try await settle(queue)
        #expect(await studio.calls == ["resume:v1"])
        #expect(model.job?.state == .done)
        #expect(!FileManager.default.fileExists(atPath: source.path))
    }

    @Test func expiredCreateGetsANewResumeTicket() async throws {
        let studio = ReuploadStudio()
        let queue = queue(studio, RecordingTransfer(stale: true))
        let model = ReuploadModel(video: video("x"), channelID: "c1", accountID: "a1", language: .en, queue: queue)
        model.picked(PickedVideo.make(file: try file(), ownsFile: true))
        model.upload(language: .en)
        try await settle(queue)
        #expect(model.job?.state == .done)
        #expect(await studio.calls == ["resume:v1", "resume:v1", "complete:v1:1000"])
    }

    @Test func dismissingDiscardsAnOwnedPick() throws {
        let model = ReuploadModel(
            video: video("Friday khutbah"), channelID: "c1", accountID: "a1", language: .en, queue: queue(ReuploadStudio()))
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
            video: video("Friday khutbah", original: "khutbah-2026-12-06.mp4"), channelID: "c1", accountID: "a1",
            language: .en, queue: queue(ReuploadStudio()))
        #expect(model.query == "khutbah-2026-12-06")
        await model.search(folder: root)
        #expect(model.folderFiles.count == 2, "the text file is left out")
        #expect(names(model.results) == ["khutbah-2026-12-06.mp4"])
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
