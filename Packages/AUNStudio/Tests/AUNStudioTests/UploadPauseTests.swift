import AUNCoreBridge
import AUNDesign
import Foundation
import Testing

@testable import AUNStudio

/// Lets an encode through once opened; until then it waits (and stops when cancelled).
private final class Gate: @unchecked Sendable {
    private let lock = NSLock()
    private var open = false
    private var began: [String] = []
    func opens() { lock.withLock { open = true } }
    var isOpen: Bool { lock.withLock { open } }
    func begin(_ file: String) { lock.withLock { if !began.contains(file) { began.append(file) } } }
    var files: [String] { lock.withLock { began } }
}

/// Sends like the fixture and calls `onSent` after the request succeeded and before the queue goes on. The main actor is
/// busy as the request ends (as it is while a click is handled), so the queue's next step waits behind `onSent`: a pause
/// there comes too late to stop the request.
private final class LastByteTransfer: TUSTransferring, @unchecked Sendable {
    var onOrphanCompletion: (@Sendable () -> Void)?
    @MainActor var onSent: (() -> Void)?
    private let fixture = FixtureTUSTransfer(delay: .zero)

    @MainActor init() {}

    func create(endpoint: URL, headers: [String: String], size: Int64, metadata: [String: String]) async throws -> URL {
        try await fixture.create(endpoint: endpoint, headers: headers, size: size, metadata: metadata)
    }

    func offset(of url: URL, headers: [String: String]) async throws -> Int64 {
        try await fixture.offset(of: url, headers: headers)
    }

    func send(
        chunk file: URL, to url: URL, offset: Int64, headers: [String: String],
        progress: @escaping @Sendable (Int64) -> Void
    ) async throws -> Int64 {
        let sent = try await fixture.send(chunk: file, to: url, offset: offset, headers: headers, progress: progress)
        await withCheckedContinuation { mainIsBusy in
            Task { @MainActor in
                mainIsBusy.resume()
                self.pauseBehindTheRequest()
            }
        }
        return sent
    }

    @MainActor private func pauseBehindTheRequest() {
        Thread.sleep(forTimeInterval: 0.3)
        onSent?()
        onSent = nil
    }
}

/// "Pause new uploads" and "Pause everything now" (the same controls as web and desktop Studio).
@MainActor
@Suite(.timeLimit(.minutes(2)))
struct UploadPauseTests {
    private func job(_ title: String, account: String = "a1") throws -> UploadJob {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString)/\(title).mp4")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 7, count: 300_000).write(to: url)
        return UploadJob(
            batchID: UUID(), index: 0, file: url, ownsFile: true, fileSize: 300_000, mimeType: "video/mp4",
            title: title, settings: UploadSettings(preEncode: true), channelID: "c1", accountID: account)
    }

    private func gatedEncoder(_ log: CallLog, _ gate: Gate) -> PreEncoder {
        preEncoder(log: log) { source, rung, output, progress in
            gate.begin(source.deletingPathExtension().lastPathComponent)
            await progress(0.4)
            while !gate.isOpen { try await Task.sleep(for: .milliseconds(10)) }
            await log.add("encode:\(rung.name)")
            try Data(repeating: 0, count: 8).write(to: output)
        }
    }

    private func queue(
        _ log: CallLog, encoder: PreEncoder?, transfer: any TUSTransferring = FixtureTUSTransfer(delay: .zero),
        maxParallel: Int = 1, holds: UserDefaults? = nil
    ) -> UploadQueue {
        let queue = UploadQueue(
            studio: MinimalStudio(log: log), transfer: transfer,
            store: UploadStore(url: FileManager.default.temporaryDirectory.appending(path: "q-\(UUID().uuidString).json")),
            maxParallel: maxParallel, preEncoder: encoder, encoderName: "Studio test",
            holdDefaults: holds ?? UserDefaults(suiteName: "hold-\(UUID().uuidString)"))
        // A line that is known to be good takes as many uploads at once as allowed.
        queue.line.pace.arrived(8 << 20, in: 1)
        queue.setSignedInAccounts(["a1"])
        return queue
    }

    private func until(_ condition: () -> Bool) async throws {
        for _ in 0..<300 where !condition() { try await Task.sleep(for: .milliseconds(20)) }
        #expect(condition())
    }

    /// The owner's case: files encoded on this computer, one at a time. The first one's encode runs and the second
    /// waits. Pause new uploads: the first finishes, and the second (its upload and its encode) does not begin.
    @Test func pauseNewUploadsLetsTheRunningOneFinishAndStartsNoNewEncode() async throws {
        let log = CallLog()
        let gate = Gate()
        let queue = queue(log, encoder: gatedEncoder(log, gate))
        queue.enqueue([try job("first"), try job("second")])
        try await until { gate.files == ["first"] }

        queue.pauseNewUploads(for: "a1")

        #expect(queue.uploadHold(for: "a1") == .newWork)
        #expect(queue.jobs[1].state == .paused)
        #expect(UploadQueue.isHeld(queue.jobs[1]))
        #expect(queue.runningUploadCount(for: "a1") == 1)
        #expect(queue.runningEncodeCount(for: "a1") == 1)
        gate.opens()
        try await until { queue.jobs[0].state == .done }
        try await Task.sleep(for: .milliseconds(200))
        #expect(queue.jobs[0].preEncode == .ready)
        #expect(gate.files == ["first"], "an encode began after Pause new uploads")
        #expect(queue.jobs[1].state == .paused)
        #expect(queue.jobs[1].preEncode == nil)

        queue.resumeUploads(for: "a1")
        #expect(queue.uploadHold(for: "a1") == .off)
        try await until { queue.jobs[1].state == .done }
        #expect(gate.files == ["first", "second"])
    }

    @Test func pauseEverythingNowStopsTheUploadAndItsEncodeAndBothGoOnWhenResumed() async throws {
        let log = CallLog()
        let gate = Gate()
        let queue = queue(log, encoder: gatedEncoder(log, gate))
        queue.enqueue([try job("first"), try job("second")])
        try await until { gate.files == ["first"] && queue.runningEncodeCount(for: "a1") == 1 }

        queue.pauseEverythingNow(for: "a1")

        #expect(queue.uploadHold(for: "a1") == .everything)
        #expect(queue.jobs.allSatisfy(UploadQueue.isHeld))
        try await until { queue.runningUploadCount(for: "a1") == 0 && queue.runningEncodeCount(for: "a1") == 0 }
        // The encode stopped and waits to begin again from the start
        try await until { queue.jobs[0].preEncode == nil }
        #expect(queue.jobs[0].state == .paused)

        gate.opens()
        queue.resumeUploads(for: "a1")
        try await until { queue.jobs.allSatisfy { $0.state == .done } }
        #expect(queue.jobs[0].preEncode == .ready)
        #expect(queue.jobs[1].preEncode == .ready)
    }

    /// The pause comes as the last byte arrives: the upload does not go on, and its encode begins again when resumed.
    @Test func pauseEverythingNowHoldsAsTheLastByteArrives() async throws {
        let log = CallLog()
        let gate = Gate()
        let transfer = LastByteTransfer()
        let queue = queue(log, encoder: gatedEncoder(log, gate), transfer: transfer)
        transfer.onSent = { queue.pauseEverythingNow(for: "a1") }
        queue.enqueue([try job("first")])
        try await until { queue.uploadHold(for: "a1") == .everything }
        try await until { queue.runningUploadCount(for: "a1") == 0 && queue.runningEncodeCount(for: "a1") == 0 }

        #expect(UploadQueue.isHeld(queue.jobs[0]))
        #expect(queue.jobs[0].preEncode == nil)

        gate.opens()
        queue.resumeUploads(for: "a1")
        try await until { queue.jobs[0].state == .done }
        #expect(queue.jobs[0].preEncode == .ready)
    }

    @Test func pausingOneUploadHoldsAsItsLastByteArrives() async throws {
        let log = CallLog()
        let transfer = LastByteTransfer()
        let queue = queue(log, encoder: nil, transfer: transfer)
        let job = try job("only")
        transfer.onSent = { queue.pause(job.id) }
        queue.enqueue([job])
        try await until { queue.jobs[0].state == .paused }
        try await until { queue.runningUploadCount(for: "a1") == 0 }
        try await Task.sleep(for: .milliseconds(200))
        #expect(queue.jobs[0].state == .paused)

        queue.resume(job.id)
        try await until { queue.jobs[0].state == .done }
    }

    @Test func filesAddedWhilePausedWaitAndARowResumedByHandGoes() async throws {
        let log = CallLog()
        let queue = queue(log, encoder: nil)
        queue.pauseNewUploads(for: "a1")
        queue.enqueue([try job("one"), try job("two")])
        #expect(queue.jobs.allSatisfy(UploadQueue.isHeld))
        try await Task.sleep(for: .milliseconds(100))
        #expect(queue.jobs.allSatisfy { $0.state == .paused })

        queue.resume(queue.jobs[1].id)
        try await until { queue.jobs[1].state == .done }
        #expect(queue.jobs[0].state == .paused)
        #expect(queue.uploadHold(for: "a1") == .newWork)
    }

    @Test func thePauseIsTheAccountsAndIsKeptForTheNextLaunch() throws {
        let holds = try #require(UserDefaults(suiteName: "hold-\(UUID().uuidString)"))
        let log = CallLog()
        let first = queue(log, encoder: nil, holds: holds)
        first.pauseEverythingNow(for: "a1")

        let again = queue(log, encoder: nil, holds: holds)
        #expect(again.uploadHold(for: "a1") == .everything)
        #expect(again.uploadHold(for: "a2") == .off)
        again.resumeUploads(for: "a1")
        #expect(queue(log, encoder: nil, holds: holds).uploadHold(for: "a1") == .off)
    }

    @Test func theNoteSaysWhatStillRunsAndThatItFinishes() async throws {
        let log = CallLog()
        let gate = Gate()
        let queue = queue(log, encoder: gatedEncoder(log, gate), maxParallel: 2)
        queue.enqueue([try job("one"), try job("two"), try job("three")])
        try await until { queue.runningEncodeCount(for: "a1") == 2 }

        queue.pauseNewUploads(for: "a1")

        #expect(
            UploadQueueSection.holdNote(queue, accountID: "a1", L10n(.en))
                == "Uploads are paused: nothing new starts, no upload and no encode, until you choose Resume uploads, also after "
                + "you close the app. Still running, and will finish: 2 files uploading and 2 files encoding.")
        let arabic = UploadQueueSection.holdNote(queue, accountID: "a1", L10n(.ar))
        #expect(arabic.contains("ملفان يُرفعان"))
        #expect(arabic.contains("ملفان يُرمَّزان"))
        queue.pauseEverythingNow(for: "a1")
        #expect(UploadQueueSection.holdNote(queue, accountID: "a1", L10n(.en)) == L10n(.en)("studio.upload.hold.everything"))
        gate.opens()
    }

    @Test func theEncodePageWaitsWhileUploadsArePaused() async throws {
        let encodes = EncodeQueue(outputDirectory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        encodes.add([URL(fileURLWithPath: "/nowhere/missing.mov")])
        encodes.follow(.newWork)
        encodes.start()
        #expect(encodes.isHeld)
        #expect(!encodes.isRunning)
        #expect(encodes.items[0].status == .waiting)

        encodes.follow(.off)
        #expect(!encodes.isHeld)
        await encodes.waitUntilFinished()
        #expect(encodes.items[0].status != .waiting, "resuming uploads goes on where Start left off")
    }
}
