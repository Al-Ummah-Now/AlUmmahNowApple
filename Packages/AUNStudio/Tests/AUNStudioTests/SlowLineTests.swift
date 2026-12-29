import Foundation
import Testing

@testable import AUNCoreBridge
@testable import AUNStudio

/// Whole uploads over slow and broken lines: the file arrives whole, once, and little of it is sent twice.
@MainActor
@Suite(.serialized, .timeLimit(.minutes(60)))
struct SlowLineTests {
    private func queue(_ studio: LineStudio, _ scale: Double, store: UploadStore = SlowUploads.store()) -> UploadQueue {
        let queue = UploadQueue(
            studio: studio, transfer: TUSTransfer(chunkConfiguration: .ephemeral, control: URLSession(configuration: .ephemeral)),
            store: store, stallLimit: .seconds(60 / scale), defaults: SlowUploads.defaults(),
            timing: UploadTiming.live.faster(scale))
        queue.setSignedInAccounts(["a1"])
        return queue
    }

    private func expectWhole(_ queue: UploadQueue, _ server: SlowLineServer, _ original: Data) {
        #expect(queue.jobs[0].state == .done, "\(queue.jobs[0].state) \(queue.jobs[0].failure ?? "")")
        #expect(server.stored.count == original.count)
        #expect(SlowUploads.hash(server.stored) == SlowUploads.hash(original))
        #expect(server.creates == 1)
    }

    /// U1 to U7 over the test's own line, with a server that keeps cut pieces and with one that drops them.
    @Test(arguments: [Line.slowAndBroken, .comesAndGoes], [true, false])
    func aFileArrivesOverABreakingLine(_ line: Line, keeps: Bool) async throws {
        let server = try SlowLineServer(line.faster(20), keepsCutPieces: keeps)
        defer { server.stop() }
        let source = try SlowUploads.file(bytes: line.name == Line.comesAndGoes.name ? 12_000_000 : 3_000_000)
        let original = try Data(contentsOf: source)
        let queue = queue(LineStudio(endpoint: server.endpoint), 20)
        queue.enqueue([SlowUploads.job(source)])
        try await settled(queue, within: .seconds(240))
        expectWhole(queue, server, original)
        #expect(server.cuts > 0, "the line broke")
        // Also a server that drops a cut piece: the pieces of a line that breaks are small.
        #expect(Double(server.bodyBytes) <= Double(original.count) * 1.15)
    }

    /// U9: every piece is refused once its token has ended, and the upload goes on with a new one.
    @Test func theTokenEndsInTheMiddle() async throws {
        let server = try SlowLineServer(.good, keepsCutPieces: true)
        defer { server.stop() }
        server.tokens = ["Bearer one"]
        let studio = LineStudio(endpoint: server.endpoint, recommended: 512 << 10)
        await studio.hand(out: ["Bearer one"])
        let source = try SlowUploads.file(bytes: 5_000_000)
        let original = try Data(contentsOf: source)
        let queue = queue(studio, 20)
        queue.enqueue([SlowUploads.job(source)])
        while server.stored.count < 1_000_000, queue.jobs[0].state != .failed { try await Task.sleep(for: .milliseconds(2)) }
        server.tokens = ["Bearer two"]
        // One more request with the old token is refused; from then on there is a new one.
        await studio.hand(out: ["Bearer one", "Bearer two"])
        try await settled(queue)
        expectWhole(queue, server, original)
    }

    /// U6: no answer for longer than eight tries take, then the server is back.
    @Test func aServerThatIsDownForLongIsWaitedFor() async throws {
        let server = try SlowLineServer(.good, keepsCutPieces: false)
        defer { server.stop() }
        let source = try SlowUploads.file(bytes: 2_000_000)
        let original = try Data(contentsOf: source)
        let queue = queue(LineStudio(endpoint: server.endpoint), 200)
        server.isDown = true
        queue.enqueue([SlowUploads.job(source)])
        let id = queue.jobs[0].id
        for _ in 0..<1000 where queue.line.tries[id, default: 0] < 9 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(queue.line.tries[id, default: 0] >= 9)
        #expect(queue.jobs[0].failure == nil)
        #expect(queue.line.waits[id] == .server)
        server.isDown = false
        try await settled(queue)
        expectWhole(queue, server, original)
        #expect(queue.line.tries[id] == nil)
    }

    /// U7, U10: the app is closed in the middle and opened again; the new start goes on from what the server has.
    @Test(arguments: [true, false]) func aClosedAppGoesOnWhereItWas(_ keeps: Bool) async throws {
        let server = try SlowLineServer(.slowAndBroken.faster(40), keepsCutPieces: keeps)
        defer { server.stop() }
        let source = try SlowUploads.file(bytes: 3_000_000)
        let original = try Data(contentsOf: source)
        let store = SlowUploads.store()
        let first = queue(LineStudio(endpoint: server.endpoint), 40, store: store)
        first.enqueue([SlowUploads.job(source)])
        while server.stored.count < 1_000_000, first.jobs[0].state != .failed { try await Task.sleep(for: .milliseconds(2)) }
        // What the file on the disk says at this moment is all the next start has.
        let saved = store.load()
        first.pause(first.jobs[0].id)
        while !first.tasks.isEmpty { try await Task.sleep(for: .milliseconds(2)) }
        store.save(saved)
        let before = server.stored.count

        let studio = LineStudio(endpoint: server.endpoint)
        let second = queue(studio, 40, store: store)
        #expect(second.jobs[0].savedFraction > 0)
        #expect(second.line.goingOn == [second.jobs[0].id])
        try await settled(second)
        expectWhole(second, server, original)
        #expect(await studio.initiations.isEmpty, "no second video")
        #expect(before >= 1_000_000)
        #expect(!FileManager.default.fileExists(atPath: source.path), "the copy goes once everything is there")
        #expect(try FileManager.default.contentsOfDirectory(atPath: second.pieces.folder.path).isEmpty)
    }

    /// iOS goes on with a piece while the app is closed: the next start waits for it and does not send it again.
    @Test func aPieceFromBeforeIsWaitedFor() async throws {
        let server = try SlowLineServer(.verySlow.faster(20), keepsCutPieces: true)
        defer { server.stop() }
        let source = try SlowUploads.file(bytes: 400_000)
        let transfer = TUSTransfer(chunkConfiguration: .ephemeral)
        let url = try await transfer.create(endpoint: server.endpoint, headers: [:], size: 400_000, metadata: [:])
        var request = URLRequest(url: url)
        request.httpMethod = "PATCH"
        request.setValue("0", forHTTPHeaderField: "Upload-Offset")
        let earlier = transfer.chunks.uploadTask(with: request, fromFile: source)
        earlier.taskDescription = url.absoluteString
        earlier.resume()
        try await transfer.takeOver(url) { _ in }
        #expect(server.stored.count == 400_000)
        #expect(try await transfer.offset(of: url, headers: [:]) == 400_000)
    }

    /// The system ends a silent piece, or begins it again in the background, sooner than the server has put a file together.
    @Test func theSystemWaitsLongerForTheLastAnswer() async throws {
        let server = try SlowLineServer(.none, keepsCutPieces: true)
        defer { server.stop() }
        server.lastAnswer = 4
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 1
        let transfer = TUSTransfer(chunkConfiguration: configuration)
        let file = try SlowUploads.file(bytes: 100_000)
        let first = try await transfer.create(endpoint: server.endpoint, headers: [:], size: 100_000, metadata: [:])
        await #expect(throws: URLError.self) {
            try await transfer.send(chunk: file, to: first, offset: 0, headers: [:]) { _ in }
        }
        let second = try await transfer.create(endpoint: server.endpoint, headers: [:], size: 100_000, metadata: [:])
        #expect(try await transfer.sendLast(chunk: file, to: second, offset: 0, headers: [:]) { _ in } == 100_000)
        #expect(server.pieces == [100_000, 100_000], "each was sent once")
    }

    // MARK: Over the main repository's slow-line proxy

    /// One line of the proxy: `scripts/ci.sh` starts them, each before its own port of this computer.
    struct ProxyLine: Sendable, CustomTestStringConvertible {
        var name: String
        var port: UInt16
        var megabytes: Double
        var testDescription: String { name }

        static let all = [
            ProxyLine(name: "very slow", port: 9400, megabytes: 1.5),
            ProxyLine(name: "slow and broken", port: 9410, megabytes: 6),
            ProxyLine(name: "slow and broken, silent", port: 9420, megabytes: 6),
            ProxyLine(name: "comes and goes", port: 9430, megabytes: 16),
            ProxyLine(name: "good", port: 9440, megabytes: 30),
        ]
    }

    private nonisolated static let environment = ProcessInfo.processInfo.environment
    private nonisolated static let scale = environment["AUN_SLOW_LINE_SCALE"].flatMap(Double.init)

    /// The whole table of the spec. `up` of the proxy counts everything that passed, headers too.
    @Test(.enabled(if: scale != nil), arguments: ProxyLine.all, [true, false])
    func aFileArrivesOverTheProxysLine(_ line: ProxyLine, keeps: Bool) async throws {
        if let only = Self.environment["AUN_SLOW_LINE_ONLY"], only != line.name { return }
        if let only = Self.environment["AUN_SLOW_LINE_SERVER"], only != (keeps ? "keeps" : "drops") { return }
        let scale = try #require(Self.scale)
        let server = try SlowLineServer(.none, keepsCutPieces: keeps, at: line.port + 2)
        defer { server.stop() }
        let megabytes = Self.environment["AUN_SLOW_LINE_MB"].flatMap(Double.init) ?? line.megabytes
        let source = try SlowUploads.file(bytes: Int(megabytes * 1_000_000))
        let original = try Data(contentsOf: source)
        let before = try await stats(line)
        let began = ContinuousClock.now
        let endpoint = try #require(URL(string: "http://127.0.0.1:\(line.port)/api/videos/tus"))
        let queue = queue(LineStudio(endpoint: endpoint), scale)
        queue.enqueue([SlowUploads.job(source)])
        var highest = 0.0
        while queue.jobs[0].state != .done, queue.jobs[0].state != .failed, ContinuousClock.now - began < .seconds(3500) {
            #expect(queue.jobs[0].fraction >= highest)
            highest = queue.jobs[0].fraction
            try await Task.sleep(for: .milliseconds(50))
        }
        let time = (ContinuousClock.now - began) / .seconds(1) * scale
        expectWhole(queue, server, original)
        let after = try await stats(line)
        let sent = after.up - before.up
        let ratio = Double(sent) / Double(original.count)
        #expect(ratio <= 1.15)
        try report(
            "\(line.name) | \(megabytes) MB | \(keeps ? "keeps" : "drops") cut pieces | \(Int(time)) s | sent \(sent) bytes, "
                + "\((ratio * 1000).rounded() / 1000) times | cuts \(after.cuts - before.cuts) | pieces \(server.pieces.count)")
    }

    private struct Stats: Decodable {
        var up: Int
        var cuts: Int
    }

    private func stats(_ line: ProxyLine) async throws -> Stats {
        let url = try #require(URL(string: "http://127.0.0.1:\(line.port + 1)/stats"))
        return try await JSONDecoder().decode(Stats.self, from: URLSession.shared.data(from: url).0)
    }

    /// One line for the job's log.
    private func report(_ text: String) throws {
        guard let path = Self.environment["AUN_SLOW_LINE_REPORT"] else { return }
        let file = URL(filePath: path)
        let all = ((try? String(contentsOf: file, encoding: .utf8)) ?? "") + text + "\n"
        try all.write(to: file, atomically: true, encoding: .utf8)
    }
}
