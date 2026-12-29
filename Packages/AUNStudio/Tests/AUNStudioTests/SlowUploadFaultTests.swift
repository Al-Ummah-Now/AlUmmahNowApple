import AUNCoreBridge
import Foundation
import Testing

@testable import AUNStudio

/// What went wrong with uploads on a slow or broken line (spec "Uploads that work on very slow internet").
@MainActor
@Suite(.timeLimit(.minutes(3)))
struct SlowUploadFaultTests {
    private func queue(_ studio: LineStudio, _ transfer: any TUSTransferring, stall: Duration = .seconds(60), scale: Double = 1)
        -> UploadQueue
    {
        let queue = UploadQueue(
            studio: studio, transfer: transfer, store: SlowUploads.store(), stallLimit: stall, defaults: SlowUploads.defaults(),
            timing: UploadTiming.live.faster(scale))
        queue.setSignedInAccounts(["a1"])
        return queue
    }

    /// U6
    @Test func sixDropsInARowDoNotEndAnUpload() async throws {
        let transfer = ScriptedTransfer { piece, _ in
            if piece.number <= 6 { throw URLError(.networkConnectionLost) }
        }
        let queue = queue(LineStudio(), transfer)
        queue.enqueue([SlowUploads.job(try SlowUploads.file(bytes: 1000))])
        try await settled(queue)
        #expect(queue.jobs[0].state == .done, "\(queue.jobs[0].failure ?? "")")
        #expect(transfer.creates == 1)
    }

    /// U7: the last piece arrived, its answer did not. The server answers with the whole length, or no longer knows a
    /// finished upload (404) and says so when asked for a session: the upload is done, and nothing begins again.
    @Test(arguments: [true, false]) func aLostLastAnswerEndsInDone(_ isKnown: Bool) async throws {
        let studio = LineStudio()
        await studio.fail("resume", with: [UploadAlreadyCompleted()])
        let transfer = ScriptedTransfer { piece, _ in
            throw piece.number == 1 ? URLError(.networkConnectionLost) : CoreError.notFound
        }
        if isKnown { transfer.onLost = { $0.offset + $0.size } }
        let queue = queue(studio, transfer, scale: 20)
        queue.enqueue([SlowUploads.job(try SlowUploads.file(bytes: 1000))])
        try await settled(queue, within: .seconds(20))
        #expect(queue.jobs[0].state == .done, "\(queue.jobs[0].failure ?? "")")
        #expect(transfer.creates == 1)
        #expect(await studio.initiations.count == 1)
    }

    /// 409 for a piece. The place was wrong, or the file is complete: the server's own count ends it, without a new session.
    @Test(arguments: [Int64(40_000), 100_000]) func aRefusedPlaceIsAskedFor(_ stored: Int64) async throws {
        let studio = LineStudio()
        let transfer = ScriptedTransfer { piece, _ in
            if piece.number == 1 { throw CoreError.http(status: 409) }
        }
        transfer.onLost = { _ in stored }
        let queue = queue(studio, transfer, scale: 20)
        queue.enqueue([SlowUploads.job(try SlowUploads.file(bytes: 100_000))])
        try await settled(queue, within: .seconds(20))
        #expect(queue.jobs[0].state == .done, "\(queue.jobs[0].failure ?? "")")
        #expect(transfer.pieces.dropFirst().first?.offset == (stored < 100_000 ? stored : nil))
        #expect(await studio.calls.filter { $0 == "resume" }.isEmpty)
        #expect(transfer.creates == 1)
    }

    /// The video was finished by another upload. This one's own count stays where it was, or it cannot be made at all: the
    /// server says that the video is complete when it is asked for a session, and that ends the upload.
    @Test(arguments: [false, true]) func aVideoFinishedElsewhereEndsInDone(_ atCreate: Bool) async throws {
        let studio = LineStudio()
        await studio.fail("resume", with: [UploadAlreadyCompleted()])
        let transfer = ScriptedTransfer { piece, _ in
            if piece.number > 1 { throw CoreError.http(status: 409) }
        }
        transfer.createIsConflict = atCreate
        let queue = queue(studio, transfer, scale: 20)
        queue.enqueue([SlowUploads.job(try SlowUploads.file(bytes: 300_000))])
        try await settled(queue, within: .seconds(20))
        #expect(queue.jobs[0].state == .done, "\(queue.jobs[0].failure ?? "")")
        #expect(transfer.pieces.count == (atCreate ? 0 : 3))
        #expect(await studio.calls.filter { $0 == "resume" }.count == 1)
        #expect(await studio.initiations.count == 1)
    }

    /// The server has the last byte and answers only after a while, because it puts the whole file together first. The piece is
    /// not sent again, that wait is not the speed of the line, and the next upload begins with a full piece.
    @Test(arguments: [false, true]) func aLateLastAnswerIsWaitedFor(_ away: Bool) async throws {
        let whole: Int64 = 1_500_000
        let transfer = ScriptedTransfer { piece, progress in
            progress(piece.size)
            if piece.url.lastPathComponent == "upload-1", piece.offset + piece.size == whole {
                try await Task.sleep(for: .seconds(4))
            }
        }
        let queue = queue(LineStudio(), transfer, stall: .seconds(2))
        // Pieces of 64 KB, 256 KB and 1 MB show a fast line; the rest of the file is the last piece.
        if away { queue.line.pace.arrived(4 << 20, in: 1) }
        queue.line.isAway = away
        queue.enqueue([SlowUploads.job(try SlowUploads.file(bytes: Int(whole)))])
        try await settled(queue, within: .seconds(30))
        #expect(queue.jobs[0].state == .done)
        let first = transfer.pieces
        #expect(first.reduce(0) { $0 + $1.size } == whole, "every byte went once: \(first.map(\.size))")
        #expect(first.last?.isLast == away)
        #expect(first.dropLast().allSatisfy { !$0.isLast })
        #expect(queue.line.pace.isSlow == false)
        #expect(queue.line.pace.upTime == nil, "the line did not break")

        queue.line.isAway = false
        queue.enqueue([SlowUploads.job(try SlowUploads.file(bytes: 6_000_000))])
        try await settled(queue, within: .seconds(30))
        #expect(transfer.pieces[first.count].size >= (away ? 256 << 10 : 4 << 20), "\(transfer.pieces.map(\.size))")
    }

    /// U6
    @Test func threeSilentPiecesDoNotEndAnUpload() async throws {
        let transfer = ScriptedTransfer { piece, _ in
            if piece.number <= 3 { try await Task.sleep(for: .seconds(60)) }
        }
        let queue = queue(LineStudio(), transfer, stall: .milliseconds(100))
        queue.enqueue([SlowUploads.job(try SlowUploads.file(bytes: 1000))])
        try await settled(queue)
        #expect(queue.jobs[0].state == .done, "\(queue.jobs[0].failure ?? "")")
    }

    /// U8
    @Test func theFirstRequestIsAskedAgainAndNeverMakesASecondVideo() async throws {
        let studio = LineStudio()
        await studio.fail("initiate", with: [URLError(.timedOut), CoreError.http(status: 503)])
        let queue = queue(studio, ScriptedTransfer())
        queue.enqueue([SlowUploads.job(try SlowUploads.file(bytes: 1000))])
        try await settled(queue)
        #expect(queue.jobs[0].state == .done, "\(queue.jobs[0].failure ?? "")")
        let bodies = try await studio.initiations.map {
            try JSONSerialization.jsonObject(with: JSONEncoder().encode($0)) as? [String: Any]
        }
        let marks = bodies.map { body in
            (body?["fingerprint"] as? [String: Any]).map { "\($0["name"]!)\($0["lastModified"]!)\($0["hash"]!)" }
        }
        #expect(marks.allSatisfy { $0 != nil }, "the server cannot tell a repeat from a new video")
        #expect(Set(marks).count == 1)
    }

    /// U8
    @Test(arguments: ["language", "playlists", "complete", "schedule", "token"])
    func everyOtherStepIsAskedAgain(_ step: String) async throws {
        let studio = LineStudio()
        await studio.fail(step, with: [CoreError.offline, CoreError.http(status: 429)])
        let queue = queue(studio, ScriptedTransfer())
        let settings = UploadSettings(language: .ar, playlistIDs: ["p1"], scheduleAt: Date().addingTimeInterval(3600))
        queue.enqueue([SlowUploads.job(try SlowUploads.file(bytes: 1000), settings: settings)])
        try await settled(queue)
        #expect(queue.jobs[0].state == .done, "\(queue.jobs[0].failure ?? "")")
        #expect(await studio.initiations.count == 1)
    }

    /// U1, U3: 3 MB at 128 kbit/s
    @Test func aPieceOnASlowLineIsNotTheWholeFile() async throws {
        let server = try SlowLineServer(.slowAndBroken.faster(10), keepsCutPieces: false)
        defer { server.stop() }
        let source = try SlowUploads.file(bytes: 3_000_000)
        let original = try Data(contentsOf: source)
        let queue = queue(LineStudio(endpoint: server.endpoint), TUSTransfer(chunkConfiguration: .ephemeral), scale: 10)
        queue.enqueue([SlowUploads.job(source)])
        try await settled(queue, within: .seconds(120))
        #expect(queue.jobs[0].state == .done, "\(queue.jobs[0].failure ?? "still \(queue.jobs[0].state)")")
        #expect(SlowUploads.hash(server.stored) == SlowUploads.hash(original))
        #expect(server.pieces.max() ?? 0 <= 1 << 20)
        #expect(server.creates == 1)
    }

    /// U12: two files at 256 KB a second
    @Test func oneUploadAtATimeOnASlowLine() async throws {
        let transfer = ScriptedTransfer { piece, progress in
            progress(piece.size / 2)
            try await Task.sleep(for: .seconds(min(20, Double(piece.size) / 100_000)))
        }
        let queue = queue(LineStudio(), transfer)
        queue.enqueue([
            SlowUploads.job(try SlowUploads.file(bytes: 1_000_000), title: "One"),
            SlowUploads.job(try SlowUploads.file(bytes: 1_000_000), title: "Two"),
        ])
        try await settled(queue)
        #expect(queue.jobs.map(\.state) == [.done, .done])
        #expect(transfer.mostAtOnce == 1)
    }

    /// U17
    @Test func thePercentageNeverGoesBack() async throws {
        let transfer = ScriptedTransfer { piece, progress in
            progress(piece.size * 3 / 4)
            try await Task.sleep(for: .milliseconds(100))
            if piece.number == 1 { throw URLError(.networkConnectionLost) }
        }
        let queue = queue(LineStudio(), transfer)
        queue.enqueue([SlowUploads.job(try SlowUploads.file(bytes: 1000))])
        var highest = 0.0
        var wentBack = false
        while queue.jobs[0].state != .done, queue.jobs[0].state != .failed {
            wentBack = wentBack || queue.jobs[0].fraction < highest
            highest = max(highest, queue.jobs[0].fraction)
            try await Task.sleep(for: .milliseconds(5))
        }
        highest = max(highest, queue.jobs[0].fraction)
        #expect(highest == 1)
        #expect(!wentBack)
    }

    /// U10, U11: pieces are sent by iOS while the app is closed, when the temporary folder may be emptied.
    @Test func aPieceIsNotKeptInTheTemporaryFolder() async throws {
        let transfer = ScriptedTransfer()
        let home = URL.applicationSupportDirectory.appending(path: "slow-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let store = UploadStore(url: home.appending(path: "uploads.json"))
        let queue = UploadQueue(studio: LineStudio(), transfer: transfer, store: store)
        queue.setSignedInAccounts(["a1"])
        queue.enqueue([SlowUploads.job(try SlowUploads.file(bytes: 1000))])
        try await settled(queue)
        let folder = try #require(transfer.pieces.first?.file.deletingLastPathComponent().standardizedFileURL.path)
        #expect(!folder.hasPrefix(FileManager.default.temporaryDirectory.standardizedFileURL.path))
    }

    /// U10: an app update gives the app's folder another path.
    @Test func theCopyIsFoundAfterTheAppsFolderMoved() async throws {
        let store = SlowUploads.store()
        let copy = store.copies.appending(path: "one/clip.mp4")
        try FileManager.default.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: SlowUploads.file(bytes: 1000), to: copy)
        var job = SlowUploads.job(copy)
        job.file = URL(filePath: "/var/mobile/OLD/Library/Application Support/Studio/Uploads/one/clip.mp4")
        store.save([job])
        let queue = UploadQueue(studio: LineStudio(), transfer: ScriptedTransfer(), store: store)
        queue.setSignedInAccounts(["a1"])
        try await settled(queue)
        #expect(queue.jobs[0].state == .done, "\(queue.jobs[0].failure ?? "")")
    }
}
