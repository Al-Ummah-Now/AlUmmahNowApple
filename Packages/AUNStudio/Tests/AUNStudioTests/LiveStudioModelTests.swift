import AUNCoreBridge
import AUNDesign
import Foundation
import SwiftUI
import Testing

@testable import AUNStudio

/// The server's side of a creator's streams, as a test sets it.
private final class FakeLiveStudio: LiveStudioServicing {
    let log = LiveBox<[String]>([])
    let refusal = LiveBox<CoreError?>(nil)
    let state = LiveBox(StudioLiveState(status: .scheduled))
    let chat = LiveBox(StudioLiveChat(messages: []))
    let ingest = LiveBox<LiveIngest?>(
        LiveIngest(transport: "rtmp", url: "rtmp://live.example.test/live", streamKey: LiveStreamKey("k-1")))

    private func answer(_ call: String) throws {
        log.change { $0.append(call) }
        if let refusal = refusal.value { throw refusal }
    }

    func liveStreams(channelID: String) async throws -> [StudioLiveStream] {
        [StudioLiveStream(id: "s1", title: "Evening adhkar", status: state.value.status, peakViewers: 40)]
    }
    func createLiveStream(_ draft: LiveDraft, withChat: Bool, channelID: String) async throws -> StudioLiveStream {
        try answer("create \(draft.title) \(withChat ? "chat" : "no chat")")
        return StudioLiveStream(
            id: "s1", title: draft.title, isPrivate: draft.isPrivate, allowsChat: draft.allowsChat, tags: draft.tags)
    }
    func updateLiveStream(
        id: String, _ draft: LiveDraft, withChat: Bool, channelID: String
    ) async throws -> StudioLiveStream {
        try answer("update \(id) \(draft.title)")
        return StudioLiveStream(id: id, title: draft.title)
    }
    func deleteLiveStream(id: String, channelID: String) async throws { try answer("delete \(id)") }
    func encoderIngest(streamID: String, channelID: String) async throws -> LiveIngest? {
        try answer("ingest \(streamID)")
        return ingest.value
    }
    func startLiveStream(id: String, channelID: String) async throws -> LiveIngest? {
        try answer("start \(id)")
        return ingest.value
    }
    func liveState(streamID: String, channelID: String) async throws -> StudioLiveState { state.value }
    func liveChat(streamID: String, channelID: String) async throws -> StudioLiveChat { chat.value }
    func sendLiveChat(_ text: String, streamID: String, channelID: String) async throws -> LiveChatMessage {
        try answer("say \(text)")
        return LiveChatMessage(id: "mine", authorName: "Creator", text: text, offsetMs: 9)
    }
}

private final class FakeControls: LiveCaptureControls {
    let light = LiveBox(false)
    func currentMicrophone() async -> LiveDevice? { LiveDevice(id: "mic", name: "Mic") }
    func hasLight() async -> Bool { true }
    func setLight(_ on: Bool) async -> Bool {
        light.value = on
        return on
    }
    func soundLevel() -> Double { 0.5 }
}

/// Everything a Live page shows and does, without a camera or a server.
@MainActor
struct LiveStudioModelTests {
    private let studio = FakeLiveStudio()
    private let encoders = LiveBox<[FakeEncoder]>([])
    private let errors = LiveBox<[String]>([])

    private func model(
        _ source: LiveStudioModel.Source = .device, camera: SyntheticCamera = SyntheticCamera(),
        broadcast: FakeLiveService = FakeLiveService(), hasCamera: Bool = true
    ) -> LiveStudioModel {
        var services = StudioServices.fixtures(signedIn: true)
        services.liveStudio = studio
        services.liveBroadcast = broadcast
        var capture = LiveCapture(source: camera, controls: FakeControls(), preview: AnyView(EmptyView()))
        capture.makeBroadcaster = { [encoders] service in
            LiveBroadcaster(
                source: camera, service: service, edge: FakeEdge(), numbers: MemoryLiveNumbers(), report: { _ in },
                pause: { try await Task.sleep(for: .seconds($0 / 100)) }
            ) { _, output in
                let encoder = FakeEncoder(output: output)
                encoders.change { $0.append(encoder) }
                return encoder
            }
        }
        // The tests read the server themselves: the model's own reads never come round.
        return LiveStudioModel(
            channelID: "c1", source: source, capture: hasCamera ? capture : nil, services: services, hasChatFeature: true,
            onError: { [errors] error in errors.change { $0.append("\(error)") } },
            pause: { _ in try await Task.sleep(for: .seconds(3600)) })
    }

    @Test func tagsGoWithTheStreamAndALongOneHoldsItBack() async throws {
        let model = model(.encoder)
        model.draft.title = "Evening adhkar"
        model.tags.text = "adhkar, " + String(repeating: "a", count: 60)
        await model.prepareEncoder()
        #expect(studio.log.value.isEmpty, "nothing is made while a tag cannot be saved")
        #expect(model.tags.problems == [.tooLong] && model.tags.focusRequests == 1)
        model.tags.text = ""
        await model.prepareEncoder()
        #expect(model.stream?.tags == ["adhkar"])
        await model.open(StudioLiveStream(id: "s2", title: "Khutbah", tags: ["khutbah"]))
        #expect(model.tags.tags == ["khutbah"])
    }

    private func putOnAir(_ model: LiveStudioModel) async throws {
        model.draft.title = "Evening adhkar"
        await model.openCamera()
        await model.goLive()
        let encoder = try #require(encoders.value.last)
        encoder.output(.initialization(run: 0, Data([9])))
        encoder.segment()
        #expect(await eventually { model.stage == .onAir })
    }

    private func message(_ id: String) -> LiveChatMessage {
        LiveChatMessage(id: id, authorName: "Omar", text: "Salam", offsetMs: 0)
    }

    // MARK: Before

    @Test func openingThePageSendsNothing() async {
        let model = model()
        await model.openCamera()
        #expect(model.stage == .setup)
        #expect(model.broadcaster?.state == .previewing)
        #expect(model.microphone?.name == "Mic")
        #expect(studio.log.value.isEmpty)
        #expect(encoders.value.isEmpty)
        await model.close()
        #expect(studio.log.value.isEmpty)
        #expect(model.broadcaster?.state == .idle)
    }

    @Test func aTitleIsNeeded() async {
        let model = model()
        model.draft.title = "   "
        await model.goLive()
        #expect(model.isTitleMissing)
        #expect(studio.log.value.isEmpty)
        model.draft.title = "Adhkar"
        model.titleChanged()
        #expect(!model.isTitleMissing)
    }

    @Test func aRefusalIsSaidAndNothingIsSent() async {
        let model = model()
        model.draft.title = "Adhkar"
        studio.refusal.value = .refused(Refusal(code: Refusal.liveHoursUsed))
        await model.goLive()
        #expect(model.stage == .setup)
        #expect(model.shownProblem == "studio.live.error.hoursUsed")
        #expect(errors.value.count == 1)
        #expect(encoders.value.isEmpty)
        // The next try clears it.
        studio.refusal.value = nil
        await model.goLive()
        #expect(model.shownProblem == nil)
        await model.close()
    }

    @Test func aRefusedCameraLeadsToSettings() async {
        let model = model(camera: SyntheticCamera(failure: .cameraDenied))
        await model.openCamera()
        #expect(model.needsSettings)
        #expect(model.shownProblem == "studio.live.error.camera")
        await model.use(.encoder)
        #expect(!model.needsSettings)
        #expect(model.shownProblem == nil)
    }

    @Test func choosingThisDeviceLeavesTheCameraOff() async {
        let camera = SyntheticCamera()
        let model = model(.encoder, camera: camera)
        await model.use(.device)
        #expect(model.source == .device)
        #expect(!model.isCameraOn)
        #expect(camera.handler.value == nil)
        await model.openCamera()
        #expect(model.isCameraOn && !model.isCameraStarting)
        await model.use(.encoder)
        #expect(!model.isCameraOn)
        #expect(camera.handler.value == nil)
    }

    @Test func withoutACameraOnlyAnEncoderIsLeft() async {
        let model = model(hasCamera: false)
        #expect(model.source == .encoder)
        await model.use(.device)
        #expect(model.source == .encoder)
    }

    // MARK: This device

    @Test func fromTheFormToTheRecording() async throws {
        let broadcast = FakeLiveService()
        let model = model(broadcast: broadcast)
        try await putOnAir(model)
        #expect(studio.log.value == ["create Evening adhkar chat"])
        #expect(model.connection == .good)

        studio.state.value = StudioLiveState(status: .live, isReceiving: true, viewers: 128, hasChat: true, canPost: true)
        studio.chat.value = StudioLiveChat(messages: [message("m1"), message("m2")])
        await model.refresh()
        #expect(model.viewers == 128)
        #expect(model.canPost)
        #expect(model.messages.count == 2)

        await model.toggleLight()
        #expect(model.isLit)
        model.setMuted(true)
        #expect(encoders.value.last?.muted.value == true)

        await model.end()
        #expect(model.stage == .ended)
        #expect(!model.isLit)
        #expect(broadcast.ended.value == 1)
        // An answer from just before the end does not put it back on air.
        await model.refresh()
        #expect(model.stage == .ended)

        let start = Date(timeIntervalSince1970: 1000)
        studio.state.value = StudioLiveState(status: .ended, startedAt: start, endedAt: start.addingTimeInterval(2538))
        await model.refresh()
        #expect(!model.isRecordingReady)
        #expect(model.elapsed(at: .now) == 2538)
        #expect(model.peakViewers == 128)
        #expect(model.messageCount == 2)
        studio.state.value.recordingURL = URL(string: "https://example.test/recording.m3u8")
        await model.refresh()
        #expect(model.isRecordingReady)
        await model.close()
        #expect(!studio.log.value.contains("delete s1"))
    }

    @Test func leavingTheAppShowsAPausedStream() async throws {
        let camera = SyntheticCamera()
        let model = model(camera: camera)
        try await putOnAir(model)
        camera.emit(.interrupted(.appInBackground))
        #expect(await eventually { model.connection == .paused(.appInBackground) })
        #expect(model.isOnAir)
        camera.emit(.resumed)
        #expect(await eventually { model.connection == .good })
        await model.end()
    }

    @Test func aStreamThatNeverWentOnAirIsTakenAway() async {
        let model = model()
        model.draft.title = "Adhkar"
        await model.goLive()
        #expect(model.isStarting)
        await model.close()
        #expect(studio.log.value.last == "delete s1")
        #expect(model.broadcaster?.isSendingOrWaiting == false)
        #expect(model.broadcaster?.isCameraOpen == false)
    }

    @Test func aPlannedStreamStaysWhenThePageCloses() async {
        let model = model()
        await model.open(StudioLiveStream(id: "s1", title: "Friday khutbah", isPrivate: true))
        #expect(model.draft.title == "Friday khutbah")
        #expect(model.draft.isPrivate)
        await model.close()
        #expect(studio.log.value.isEmpty)
    }

    @Test func aServiceThatTakesOnlyEncodersOffersOne() async {
        let model = model(broadcast: FakeLiveService([.success(FakeEdge.ingest(transport: "rtmp"))]))
        model.draft.title = "Adhkar"
        await model.goLive()
        #expect(model.shownProblem == "studio.live.error.notFromThisDevice")
        await model.use(.encoder)
        await model.prepareEncoder()
        #expect(model.stage == .encoder)
        // The same stream, and nothing about it changed.
        #expect(studio.log.value == ["create Adhkar chat", "ingest s1"])
    }

    // MARK: Another encoder

    @Test func anEncoderGoesOnAirWhenItsPictureArrives() async {
        let broadcast = FakeLiveService()
        let model = model(.encoder, broadcast: broadcast)
        await model.prepareEncoder()
        #expect(model.isTitleMissing)
        #expect(model.stage == .setup)
        model.draft.title = "Adhkar"
        await model.prepareEncoder()
        #expect(model.stage == .encoder)
        #expect(model.ingest?.url == "rtmp://live.example.test/live")

        model.draft.title = "Evening adhkar"
        await model.goLive()
        #expect(model.isEncoderStarted)
        #expect(model.stage == .encoder)
        #expect(studio.log.value == ["create Adhkar chat", "ingest s1", "update s1 Evening adhkar", "start s1"])

        studio.state.value = StudioLiveState(status: .live, isReceiving: true, viewers: 3)
        await model.refresh()
        #expect(model.stage == .onAir)
        #expect(model.connection == .good)
        studio.state.value.isReceiving = false
        await model.refresh()
        #expect(model.connection == .reconnecting)

        // It goes on without this page.
        await model.close()
        #expect(broadcast.ended.value == 0)
        #expect(!studio.log.value.contains("delete s1"))
        await model.end()
        #expect(broadcast.ended.value == 1)
        #expect(model.stage == .ended)
    }

    @Test func theStepsSayWhichButtonOfOBSSendsTheStream() {
        func way(_ transport: String) -> LiveEncoderWay {
            LiveEncoderWay(LiveIngest(transport: transport, url: "", streamKey: LiveStreamKey("k")))
        }
        for language in [AppLanguage.en, .ar] {
            let l10n = L10n(language)
            for way in LiveEncoderWay.allCases {
                #expect(way.steps.count == (way == .rtmp ? 4 : 3))
                for key in way.steps + [way.next] { #expect(l10n(key) != key) }
            }
            #expect(l10n(way("rtmp").steps[1]).contains("Keyframe Interval"))
            #expect(l10n(way("rtmp").steps[3]).contains("Start Streaming"))
            #expect(!l10n(way("rtmp").steps[3]).contains("Start Recording"))
            #expect(l10n(way("https-hls").steps[2]).contains("Start Recording"))
            #expect(l10n(way("https-hls").next).contains("Start Recording"))
            for part in way("srt").steps + [way("srt").next] { #expect(!l10n(part).contains("OBS")) }
        }
    }

    @Test func anEndThatWasNotConfirmedStaysOnAir() async {
        let model = model(.encoder, broadcast: FakeLiveService(endings: [.offline, nil]))
        studio.state.value = StudioLiveState(status: .live, isReceiving: true)
        await model.open(StudioLiveStream(id: "s1", title: "Adhkar", status: .live))
        #expect(model.stage == .onAir)
        await model.end()
        #expect(model.stage == .onAir)
        #expect(model.shownProblem == "studio.live.error.end")
        await model.end()
        #expect(model.stage == .ended)
        #expect(model.shownProblem == nil)
    }

    // MARK: Chat

    @Test func theCountIsLeftOutWhenMessagesWereMissed() async {
        let model = model(.encoder)
        studio.state.value = StudioLiveState(status: .live, isReceiving: true, hasChat: true, canPost: true)
        studio.chat.value = StudioLiveChat(messages: [message("m8"), message("m9")], hasOlder: true)
        await model.open(StudioLiveStream(id: "s1", title: "Adhkar", status: .live))
        #expect(model.messages.count == 2)
        #expect(model.messageCount == nil)
        await model.close()
    }

    @Test func aRefusedMessageKeepsItsText() async {
        let model = model(.encoder)
        studio.state.value = StudioLiveState(status: .live, isReceiving: true, hasChat: true, canPost: true)
        await model.open(StudioLiveStream(id: "s1", title: "Adhkar", status: .live))
        model.reply = "https://example.test"
        studio.refusal.value = .refused(Refusal(code: Refusal.liveChatLink))
        await model.sendReply()
        #expect(model.chatProblem == "viewer.chat.refusal.link")
        #expect(model.reply == "https://example.test")
        studio.refusal.value = .refused(Refusal(code: Refusal.rateLimited, retryAfter: 2))
        await model.sendReply()
        #expect(model.chatProblem == "viewer.chat.refusal.tooFast")
        studio.refusal.value = nil
        model.reply = " Welcome "
        await model.sendReply()
        #expect(studio.log.value.last == "say Welcome")
        #expect(model.reply.isEmpty)
        #expect(model.chatProblem == nil)
        #expect(model.messages.last?.id == "mine")
        await model.close()
    }
}

/// Why a creator may not go live, in both languages.
@MainActor
struct LiveProblemTests {
    private let owner = StudioChannel(id: "c1", name: "Mine", role: .owner)
    private let shared = StudioChannel(id: "c2", name: "Theirs", role: .admin, capabilities: ["live.manage"])

    @Test func everyReasonHasItsTextAndNoneNamesTheSitesBudget() {
        let codes = [
            Refusal.liveHoursUsed, Refusal.liveConcurrentLimit, Refusal.liveStreamRemoved, Refusal.liveNotInTier,
            Refusal.accountPendingDeletion, "something_new",
        ]
        var keys = codes.map { LiveProblem.key(CoreError.refused(Refusal(code: $0))) }
        keys += [402, 500, 502, 503].map { LiveProblem.key(CoreError.http(status: $0)) }
        keys += [CoreError.offline, .featureOff, .notFound].map { LiveProblem.key($0) }
        let failures: [LiveFailure] = [
            .notFromThisDevice, .refused(.offline), .keyRefused, .encoder, .endNotConfirmed, .source(.cameraDenied),
            .source(.microphoneDenied), .source(.noCamera), .source(.system(1)),
        ]
        keys += failures.map { LiveProblem.key($0) }
        for key in Set(keys) {
            let english = L10n(.en)(key)
            #expect(english != key)
            #expect(L10n(.ar)(key) != key)
            for word in ["budget", "capacity", "tier", "plan"] {
                #expect(!english.localizedCaseInsensitiveContains(word), "\(key): \(english)")
            }
        }
    }

    @Test func usedHoursAreTheOwnersOwn() {
        let used = CreatorAccess(liveRefusal: .hoursUsed)
        #expect(LiveProblem.standing(used, channel: owner) == "studio.live.error.hoursUsed")
        #expect(LiveProblem.standing(used, channel: shared) == nil)
        #expect(
            LiveProblem.standing(CreatorAccess(pendingDeletion: true), channel: shared) == "studio.live.error.pendingDeletion")
        #expect(LiveProblem.standing(CreatorAccess(), channel: owner) == nil)
        #expect(LiveProblem.standing(nil, channel: owner) == nil)
    }
}

/// Who sees Create and Live, and what a stream on air holds still.
@MainActor
struct LiveSessionTests {
    private func session(off: Set<String> = []) async -> StudioSession {
        let session = StudioSession(
            services: .fixtures(signedIn: true, accountState: .creator, featuresOff: off),
            authenticator: FixtureWebAuthenticator(), defaults: UserDefaults(suiteName: "live-\(UUID().uuidString)")!)
        await session.start()
        return session
    }

    @Test func createShowsForEitherWayIn() async {
        let both = await session()
        #expect(both.showsLive && both.showsUpload && both.showsCreate)
        let noUpload = await session(off: ["upload"])
        #expect(noUpload.showsCreate && noUpload.showsLive && !noUpload.showsUpload)
        let noLive = await session(off: ["live"])
        #expect(noLive.showsCreate && !noLive.showsLive)
        let neither = await session(off: ["upload", "live"])
        #expect(!neither.showsCreate)
    }

    @Test func onlyRolesThatManageStreamsSeeLive() async {
        let session = await session()
        await session.select(
            StudioChannel(id: "c3", name: "Desk", role: .moderator, capabilities: ["comment.moderate"]))
        #expect(!session.showsLive)
        await session.select(StudioChannel(id: "c4", name: "Paused", role: .owner, isSuspended: true))
        #expect(!session.showsLive)
    }

    @Test func aWeakConnectionLightsFewerBars() {
        #expect(LiveConnectionView.strength(.good) == 1)
        #expect(LiveConnectionView.strength(.weak) < 0.5)
    }

    @Test func aStreamOnAirKeepsTheAccount() async {
        let session = await session()
        let model = LiveStudioModel(
            channelID: "fixture-channel", source: .encoder, capture: nil, services: session.services, hasChatFeature: false,
            pause: { _ in try await Task.sleep(for: .seconds(3600)) })
        session.live = model
        #expect(!session.accountLocked)
        model.draft.title = "Adhkar"
        await model.prepareEncoder()
        await model.goLive()
        #expect(model.isOnAir)
        #expect(session.accountLocked)
        await session.signOut(FixtureAccountService.creator.id)
        #expect(session.account != nil)
        await model.end()
        #expect(!session.accountLocked)
        await model.close()
    }
}
