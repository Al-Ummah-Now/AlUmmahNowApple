import AUNCoreBridge
import AUNDesign
import Foundation
import Testing

@testable import AUNStudio

/// The network, the app leaving the screen, another start and another file: what the queue makes of them.
@MainActor
@Suite(.timeLimit(.minutes(2)))
struct UploadWaitingTests {
    private func queue(
        _ transfer: ScriptedTransfer, studio: LineStudio = LineStudio(), store: UploadStore = SlowUploads.store(),
        timing: UploadTiming = .live
    ) -> UploadQueue {
        let queue = UploadQueue(
            studio: studio, transfer: transfer, store: store, defaults: UserDefaults(suiteName: "wait-\(UUID().uuidString)")!,
            timing: timing)
        queue.setSignedInAccounts(["a1"])
        return queue
    }

    private func until(_ what: () -> Bool) async throws {
        for _ in 0..<1000 where !what() { try await Task.sleep(for: .milliseconds(5)) }
        #expect(what())
    }

    /// Pauses of minutes end the moment the network is back.
    @Test func theNetworkComingBackEndsThePauseAtOnce() async throws {
        let transfer = ScriptedTransfer { piece, _ in
            if piece.number == 1 { throw URLError(.notConnectedToInternet) }
        }
        var timing = UploadTiming.live
        timing.firstPause = 300
        let queue = queue(transfer, timing: timing)
        queue.networkChanged(isOnline: false, sameLine: true)
        queue.enqueue([SlowUploads.job(try SlowUploads.file(bytes: 1000))])
        let id = queue.jobs[0].id
        try await until { queue.line.naps[id] != nil }
        #expect(queue.line.waits[id] == .internet)
        queue.networkChanged(isOnline: true, sameLine: true)
        try await settled(queue, within: .seconds(5))
        #expect(queue.jobs[0].state == .done)
        #expect(queue.line.waits.isEmpty)
    }

    /// A piece on a line that is gone is not waited for: Wi-Fi to mobile data.
    @Test func anotherLineCutsThePieceOnItsWay() async throws {
        let transfer = ScriptedTransfer { piece, _ in
            if piece.number == 1 { try await Task.sleep(for: .seconds(60)) }
        }
        let queue = queue(transfer)
        queue.enqueue([SlowUploads.job(try SlowUploads.file(bytes: 1000))])
        let id = queue.jobs[0].id
        try await until { !transfer.pieces.isEmpty && queue.line.sending[id] != nil }
        queue.networkChanged(isOnline: true, sameLine: false)
        try await settled(queue, within: .seconds(5))
        #expect(queue.jobs[0].state == .done)
        #expect(transfer.pieces.count == 2)
        #expect(transfer.creates == 1)
    }

    /// The app leaves: the small piece makes place for a big one, so that iOS need not wake the app often.
    @Test func leavingTheAppSendsABigPiece() async throws {
        let transfer = ScriptedTransfer { piece, _ in
            if piece.number == 1 { try await Task.sleep(for: .seconds(60)) }
        }
        let queue = queue(transfer)
        queue.enqueue([SlowUploads.job(try SlowUploads.file(bytes: 3_000_000))])
        let id = queue.jobs[0].id
        try await until { !transfer.pieces.isEmpty && queue.line.sending[id] != nil }
        queue.appLeaves()
        try await settled(queue, within: .seconds(5))
        #expect(transfer.pieces.map(\.size).prefix(2) == [64 << 10, 256 << 10])
        #expect(transfer.pieces[1].offset == 0)
        queue.appReturns()
        #expect(!queue.line.isAway)
    }

    /// Without internet a sleeping app still leaves a piece with iOS, which waits for the network and then wakes the app.
    @Test func theSleepingAppLeavesAPieceWithTheSystem() async throws {
        let transfer = ScriptedTransfer { piece, _ in
            if piece.number == 2 { throw URLError(.networkConnectionLost) }
            if piece.number == 3 { try await Task.sleep(for: .seconds(60)) }
        }
        let queue = queue(transfer)
        queue.appLeaves()
        queue.enqueue([SlowUploads.job(try SlowUploads.file(bytes: 1_000_000))])
        try await until { transfer.pieces.count == 2 }
        transfer.isUnreachable = true
        try await until { transfer.pieces.count == 3 }
        #expect(transfer.pieces[2].offset == transfer.pieces[1].offset)
        #expect(transfer.pieces[2].size < transfer.pieces[1].size)
        #expect(transfer.creates == 1)
    }

    /// A refusal is told, with the time; what waiting cannot mend does not wait.
    @Test func onlyARealReasonEndsAnUpload() {
        for error in [
            CoreError.http(status: 500), .http(status: 429), .offline, .signInRequired, .decoding,
            .refused(Refusal(code: Refusal.jobInProgress)),
        ] {
            #expect(UploadQueue.wait(for: error) != nil, "\(error)")
        }
        for error in [
            CoreError.notFound, .forbidden, .invalid("x"), .refused(Refusal(code: Refusal.uploadLimit)), .featureOff,
            .http(status: 413), .conflict("import_reupload"), .conflict("This video is already here"),
            .refused(Refusal(code: "SCH004")),
        ] {
            #expect(UploadQueue.wait(for: error) == nil, "\(error)")
        }
        #expect(UploadQueue.failureKey(CoreError.notFound) == UploadQueue.deletedKey)
        #expect(UploadQueue.failureKey(UploadFileProblem.gone) == UploadQueue.fileGoneKey)
        #expect(UploadQueue.failureKey(CoreError.http(status: 413)) == UploadQueue.tooLargeKey)
    }

    // MARK: What the server says

    /// The server lost something and has less than it said, or answers a piece with less: the upload goes on from there, at
    /// the same address, and is never an error.
    @Test(arguments: [true, false]) func aServerThatHasLessIsBelieved(_ answersSo: Bool) async throws {
        let box = TransferBox()
        let transfer = ScriptedTransfer { piece, _ in
            guard piece.number == 3 else { return }
            box.transfer?.lose(downTo: 100_000)
            if !answersSo { throw CoreError.http(status: 409) }
        }
        box.transfer = transfer
        transfer.answersLess = answersSo
        let queue = queue(transfer, timing: UploadTiming.live.faster(20))
        queue.enqueue([SlowUploads.job(try SlowUploads.file(bytes: 3_000_000))])
        var lowest = 0.0
        while queue.jobs[0].state != .done, queue.jobs[0].state != .failed {
            #expect(queue.jobs[0].fraction >= lowest, "what is shown never goes back")
            lowest = queue.jobs[0].fraction
            #expect(queue.jobs[0].failure == nil)
            try await Task.sleep(for: .milliseconds(2))
        }
        #expect(queue.jobs[0].state == .done)
        #expect(transfer.creates == 1)
        #expect(transfer.pieces[3].offset == 100_000)
        let last = try #require(transfer.pieces.last)
        #expect(last.offset + last.size == 3_000_000)
    }

    /// The day comes with the ticket, moves with the bytes and is asked for again when the upload stands still. Without one
    /// nothing is said.
    @Test func theLastDayIsTheServersNewest() async throws {
        let transfer = ScriptedTransfer { piece, _ in
            if piece.number > 1 { try await Task.sleep(for: .seconds(60)) }
        }
        let studio = LineStudio()
        await studio.name("2027-01-11")
        let queue = queue(transfer, studio: studio)
        queue.enqueue([SlowUploads.job(try SlowUploads.file(bytes: 1_000_000))])
        let id = queue.jobs[0].id
        try await until { transfer.pieces.count == 2 }
        #expect(queue.jobs[0].finishBy == "2027-01-11")
        #expect(await studio.finishByAsked == 0, "the answer to the first request is new enough")
        await studio.name("2027-01-12")
        queue.pause(id)
        try await until { queue.jobs[0].finishBy == "2027-01-12" }
        await studio.name(nil)
        queue.appReturns()
        try await until { queue.jobs[0].finishBy == nil }
    }

    // MARK: The file

    private func pick(_ bytes: Data) throws -> PickedVideo {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString)/again.mp4")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: url)
        return try #require(PickedVideo.make(file: url, ownsFile: true))
    }

    /// The other file has the same size. It is not taken, and the upload stays as it was until its own file is chosen.
    @Test func choosingTheVideoTakesOnlyTheSameFile() async throws {
        let source = try SlowUploads.file(bytes: 1_000_000)
        let original = try Data(contentsOf: source)
        let transfer = ScriptedTransfer { piece, _ in
            if piece.number == 1 { try FileManager.default.removeItem(at: source) }
        }
        let studio = LineStudio(server: transfer)
        let queue = queue(transfer, studio: studio)
        queue.enqueue([SlowUploads.job(source)])
        try await settled(queue, within: .seconds(10))
        let before = queue.jobs[0]
        #expect(before.failure == UploadQueue.fileGoneKey)
        #expect(before.offset == UploadPace.smallest)
        let asked = await studio.calls

        let other = try pick(Data(original.reversed()))
        #expect(await !queue.choose(other, for: before.id))
        #expect(queue.jobs == [before])
        #expect(queue.tasks.isEmpty)
        #expect(transfer.pieces.count == 1)
        #expect(await studio.calls == asked)
        #expect(!FileManager.default.fileExists(atPath: other.file.path), "Studio's copy of it goes away")
        #expect(queue.status(of: before, isSignedOut: false, L10n(.en)).more == "Choose the same video file to continue.")

        #expect(await queue.choose(try pick(original), for: before.id))
        #expect(queue.line.wrongFile.isEmpty)
        try await settled(queue, within: .seconds(10))
        #expect(queue.jobs[0].state == .done)
        #expect(transfer.pieces[1].offset == UploadPace.smallest)
        #expect(transfer.creates == 1)
        expectWhole(transfer, "upload-1", bytes: 1_000_000)
        #expect(await studio.initiations.count == 1, "the video stays the same one")
        #expect(await studio.calls.last == "complete")
    }

    /// Nothing of a file that was too large is on the server: another one takes its place.
    @Test func aSmallerFileTakesThePlaceOfOneThatWasTooLarge() async throws {
        let transfer = ScriptedTransfer()
        let studio = LineStudio(server: transfer)
        await studio.fail("initiate", with: [CoreError.http(status: 413)])
        let queue = queue(transfer, studio: studio)
        queue.enqueue([SlowUploads.job(try SlowUploads.file(bytes: 1_000_000))])
        try await settled(queue, within: .seconds(10))
        #expect(queue.jobs[0].failure == UploadQueue.tooLargeKey)
        #expect(await queue.choose(try pick(Data(repeating: 1, count: 1000)), for: queue.jobs[0].id))
        try await settled(queue, within: .seconds(10))
        #expect(queue.jobs[0].state == .done)
        #expect(await studio.initiations.last?.fileSize == 1000)
        expectWhole(transfer, "upload-1", bytes: 1000)
    }

    /// Everything after the first piece went to `upload`, which has the whole file.
    private func expectWhole(_ transfer: ScriptedTransfer, _ upload: String, bytes: Int64) {
        #expect(transfer.pieces.dropFirst().allSatisfy { $0.url.lastPathComponent == upload })
        #expect(transfer.stored(upload) == bytes)
    }

    /// Another file than the server has, sent into the video of the stopped upload.
    private func again(_ bytes: Data, after stopped: UploadJob) throws -> UploadJob {
        var job = SlowUploads.job(try pick(bytes).file)
        job.reuploadVideoID = stopped.videoID
        return job
    }

    /// No new upload can be made yet, and the app is closed meanwhile: the other file still does not go on in the old one.
    @Test func anotherFileStartsOverAlsoAfterFailedTriesAndANewStart() async throws {
        let source = try SlowUploads.file(bytes: 1_000_000)
        let original = try Data(contentsOf: source)
        let transfer = ScriptedTransfer { piece, _ in
            if piece.number == 1 { try FileManager.default.removeItem(at: source) }
        }
        let studio = LineStudio(server: transfer)
        let store = SlowUploads.store()
        let timing = UploadTiming.live.faster(20)
        let first = queue(transfer, studio: studio, store: store, timing: timing)
        first.enqueue([SlowUploads.job(source)])
        try await settled(first, within: .seconds(10))
        let stopped = first.jobs[0]
        #expect(stopped.fraction > 0)
        first.remove(stopped.id)
        transfer.refusesCreate = true
        let other = try again(Data(original.reversed()), after: stopped)
        first.enqueue([other])
        try await until { transfer.refused >= 2 }
        #expect(first.jobs[0].fraction == 0, "nothing of this file is there yet")
        let saved = store.load()
        first.pause(other.id)
        while !first.tasks.isEmpty { try await Task.sleep(for: .milliseconds(2)) }
        store.save(saved)

        transfer.refusesCreate = false
        // This start does not know the hash of the old upload any more: what was found out stays with the job.
        let second = queue(transfer, studio: studio, store: store, timing: timing)
        #expect(second.jobs[0].fraction == 0)
        try await settled(second, within: .seconds(10))
        #expect(second.jobs[0].state == .done)
        #expect(second.jobs[0].videoID == stopped.videoID)
        #expect(transfer.creates == 2)
        #expect(transfer.pieces[1].offset == 0)
        expectWhole(transfer, "upload-2", bytes: 1_000_000)
        #expect(transfer.stored("upload-1") == UploadPace.smallest, "nothing was added to the old file's upload")
        #expect(await studio.initiations.count == 1)
        #expect(await studio.calls.last == "complete")
    }

    /// A session that merely ended goes on where it was, also in the upload of another file that was sent later.
    @Test(arguments: [false, true], [false, true])
    func anEndedSessionGoesOnWhereItWas(_ anotherFile: Bool, namesFiles: Bool) async throws {
        let source = try SlowUploads.file(bytes: 1_000_000)
        let original = try Data(contentsOf: source)
        let transfer = ScriptedTransfer { piece, _ in
            if anotherFile, piece.number == 1 { try FileManager.default.removeItem(at: source) }
            if piece.number == 3 { throw CoreError.notFound }
        }
        transfer.namesFiles = namesFiles
        let queue = queue(transfer, studio: LineStudio(server: transfer), timing: UploadTiming.live.faster(20))
        queue.enqueue([SlowUploads.job(source)])
        try await settled(queue, within: .seconds(10))
        if anotherFile {
            let stopped = queue.jobs[0]
            queue.remove(stopped.id)
            queue.enqueue([try again(Data(original.reversed()), after: stopped)])
            try await settled(queue, within: .seconds(10))
        }
        #expect(queue.jobs[0].state == .done)
        #expect(transfer.creates == (anotherFile ? 2 : 1))
        try #require(transfer.pieces.count > 3)
        #expect(transfer.pieces[2].offset > 0)
        #expect(transfer.pieces[3].offset == transfer.pieces[2].offset)
        expectWhole(transfer, anotherFile ? "upload-2" : "upload-1", bytes: 1_000_000)
    }

    /// The server takes two names for two files, so the name is the same everywhere, also when it is cut.
    @Test func theServerGetsOneNameAndHashOfAFile() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let source = folder.appending(path: String(repeating: "a", count: 230) + ".mp4")
        try Data(repeating: 3, count: 1000).write(to: source)
        let transfer = ScriptedTransfer()
        let studio = LineStudio(server: transfer)
        let queue = queue(transfer, studio: studio)
        queue.enqueue([SlowUploads.job(source)])
        try await settled(queue, within: .seconds(10))
        let mark = try #require(await studio.initiations.first?.fingerprint)
        #expect(mark.name == String(repeating: "a", count: 200))
        #expect(transfer.metadata["filename"] == mark.name)
        #expect(transfer.metadata["filehash"] == mark.hash)
        #expect(mark.hash.count == 64)
    }

    // MARK: Queues of the version in the store

    /// A queue file as the version in the store writes it, with an upload that it ended for a lost connection.
    @Test func uploadsSavedByTheVersionInTheStoreGoOn() async throws {
        let source = try SlowUploads.file(bytes: 1000)
        let store = SlowUploads.store()
        let settings = try #require(String(bytes: JSONEncoder().encode(UploadSettings()), encoding: .utf8))
        let old = """
            [{"id":"6F1B2C1E-0B1D-4B52-8E43-0C5B0B0F0A01","batchID":"6F1B2C1E-0B1D-4B52-8E43-0C5B0B0F0A02","index":0,
            "createdAt":820000000,"file":"\(source.absoluteString)","ownsFile":true,"fileName":"clip.mp4","fileSize":1000,
            "mimeType":"video/mp4","title":"Clip","channelID":"c1","accountID":"a1","state":"failed",
            "settings":\(settings),
            "failure":"studio.upload.error.stalled","offset":400,"inFlight":100,"languageSet":false,"playlistsQueued":false,
            "completed":false,"scheduled":false,"uploadURL":"https://fixtures.invalid/api/videos/tus/upload-0",
            "ticket":{"videoId":"v1","tusSessionId":"s1","chunkSize":67108864}}]
            """
        try FileManager.default.createDirectory(at: store.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(old.utf8).write(to: store.url)
        #expect(try store.read().count == 1)
        let transfer = ScriptedTransfer()
        let studio = LineStudio()
        let queue = queue(transfer, studio: studio, store: store)
        try await settled(queue, within: .seconds(10))
        #expect(queue.jobs.map(\.state) == [.done])
        #expect(transfer.creates == 0, "it goes on in the upload it had")
        #expect(await studio.initiations.isEmpty)
    }
}

private final class TransferBox: @unchecked Sendable { var transfer: ScriptedTransfer? }
