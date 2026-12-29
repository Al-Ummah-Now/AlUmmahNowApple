import AUNCoreBridge
import Foundation
import Testing

@testable import AUNStudio

/// Every answer in the contract, against a fake edge with the real one's rules.
struct LiveSenderTests {
    private let clock = LiveTestClock()
    private let edge: FakeEdge
    private let numbers = MemoryLiveNumbers()
    private let failures = LiveBox<[LiveRequestFailure]>([])
    private let statuses = LiveBox<[LiveSenderStatus]>([])
    private let refreshed = LiveBox(0)
    private static let first = 1_797_811_200

    init() { edge = FakeEdge(clock: clock) }

    private func sender(
        refresh: @escaping @Sendable () async throws -> LiveIngest? = { FakeEdge.ingest() }
    ) throws -> LiveSender {
        var dependencies = LiveSender.Dependencies(
            edge: edge,
            refresh: { [refreshed] in
                refreshed.change { $0 += 1 }
                return try await refresh()
            }, numbers: numbers)
        dependencies.now = { Date(timeIntervalSince1970: Double(Self.first)) }
        dependencies.uptime = { [clock] in clock.seconds.value }
        dependencies.pause = { [clock] in try await clock.pause($0) }
        dependencies.report = { [failures] failure in failures.change { $0.append(failure) } }
        dependencies.status = { [statuses] status in statuses.change { $0.append(status) } }
        return try #require(
            LiveSender(ingest: FakeEdge.ingest(), format: LiveFormat(isUpright: false), dependencies: dependencies))
    }

    private func add(_ count: Int, to sender: LiveSender, run: Int = 0) async {
        await sender.add(initialization: Data("init".utf8), run: run)
        for index in 0..<count {
            await sender.add(
                Data(repeating: UInt8(index), count: 1000), run: run, duration: 2, date: Date(), bitrate: LiveFormat.maxBitrate)
        }
    }

    private func name(_ offset: Int) -> String { "720/seg_\(Self.first + offset).m4s" }

    @Test func storedFilesGoInTheContractsOrder() async throws {
        let sender = try sender()
        await add(2, to: sender)
        await sender.finish()
        #expect(await sender.run() == .finished)
        #expect(
            edge.requests == ["master.m3u8", "720/init.mp4", name(0), "720/index.m3u8", name(1), "720/index.m3u8"])
        #expect(edge.violations == [])
        #expect(statuses.value.last?.isOnAir == true)
        #expect(statuses.value.first { $0.isOnAir }?.isReconnecting == false)
        #expect(numbers.numbers(session: FakeEdge.session) == LiveNumbers(segment: Self.first + 1, initialization: 0))
        #expect(failures.value.isEmpty)
    }

    @Test func anEncoderStartSendsTheNextInitializationFile() async throws {
        let sender = try sender()
        await add(1, to: sender)
        await add(1, to: sender, run: 1)
        await sender.finish()
        #expect(await sender.run() == .finished)
        #expect(edge.requests.contains("720/init_1.mp4"))
        #expect(edge.requests.contains(name(2)))
        #expect(edge.text("720/index.m3u8").contains("#EXT-X-DISCONTINUITY\n#EXT-X-MAP:URI=\"init_1.mp4\""))
        #expect(edge.violations == [])
    }

    @Test func anAppOpenedAgainOnAirOverwritesNothing() async throws {
        numbers.save(LiveNumbers(segment: Self.first + 5, initialization: 2), session: FakeEdge.session)
        let sender = try sender()
        await add(1, to: sender)
        await sender.finish()
        #expect(await sender.run() == .finished)
        #expect(edge.requests == ["master.m3u8", "720/init_3.mp4", name(7), "720/index.m3u8"])
        #expect(edge.text("720/index.m3u8").contains("#EXT-X-DISCONTINUITY\n"))
    }

    @Test func goneEndsTheStream() async throws {
        edge.script(.status(201), .status(201), .status(410, "Session ended"))
        let sender = try sender()
        await add(3, to: sender)
        #expect(await sender.run() == .endedElsewhere)
        #expect(edge.requests.last == name(0) + " 410")
        #expect(refreshed.value == 0)
    }

    @Test(arguments: [403, 404]) func aRefusedKeyIsReadAgainOnceAndTheSegmentIsSent(status: Int) async throws {
        edge.script(.status(201), .status(201), .status(status))
        let sender = try sender()
        await add(1, to: sender)
        await sender.finish()
        #expect(await sender.run() == .finished)
        #expect(refreshed.value == 1)
        #expect(
            edge.requests == [
                "master.m3u8", "720/init.mp4", name(0) + " \(status)", "master.m3u8", name(0), "720/index.m3u8",
            ])
    }

    @Test(arguments: [403, 404]) func refusedAgainStops(status: Int) async throws {
        edge.always(.status(status))
        let sender = try sender()
        await add(1, to: sender)
        #expect(await sender.run() == .failed(.keyRefused))
        #expect(refreshed.value == 1)
        #expect(edge.requests.count == 2)
    }

    @Test func aReplacedKeyIsUsed() async throws {
        edge.accept(key: "2.new")
        let sender = try sender { FakeEdge.ingest(key: "2.new") }
        await add(1, to: sender)
        await sender.finish()
        #expect(await sender.run() == .finished)
        #expect(edge.segments == [name(0)])
    }

    @Test func anotherSessionGetsEveryFileAgain() async throws {
        let sender = try sender { FakeEdge.ingest(session: "00000000-0000-4000-8000-00000000000b") }
        edge.script(.status(201), .status(201), .status(201), .status(201), .status(404))
        await add(2, to: sender)
        await sender.finish()
        #expect(await sender.run() == .finished)
        #expect(
            Array(edge.requests.suffix(4)) == ["master.m3u8", "720/init.mp4", name(1), "720/index.m3u8"])
        #expect(!edge.text("720/index.m3u8").contains("seg_\(Self.first).m4s"))
    }

    @Test func settingsForAnotherEncoderStop() async throws {
        edge.always(.status(404))
        let sender = try sender { FakeEdge.ingest(transport: "rtmp") }
        await add(1, to: sender)
        #expect(await sender.run() == .failed(.notFromThisDevice))
    }

    @Test func settingsOfAFinishedStreamEndIt() async throws {
        edge.always(.status(404))
        let sender = try sender { nil }
        await add(1, to: sender)
        #expect(await sender.run() == .endedElsewhere)
    }

    @Test func aRefusalByTheAPIStopsAndNoConnectionThereRetries() async throws {
        edge.script(.status(403), .status(403))
        let answers = LiveBox<[CoreError]>([.offline, .forbidden])
        let sender = try sender { throw answers.change { $0.removeFirst() } }
        await add(1, to: sender)
        #expect(await sender.run() == .failed(.refused(.forbidden)))
        #expect(refreshed.value == 2)
    }

    @Test(arguments: [500, 503, 429, 200]) func aServerInTroubleIsAskedAgainWithBackoff(status: Int) async throws {
        edge.script(.status(201), .status(201), .status(status), .status(status), .status(status), .status(status))
        let sender = try sender()
        await add(1, to: sender)
        await sender.finish()
        #expect(await sender.run() == .finished)
        #expect(clock.pauses.value == [1, 2, 4, 5])
        #expect(edge.segments == [name(0)])
        #expect(edge.requests.filter { $0 == "master.m3u8" }.count == 2)
        #expect(statuses.value.contains { $0.isReconnecting })
        #expect(statuses.value.last?.isReconnecting == false)
        #expect(edge.violations == [])
    }

    @Test func noAnswerKeepsThirtySecondsThenDropsTheOldestWithADiscontinuity() async throws {
        let sender = try sender()
        await add(2, to: sender)
        let running = Task { await sender.run() }
        // The second playlist goes once the sender has taken both segments off its queue.
        #expect(await eventually { edge.requests.filter { $0 == "720/index.m3u8" }.count == 2 })
        edge.always(.none)
        for _ in 0..<20 {
            await sender.add(Data([1]), run: 0, duration: 2, date: Date(), bitrate: LiveFormat.maxBitrate)
        }
        #expect(await eventually { edge.requests.contains { $0.hasSuffix(" none") } })
        #expect(await sender.status.queuedSeconds <= 30)
        edge.always(.status(201))
        await sender.finish()
        #expect(await running.value == .finished)
        let dropped = await sender.status.droppedSegments
        #expect(dropped == 5)
        #expect(edge.segments.count == 2 + 20 - dropped)
        // The recording gets its discontinuity from the hole in the numbers. A segment on its way while the others are
        // dropped stays, so there is a hole on one side of it or on both.
        let sent = edge.segments.compactMap { Int($0.dropFirst(8).dropLast(4)) }
        #expect((1...2).contains(zip(sent, sent.dropFirst()).filter { $1 != $0 + 1 }.count))
        #expect(edge.violations == [])
    }

    @Test func aFileRefusedForGoodStops() async throws {
        edge.script(.status(413, "Too large"))
        let sender = try sender()
        await add(1, to: sender)
        #expect(await sender.run() == .failed(.rejected(status: 413)))
        #expect(failures.value.first?.response == "Too large")
    }

    @Test func slowSegmentsLowerTheBitrate() async throws {
        edge.script(.status(201), .status(201), .slow(2.5))
        let sender = try sender()
        await add(1, to: sender)
        await sender.finish()
        #expect(await sender.run() == .finished)
        #expect(statuses.value.last?.bitrate == LiveBitrate.steps[1])
    }

    @Test func cancellingStopsAnIdleSender() async throws {
        let sender = try sender()
        let running = Task { await sender.run() }
        running.cancel()
        #expect(await running.value == .cancelled)
    }
}
