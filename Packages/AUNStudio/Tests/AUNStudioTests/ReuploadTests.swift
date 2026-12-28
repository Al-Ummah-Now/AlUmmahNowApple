import AUNCoreBridge
import AUNDesign
import Foundation
import Testing
import os

@testable import AUNStudio

@MainActor
@Suite(.timeLimit(.minutes(2)))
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
        queue.setSignedInAccounts(["a1"])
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
        var services = StudioServices.fixtures(signedIn: true)
        services.accounts = FixtureAccountService(signedIn: [StudioAccount(id: "a1")])
        let session = StudioSession(services: services, uploads: queue, authenticator: FixtureWebAuthenticator())
        await session.start()
        let failed = try #require(model.job)
        #expect(await session.resumeUpload(failed))
        try await settle(queue)
        #expect(queue.jobs.first?.state == .done)
        // Not asked for a file that is not there.
        #expect(await studio.calls.filter { $0 == "resume:v1" }.count == 1)
    }

    @Test func replacementRemovesTheOldJobAndItsOwnedCopy() throws {
        let queue = queue(ReuploadStudio())
        queue.heldAccounts.insert("a1")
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
        #expect(queue.jobs.map(\.id) == [model.jobID])
        #expect(FileManager.default.fileExists(atPath: replacement.path))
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
        queue.heldAccounts.insert("a1")
        let url = try file()
        let job = queued(url)
        queue.enqueue([job])
        let release = OSAllocatedUnfairLock(initialState: false)
        let reader = Task { while !release.withLock({ $0 }) { await Task.yield() } }
        queue.preEncodeTasks[job.id] = reader
        queue.remove(job.id)
        #expect(FileManager.default.fileExists(atPath: url.path))
        let replacement = queued(url)
        queue.enqueue([replacement])
        release.withLock { $0 = true }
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
        queue.heldAccounts.insert("a1")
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
        let older = queued(file)
        var newest = queued(file)
        newest.createdAt = Date().addingTimeInterval(1)
        legacy.createdAt = nil
        let store = UploadStore(url: file.deletingLastPathComponent().appending(path: "uploads.json"))
        #expect(store.save([legacy, newest, older]))
        let restored = UploadQueue(studio: ReuploadStudio(), transfer: RecordingTransfer(), store: store)
        #expect(restored.jobs.map(\.id) == [legacy.id, newest.id])
        #expect(restored.jobs.first?.ticket?.tusUploadFileSize == nil)
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    @Test(arguments: [UploadJob.State.done, .failed, .paused]) func undatedRestoreProtectsUnfinishedJob(_ state: UploadJob.State)
        throws
    {
        let source = try file()
        let store = UploadStore(url: source.deletingLastPathComponent().appending(path: "uploads.json"))
        var unfinished = queued(source)
        unfinished.createdAt = nil
        var inactive = queued(source)
        inactive.createdAt = nil
        inactive.state = state
        #expect(store.save([unfinished, inactive]))
        let restored = UploadQueue(studio: ReuploadStudio(), transfer: RecordingTransfer(), store: store)
        #expect(restored.jobs.map(\.id) == [unfinished.id])
        #expect(store.load().map(\.id) == [unfinished.id])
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
                return try UploadView.importFile(url)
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
        queue.heldAccounts.insert("a1")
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
        queue.heldAccounts.insert("a1")
        let source = try file()
        let first = queued(source)
        let next = queued(source)
        queue.enqueue([first])
        try FileManager.default.removeItem(at: queue.store.url)
        queue.enqueue([next])
        #expect(!FileManager.default.fileExists(atPath: queue.store.url.path))
        queue.jobs.append(next)
        queue.release("a1")
        #expect(Set(queue.tasks.keys) == [first.id])
        queue.heldAccounts.insert("a1")
    }

    @Test func accountChangesReachEveryWindowUsingTheQueue() async throws {
        let services = StudioServices.fixtures(signedIn: true)
        let uploads = queue(ReuploadStudio())
        let first = StudioSession(services: services, uploads: uploads, authenticator: FixtureWebAuthenticator())
        let second = StudioRootView(session: first).session
        await first.start()
        let original = try #require(second.account?.id)
        let picked = try file()
        first.composer.add([try #require(PickedVideo.make(file: picked, ownsFile: true))])
        first.isDeletingAccount = true
        await second.signOut(original)
        await second.signIn(addingAccount: true)
        await second.start()
        #expect(first.account?.id == original && first.accounts.count == 1)
        first.isDeletingAccount = false
        await second.signIn(addingAccount: true)
        let added = try #require(first.account?.id)
        #expect(added != original)
        #expect(uploads.signedInAccounts == [original, added])
        await first.switchAccount(to: original)
        #expect(second.account?.id == original)
        await second.signOut(original)
        #expect(!FileManager.default.fileExists(atPath: picked.path))
        #expect(first.composer.files.isEmpty)
        #expect(first.account?.id == added)
        #expect(uploads.signedInAccounts == [added])
        await first.signOut(added)
        #expect(second.phase == .signedOut)
        #expect(uploads.signedInAccounts.isEmpty)
    }

    @Test func secondWindowObservesTheRunningReupload() async throws {
        let services = StudioServices.fixtures(signedIn: true)
        let queue = queue(ReuploadStudio(), FixtureTUSTransfer(delay: .seconds(30)))
        let session = StudioSession(services: services, uploads: queue, authenticator: FixtureWebAuthenticator())
        let first = StudioRootView(session: session).session
        let second = StudioRootView(session: session).session
        #expect(first.uploads === second.uploads)
        let job = queued(try file())
        first.uploads.enqueue([job])
        for _ in 0..<100 where queue.job(job.id)?.state != .uploading { try await Task.sleep(for: .milliseconds(10)) }
        let sheet = ReuploadModel(
            video: reuploadVideo("Friday khutbah"), channelID: "c1", accountID: "a1", language: .en, queue: second.uploads)
        #expect(sheet.job?.id == job.id)
        #expect(sheet.job?.state == .uploading)
        #expect(sheet.showsProgress)
        sheet.picked(PickedVideo.make(file: try file(), ownsFile: true))
        sheet.upload(language: .en)
        #expect(queue.jobs.map(\.id) == [job.id])
        sheet.discardPick()
        first.uploads.remove(job.id)
    }

    @Test func anotherJobCannotUnlinkAnUnwindingReadersFile() async throws {
        let first = queue(ReuploadStudio())
        first.heldAccounts.insert("a1")
        let source = try file()
        let one = queued(source)
        var two = queued(source)
        two.reuploadVideoID = "v2"
        first.enqueue([one])
        first.enqueue([two])
        let reader = Task { @MainActor in #expect(FileManager.default.fileExists(atPath: source.path)) }
        first.preEncodeTasks[one.id] = reader
        first.remove(one.id)
        first.remove(two.id)
        await reader.value
        for _ in 0..<100 where FileManager.default.fileExists(atPath: source.path) { await Task.yield() }
        #expect(!FileManager.default.fileExists(atPath: source.path))
    }

    @Test func staleJobCannotPostAReport() async throws {
        let studio = ReuploadStudio()
        let queue = queue(studio)
        let job = queued(try file())
        var failed = job
        failed.state = .failed
        queue.enqueue([failed])
        queue.reportFailure(failed, videoID: "v1", reason: "Late response")
        let report = try #require(queue.failureReports[job.id])
        queue.enqueue([queued(try file())])
        await report.value
        queue.heldAccounts.insert("a1")
        #expect(await studio.reportReasons.isEmpty)
    }

    @Test func destroyingQueueCancelsOutstandingReport() async throws {
        let studio = ReuploadStudio()
        let shared = queue(studio).store
        var queue: UploadQueue? = UploadQueue(studio: studio, transfer: RecordingTransfer(), store: shared)
        queue?.setSignedInAccounts(["a1"])
        var job = queued(try file())
        job.state = .failed
        queue?.enqueue([job])
        queue?.reportFailure(job, videoID: "v1", reason: "Offline")
        let report = try #require(queue?.failureReports[job.id])
        queue = nil
        await report.value
        #expect(report.isCancelled)
        #expect(await studio.reportReasons.isEmpty)
    }

    @Test func cancelledFolderPickDoesNotStartAccessOrCopy() async throws {
        let model = ReuploadModel(
            video: reuploadVideo("x"), channelID: "c1", accountID: "a1", language: .en, queue: queue(ReuploadStudio()))
        let url = try file()
        await model.search(folder: url.deletingLastPathComponent())
        let pick = Task {
            await model.pickFolderHit(
                url,
                startAccess: { _ in
                    Issue.record("opened cancelled scope"); return false
                },
                importFile: { _ in
                    Issue.record("started cancelled copy"); return nil
                })
        }
        pick.cancel()
        await pick.value
    }

    @Test func newPickSupersedesAnUnfinishedImport() async throws {
        let model = ReuploadModel(
            video: reuploadVideo("x"), channelID: "c1", accountID: "a1", language: .en, queue: queue(ReuploadStudio()))
        let old = try file()
        let new = try file()
        let started = OSAllocatedUnfairLock(initialState: false)
        let finish = DispatchSemaphore(value: 0)
        let first = Task {
            await model.pickFile(old) { url in
                started.withLock { $0 = true }
                _ = finish.wait(timeout: .now() + 5)
                return PickedVideo.make(file: url, ownsFile: true)
            }
        }
        while !started.withLock({ $0 }) { await Task.yield() }
        await model.pickFile(new) { PickedVideo.make(file: $0, ownsFile: false) }
        finish.signal()
        await first.value
        #expect(model.picked?.file == new)
        #expect(!FileManager.default.fileExists(atPath: old.path))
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
        case "switch": queue.setSignedInAccounts(["a2"])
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
