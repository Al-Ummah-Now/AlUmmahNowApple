import AUNCoreBridge
import Foundation
import Testing

@testable import AUNStudio

/// "About 12 minutes left": right after a slow start and a break, and steady. The cases are those of the shared core.
struct UploadTimeLeftTests {
    /// 500 kbit/s.
    private static let speed = 62_500.0
    private static let kib: Int64 = 1024
    /// What the system takes from a piece at once, before anything is on the line.
    private static let buffer: Int64 = 128 << 10

    /// An upload on a line whose speed is known, second by second.
    private struct Upload {
        var clock = UploadTimeLeft()
        var now = 1000.0
        var saved: Int64
        let total: Int64
        var texts: [UploadTimeLeft.Shown] = []

        init(from saved: Int64 = 0, total: Int64) {
            self.saved = saved
            self.total = total
            clock.resumed(saved, at: now)
        }

        var left: Double? { clock.seconds(at: now) }
        func real(_ speed: Double = UploadTimeLeftTests.speed) -> Double { Double(total - saved) / speed }

        /// Bytes leave the device ahead of the line; the server's answer comes `wait` seconds late.
        mutating func piece(_ size: Int64, wait: Double = 0, speed: Double = UploadTimeLeftTests.speed) {
            leave(size, for: Double(size) / speed, speed: speed)
            now += wait
            saved += size
            clock.arrived(saved, of: total, at: now)
            note()
        }

        /// Half a piece goes, then nothing for `gap` seconds. The server kept `kept` bytes of it.
        mutating func breaks(_ size: Int64, for gap: Double, kept: Int64) {
            leave(size, for: Double(size) / UploadTimeLeftTests.speed / 2, speed: UploadTimeLeftTests.speed)
            now += gap
            saved += kept
            clock.resumed(saved, at: now)
            note()
        }

        private mutating func leave(_ size: Int64, for seconds: Double, speed: Double) {
            var passed = 0.0
            while passed < seconds {
                let gone = min(size, UploadTimeLeftTests.buffer + Int64(passed * speed))
                clock.sent(saved + gone, of: total, at: now + passed)
                note(after: passed)
                passed += 0.5
            }
            now += seconds
        }

        private mutating func note(after passed: Double = 0) {
            if let text = clock.shown(at: now + passed), texts.last != text { texts.append(text) }
        }
    }

    private static let pieces = [64 * kib, 256 * kib] + Array(repeating: 576 * kib, count: 6)

    /// The first answers take long: a new connection, a server that is slow to begin. That is not the line's speed.
    @Test(arguments: [0, 1 << 20], [(0.0, 0.0), (4, 0), (0, 13), (13, 13), (60, 60)])
    func aSlowStartDoesNotCount(_ from: Int64, waits: (Double, Double)) throws {
        var upload = Upload(from: from, total: 6 << 20)
        for (index, size) in Self.pieces.enumerated() {
            upload.piece(size, wait: index == 0 ? waits.0 : index == 1 ? waits.1 : 0)
            guard index >= UploadTimeLeft.probes else {
                #expect(upload.left == nil, "too little to tell the speed")
                continue
            }
            let left = try #require(upload.left)
            #expect(abs(left - upload.real()) < max(1, upload.real() * 0.05), "piece \(index): \(left), takes \(upload.real())")
        }
    }

    /// One wait early on is soon made up for.
    @Test func aWaitEarlyOnDoesNotStay() throws {
        var upload = Upload(total: 6 << 20)
        for (index, size) in Self.pieces.enumerated() { upload.piece(size, wait: index == 2 ? 12 : 0) }
        #expect(abs(try #require(upload.left) - upload.real()) < 12)
    }

    /// Time without a connection does not count, nor does what was sent into it and lost.
    @Test(arguments: [0, 300 << 10], [5.0, 45, 110])
    func aBreakInTheMiddleDoesNotCount(_ kept: Int64, gap: Double) throws {
        var upload = Upload(total: 20 << 20)
        for index in 1...20 {
            if index.isMultiple(of: 5) { upload.breaks(576 * Self.kib, for: gap, kept: kept) }
            upload.piece(576 * Self.kib)
            guard index > UploadTimeLeft.probes else { continue }
            let left = try #require(upload.left)
            #expect(abs(left - upload.real()) < upload.real() * 0.1, "piece \(index): \(left), takes \(upload.real())")
        }
        // After a long one it may be another line: nothing is said until it is measured again.
        upload.breaks(576 * Self.kib, for: UploadTimeLeft.gap + 1, kept: 0)
        #expect(upload.left == nil)
        for _ in 0..<3 { upload.piece(576 * Self.kib) }
        #expect(abs(try #require(upload.left) - upload.real()) < upload.real() * 0.05)
    }

    /// Pieces that take up to 15 % more or less than usual: the text counts down and never goes back up.
    @Test(arguments: [
        [1.15, 0.85], [0.85, 1.15], [1.0, 1.1, 0.9, 1.15, 0.95, 0.85], [0.85, 0.85, 0.9, 1.1, 1.15, 1.15],
    ])
    func theTimeLeftCountsDownAndDoesNotJump(_ slower: [Double]) throws {
        var upload = Upload(total: 80 << 20)
        for index in 0..<120 {
            let size = index < 2 ? Self.pieces[index] : 576 * Self.kib
            upload.piece(size, speed: Self.speed / slower[index % slower.count])
            guard index >= UploadTimeLeft.probes else { continue }
            #expect(abs(try #require(upload.left) - upload.real()) < upload.real() * 0.18, "piece \(index)")
        }
        #expect(upload.texts.count > 10)
        #expect(upload.texts == upload.texts.sorted(by: >), "\(upload.texts)")
    }

    /// The app is opened while iOS sends a piece of many minutes: it is measured inside, without what fills the buffers.
    @Test func aLongPieceIsMeasuredInside() throws {
        var upload = Upload(total: 200 << 20)
        upload.now += 1000
        let began = upload.now
        var sent = Int64(5 << 20)
        func real() -> Double { Double((200 << 20) - sent) / Self.speed }
        for half in 0..<400 {
            upload.now = began + Double(half) / 2
            sent = Int64(5 << 20) + (half < 4 ? 0 : Self.buffer) + Int64(Double(half) / 2 * Self.speed)
            upload.clock.sent(sent, of: upload.total, at: upload.now)
            if half < 60 { #expect(upload.left == nil) } else { #expect(abs(try #require(upload.left) - real()) < 30) }
        }
        // Its end does not make the time jump, and the pieces after it are measured again.
        upload.saved = sent
        upload.clock.arrived(sent, of: upload.total, at: upload.now + 2)
        upload.now += 2
        for _ in 0..<5 {
            upload.piece(576 * Self.kib)
            #expect(abs(try #require(upload.left) - upload.real()) < 60)
        }
    }

    /// The same through the queue, which tells an answer to a piece from the question where to go on.
    @MainActor
    @Test(.timeLimit(.minutes(1)), arguments: [(13.0, 0.0), (60, 0), (0, 45), (0, 110)])
    func theQueueTellsTheClockOfStartsAndBreaks(_ start: Double, gap: Double) async throws {
        let time = TimeBox()
        let transfer = ScriptedTransfer { piece, _ in
            await time.look(at: piece.offset)
            time.add(Double(piece.size) / Self.speed + (piece.number <= 2 ? start : 0))
            guard piece.number == 9, gap > 0 else { return }
            time.add(gap)
            throw URLError(.networkConnectionLost)
        }
        let queue = UploadQueue(
            studio: LineStudio(recommended: 512 << 10), transfer: transfer, store: SlowUploads.store(),
            defaults: SlowUploads.defaults(), timing: UploadTiming.live.faster(20))
        queue.line.clock = { time.now }
        let total = 12 << 20
        let job = SlowUploads.job(try SlowUploads.file(bytes: total))
        time.shown = { [weak queue] in queue?.line.timeLeft[job.id] }
        queue.setSignedInAccounts(["a1"])
        queue.enqueue([job])
        try await settled(queue, within: .seconds(30))
        #expect(queue.jobs[0].state == .done)
        #expect(time.seen.count > 20)
        for (index, seen) in time.seen.enumerated() {
            let real = UploadTimeLeft.Shown(seconds: Double(Int64(total) - seen.offset) / Self.speed)
            #expect(seen.text == (index < 3 ? nil : real), "before piece \(index + 1)")
        }
    }
}

/// A clock that the pieces move on, and what the row said before each of them.
private final class TimeBox: @unchecked Sendable {
    private let lock = NSLock()
    private var time = 1000.0
    @MainActor var shown: () -> UploadTimeLeft.Shown? = { nil }
    @MainActor private(set) var seen: [(offset: Int64, text: UploadTimeLeft.Shown?)] = []

    @MainActor init() {}

    var now: Double { lock.withLock { time } }
    func add(_ seconds: Double) { lock.withLock { time += seconds } }
    @MainActor func look(at offset: Int64) { seen.append((offset, shown())) }
}
