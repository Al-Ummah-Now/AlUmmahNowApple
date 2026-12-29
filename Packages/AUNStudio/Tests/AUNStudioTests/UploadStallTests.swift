import Foundation
import Testing

@testable import AUNStudio

@Suite(.timeLimit(.minutes(1)))
struct UploadStallTests {
    @Test func returnsTheResultOfAnOperationThatFinishes() async throws {
        let value = try await guardedByStall(limit: .seconds(5)) { 41 + 1 }
        #expect(value == 42)
    }

    /// A clock that moves only when it is asked, `step` each time: how fast the machine is makes no difference
    private func steps(of step: Duration) -> UploadActivity {
        let time = ManualTime()
        return UploadActivity(now: {
            time.advance(step)
            return time.now
        })
    }

    /// Never ends by itself, and does not notice that it is cancelled, as a call into Core
    private struct Endless: Sendable {
        private let task: Task<Void, Never>
        private let end: AsyncStream<Void>.Continuation
        init() {
            let (gate, end) = AsyncStream<Void>.makeStream()
            self.end = end
            task = Task { for await _ in gate {} }
        }
        func run() async -> Int {
            await task.value
            return 1
        }
        func finish() { end.finish() }
    }

    @Test func throwsStalledWhenNothingShowsLifeForTheLimit() async throws {
        await #expect(throws: UploadStalled.self) {
            try await guardedByStall(limit: .milliseconds(120), activity: steps(of: .milliseconds(30)), tick: .milliseconds(1)) {
                () -> Int in
                while true { try await Task.sleep(for: .seconds(60)) }
            }
        }
    }

    @Test func anOperationThatKeepsTouchingItsActivityIsNeverStalled() async throws {
        let time = ManualTime()
        let activity = UploadActivity(now: { time.now })
        let value = try await guardedByStall(limit: .milliseconds(120), activity: activity, tick: .milliseconds(1)) {
            () -> Int in
            for _ in 0..<15 {
                time.advance(.milliseconds(100))
                activity.touch()
                try await Task.sleep(for: .milliseconds(5))
            }
            return 7
        }
        #expect(value == 7)
    }

    @Test func anOperationThatIgnoresCancellationIsStillAbandonedAtTheLimit() async throws {
        // The caller must not wait for it: it goes on until the test ends it
        let endless = Endless()
        defer { endless.finish() }
        await #expect(throws: UploadStalled.self) {
            try await guardedByStall(limit: .milliseconds(120), activity: steps(of: .milliseconds(30)), tick: .milliseconds(1)) {
                await endless.run()
            }
        }
    }

    @Test func cancellingTheCallerCancelsTheOperationAndThrowsCancellation() async throws {
        let task = Task {
            try await guardedByStall(limit: .seconds(30)) { () -> Int in
                try await Task.sleep(for: .seconds(30))
                return 1
            }
        }
        try await Task.sleep(for: .milliseconds(50))
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test func anErrorFromTheOperationPassesThroughAsItIs() async throws {
        struct Boom: Error, Equatable {}
        await #expect(throws: Boom.self) { try await guardedByStall(limit: .seconds(5)) { () -> Int in throw Boom() } }
    }

    /// A clock the test moves by hand
    private final class ManualTime: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Duration = .zero
        func advance(_ by: Duration) { lock.withLock { value += by } }
        var now: Duration { lock.withLock { value } }
    }

    @Test func aWholeSuspensionOfTheAppIsNotTimeTheServerWasSilent() async throws {
        // iOS keeps a background upload going while the app is frozen: no callback reaches it, and when it wakes the
        // clock is far ahead. The window starts again; the upload is not failed.
        let time = ManualTime()
        let activity = UploadActivity(now: { time.now })
        let task = Task {
            try await guardedByStall(limit: .milliseconds(200), activity: activity, tick: .milliseconds(10)) { () -> Int in
                try await Task.sleep(for: .milliseconds(150))
                time.advance(.seconds(600))  // the app was suspended for ten minutes
                try await Task.sleep(for: .milliseconds(150))
                return 5
            }
        }
        #expect(try await task.value == 5)
    }

    @Test func ticksThatAlwaysComeLateDoNotHideAStall() async throws {
        // Each tick of 10 ms comes after 100 ms, as on a busy device: that is no suspension, and the window goes on
        let endless = Endless()
        defer { endless.finish() }
        await #expect(throws: UploadStalled.self) {
            try await guardedByStall(limit: .milliseconds(900), activity: steps(of: .milliseconds(100)), tick: .milliseconds(10))
            {
                await endless.run()
            }
        }
    }

    @Test func silenceThatIsOursToCountStillStalls() async throws {
        // The same clock, moving in small steps while the process runs: no bytes for the limit is a stall
        let time = ManualTime()
        let activity = UploadActivity(now: { time.now })
        let ticker = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(10))
                time.advance(.milliseconds(10))
            }
        }
        defer { ticker.cancel() }
        await #expect(throws: UploadStalled.self) {
            try await guardedByStall(limit: .milliseconds(300), activity: activity, tick: .milliseconds(20)) { () -> Int in
                try await Task.sleep(for: .seconds(30))
                return 1
            }
        }
    }
}
