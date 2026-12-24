import AUNCoreBridge
import Foundation
import Testing

@testable import AUNStudio

/// The state a page shows, with an encoder the test speaks for.
@MainActor
struct LiveBroadcasterTests {
    private let camera = SyntheticCamera()
    private let edge = FakeEdge()
    private let encoders = LiveBox<[FakeEncoder]>([])

    private func broadcaster(
        _ service: FakeLiveService = FakeLiveService(), camera: SyntheticCamera? = nil,
        pause: @escaping @Sendable (Double) async throws -> Void = { try await Task.sleep(for: .seconds($0 / 100)) }
    ) -> LiveBroadcaster {
        LiveBroadcaster(
            source: camera ?? self.camera, service: service, edge: edge, numbers: MemoryLiveNumbers(), report: { _ in },
            pause: pause
        ) { [encoders] _, output in
            let encoder = FakeEncoder(output: output)
            encoders.change { $0.append(encoder) }
            return encoder
        }
    }

    private func encoder() throws -> FakeEncoder { try #require(encoders.value.last) }

    /// On air with one segment stored.
    private func onAir(_ live: LiveBroadcaster) async throws -> FakeEncoder {
        await live.goLive(streamID: "s1")
        let encoder = try encoder()
        encoder.output(.initialization(run: 0, Data([9])))
        encoder.segment()
        #expect(await eventually { live.state == .live })
        return encoder
    }

    @Test func fromPreviewToLiveToEnded() async throws {
        let service = FakeLiveService()
        let live = broadcaster(service)
        #expect(live.state == .idle)
        await live.openCamera()
        #expect(live.state == .previewing)
        #expect(live.cameras.count == 2)
        // The preview sends nothing.
        #expect(encoders.value.isEmpty)
        await live.goLive(streamID: "s1")
        #expect(live.state == .preparing)
        #expect(live.elapsed() == 0)
        let encoder = try encoder()
        encoder.output(.initialization(run: 0, Data([9])))
        encoder.segment()
        #expect(await eventually { live.state == .live })
        let started = try #require(live.startedAt)
        #expect(live.elapsed(at: started.addingTimeInterval(65)) == 65)
        // The last segment is still with the encoder when End stream is pressed.
        encoder.segment()
        await live.end()
        #expect(live.state == .ended(byCreator: true))
        #expect(encoder.finished.value)
        #expect(edge.segments.count == 2)
        #expect(service.ended.value == 1)
        #expect(live.elapsed(at: .distantFuture) < 60)
        await live.closeCamera()
        #expect(camera.handler.value == nil)
    }

    @Test func settingsForAnotherEncoderAreRefusedBeforeAnythingIsSent() async {
        let live = broadcaster(FakeLiveService([.success(FakeEdge.ingest(transport: "rtmp"))]))
        await live.goLive(streamID: "s1")
        #expect(live.state == .failed(.notFromThisDevice))
        #expect(encoders.value.isEmpty)
        #expect(edge.requests.isEmpty)
    }

    @Test func aRefusalSaysWhy() async {
        let refusal = CoreError.refused(Refusal(code: "live_not_in_tier"))
        let live = broadcaster(FakeLiveService([.failure(refusal)]))
        await live.goLive(streamID: "s1")
        #expect(live.state == .failed(.refused(refusal)))
    }

    @Test func noCameraAccessNeverAsksTheServer() async {
        let service = FakeLiveService()
        let live = broadcaster(service, camera: SyntheticCamera(failure: .cameraDenied))
        await live.goLive(streamID: "s1")
        #expect(live.state == .failed(.source(.cameraDenied)))
        #expect(service.asked.value == 0)
    }

    @Test func aLostConnectionReconnects() async throws {
        let live = broadcaster()
        let encoder = try await onAir(live)
        edge.always(.none)
        encoder.segment()
        #expect(await eventually { live.state == .reconnecting })
        edge.always(.status(201))
        #expect(await eventually { live.state == .live })
        #expect(edge.segments.count == 2)
        await live.end()
    }

    @Test func anInterruptionWaitsAndGoesOn() async throws {
        let service = FakeLiveService()
        let live = broadcaster(service)
        let encoder = try await onAir(live)
        camera.emit(.interrupted(.appInBackground))
        #expect(await eventually { live.state == .interrupted(.appInBackground) })
        #expect(encoder.interruptions.value == 1)
        #expect(service.ended.value == 0)
        camera.emit(.resumed)
        #expect(await eventually { live.state == .live })
        encoder.output(.initialization(run: 1, Data([9])))
        encoder.segment(1)
        #expect(await eventually { edge.requests.contains("720/init_1.mp4") })
        await live.end()
        #expect(edge.text("720/index.m3u8").contains("#EXT-X-DISCONTINUITY"))
    }

    @Test func endedElsewhereStopsTheEncoder() async throws {
        let service = FakeLiveService()
        let live = broadcaster(service)
        let encoder = try await onAir(live)
        edge.always(.status(410))
        encoder.segment()
        #expect(await eventually { live.state == .ended(byCreator: false) })
        #expect(await eventually { encoder.finished.value })
        #expect(service.ended.value == 0)
    }

    @Test func aRefusedKeyFails() async throws {
        let live = broadcaster()
        let encoder = try await onAir(live)
        edge.always(.status(403))
        encoder.segment()
        #expect(await eventually { live.state == .failed(.keyRefused) })
    }

    @Test func anEncoderThatGivesUpFails() async throws {
        let live = broadcaster()
        let encoder = try await onAir(live)
        encoder.output(.failed)
        #expect(await eventually { live.state == .failed(.encoder) })
    }

    @Test func aCameraThatFailsOnAirFailsTheStreamAndCanBeOpenedAgain() async throws {
        let live = broadcaster()
        _ = try await onAir(live)
        camera.emit(.failed(.system(-1)))
        #expect(await eventually { live.state == .failed(.source(.system(-1))) })
        #expect(await eventually { camera.handler.value == nil })
        await live.openCamera()
        #expect(live.state == .previewing)
    }

    @Test(.timeLimit(.minutes(1))) func aCameraThatDoesNotStopHoldsNothingUp() async {
        let live = broadcaster()
        await live.openCamera()
        camera.isStuck.value = true
        await live.closeCamera()
        #expect(live.state == .idle)
        // Opening it again says so, and does not wait for good.
        await live.openCamera()
        #expect(live.state == .failed(.source(.system(0))))
        #expect(!live.isCameraOpen)
        // Once the system lets go, the next try opens it.
        camera.isStuck.value = false
        #expect(await eventually { camera.handler.value == nil })
        await live.openCamera()
        #expect(live.state == .previewing)
        #expect(camera.handler.value != nil)
        await live.closeCamera()
    }

    @Test func aPageThatGoesAwayStillGivesTheCameraItsTime() async {
        let live = broadcaster(pause: { _ in try await Task.sleep(for: .seconds(3600)) })
        await live.openCamera()
        let closing = Task { await live.closeCamera() }
        closing.cancel()
        await closing.value
        #expect(camera.handler.value == nil)
    }

    @Test func muteAndSwitchCamera() async throws {
        let live = broadcaster()
        live.setMuted(true)
        let encoder = try await onAir(live)
        #expect(encoder.muted.value)
        live.setMuted(false)
        #expect(!encoder.muted.value)
        #expect(live.camera?.id == "back")
        await live.switchCamera()
        #expect(live.camera?.id == "front")
        await live.switchCamera()
        #expect(live.camera?.id == "back")
        await live.end()
    }

    @Test func endingWithoutAConnectionStopsAfterTheLimit() async throws {
        let service = FakeLiveService([.success(FakeEdge.ingest())], endings: [.offline, .offline, nil])
        let live = broadcaster(service)
        let encoder = try await onAir(live)
        edge.always(.none)
        encoder.segment()
        await live.end()
        // The server heard it at the third try.
        #expect(live.state == .ended(byCreator: true))
        #expect(service.ended.value == 3)
    }

    @Test func anUnconfirmedEndCanBeTriedAgain() async throws {
        let service = FakeLiveService([.success(FakeEdge.ingest())], endings: [.forbidden, nil])
        let live = broadcaster(service)
        _ = try await onAir(live)
        await live.end()
        #expect(live.state == .failed(.endNotConfirmed))
        await live.end()
        #expect(live.state == .ended(byCreator: true))
    }
}
