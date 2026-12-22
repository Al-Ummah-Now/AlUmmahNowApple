import Foundation
import Testing

@testable import AUNCoreBridge

/// The live stream routes a creator's page uses, against a fake HTTP server.
struct LiveStudioTests {
    private struct Sent: Sendable {
        var method: String?
        var path: String?
        var query: String?
        var channel: String?
        var body = Data()

        func fields() throws -> [String: Any] {
            try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        }
    }

    private func service(_ body: String, status: Int = 200, sent: LockedBox<Sent>? = nil) -> NativeStudioService {
        NativeStudioService(
            baseURL: URL(string: "https://api.example.test")!,
            accounts: FixtureAccountService(signedIn: [FixtureAccountService.creator]),
            session: StubURLProtocol.session { request in
                sent?.value = Sent(
                    method: request.httpMethod, path: request.url?.path(), query: request.url?.query(),
                    channel: request.value(forHTTPHeaderField: "channelId"), body: StubURLProtocol.body(of: request))
                return (status, ["Content-Type": "application/json"], Data(body.utf8))
            })
    }

    private let stream = """
        {"id":"s1","title":"Evening adhkar","description":null,"status":"scheduled","kind":"live","isPrivate":true,
        "allowChat":false,"slowModeSeconds":30,"scheduledStartTime":"2026-12-25T13:00:00.000Z","streamKey":"secret",
        "peakViewers":7}
        """

    @Test func creatingSendsTheFormAndReadsTheStream() async throws {
        let sent = LockedBox(Sent())
        let made = try await service(#"{"success":true,"result":{"stream":\#(stream)}}"#, sent: sent)
            .createLiveStream(
                LiveDraft(title: "  Evening adhkar ", isPrivate: true, allowsChat: false, slowModeSeconds: 30),
                withChat: true, channelID: "c1")
        #expect(sent.value.method == "POST")
        #expect(sent.value.path == "/api/live-streams")
        #expect(sent.value.channel == "c1")
        let fields = try sent.value.fields()
        #expect(fields["title"] as? String == "Evening adhkar")
        #expect(fields["isPrivate"] as? Bool == true)
        #expect(fields["allowChat"] as? Bool == false)
        #expect(fields["slowModeSeconds"] as? Int == 30)
        #expect(fields["scheduledStartTime"] == nil)
        #expect(made.id == "s1")
        #expect(made.status == .scheduled)
        #expect(made.description.isEmpty)
        #expect(made.scheduledStart != nil)
        #expect(made.draft.slowModeSeconds == 30)
        #expect(!"\(made)".contains("secret"))
    }

    @Test func chatFieldsStayHomeWhereLiveChatIsOff() async throws {
        let sent = LockedBox(Sent())
        _ = try await service(#"{"success":true,"result":{"stream":\#(stream)}}"#, sent: sent)
            .updateLiveStream(id: "s1", LiveDraft(title: "New"), withChat: false, channelID: "c1")
        #expect(sent.value.method == "PATCH")
        #expect(sent.value.path == "/api/live-streams/s1")
        let fields = try sent.value.fields()
        #expect(fields["allowChat"] == nil)
        #expect(fields["slowModeSeconds"] == nil)
    }

    @Test func aStreamTheAppCannotReadDoesNotHideTheOthers() async throws {
        let sent = LockedBox(Sent())
        let list = try await service(
            #"{"success":true,"result":{"data":[{"id":"x","status":"archived"},\#(stream)]}}"#, sent: sent
        ).liveStreams(channelID: "c1")
        #expect(list.map(\.id) == ["s1"])
        #expect(sent.value.query?.contains("channelId=c1") == true)
    }

    @Test func theEncodersSettingsComeWithoutTheAppsProtocol() async throws {
        let sent = LockedBox(Sent())
        let answer = """
            {"success":true,"result":{"ingest":{"protocol":"rtmp","url":"rtmp://live.example.test/live","streamKey":"k-1"}}}
            """
        let ingest = try #require(try await service(answer, sent: sent).encoderIngest(streamID: "s1", channelID: "c1"))
        #expect(sent.value.path == "/api/live-streams/s1/ingest")
        #expect(sent.value.query == nil)
        #expect(ingest.url == "rtmp://live.example.test/live")
        #expect(ingest.streamKey.reveal() == "k-1")
        #expect(!"\(ingest)".contains("k-1"))

        _ = try await service(answer, sent: sent).startLiveStream(id: "s1", channelID: "c1")
        #expect(sent.value.method == "POST")
        #expect(sent.value.path == "/api/live-streams/s1/start")
    }

    @Test func theStateSaysHowTheStreamIsDoing() async throws {
        let state = try await service(
            """
            {"success":true,"result":{"status":"live","receiving":true,"vodUrl":null,"startedAt":"2026-12-22T10:00:00.000Z",
            "viewers":12,"chat":{"enabled":true,"canPost":true},"pollAfterMs":8000}}
            """
        ).liveState(streamID: "s1", channelID: "c1")
        #expect(state.status == .live)
        #expect(state.isReceiving)
        #expect(state.recordingURL == nil)
        #expect(state.viewers == 12)
        #expect(state.hasChat && state.canPost)
        #expect(state.pollAfter == 8)

        let bare = try await service(#"{"success":true,"result":{"status":"ended"}}"#)
            .liveState(streamID: "s1", channelID: "c1")
        #expect(bare == StudioLiveState(status: .ended))
    }

    @Test func chatIsReadAndWritten() async throws {
        let message = #"{"id":"m1","authorName":"Omar","text":"Salam","offsetMs":1000}"#
        let page = try await service(#"{"success":true,"result":{"messages":[\#(message)],"hasMore":true}}"#)
            .liveChat(streamID: "s1", channelID: "c1")
        #expect(page.messages.map(\.text) == ["Salam"])
        #expect(page.hasOlder)

        let sent = LockedBox(Sent())
        let own = try await service(#"{"success":true,"result":{"message":\#(message)}}"#, sent: sent)
            .sendLiveChat(" Salam ", streamID: "s1", channelID: "c1")
        #expect(own.id == "m1")
        #expect(try sent.value.fields()["text"] as? String == "Salam")
    }

    @Test func deletingAndUnsafeIdentifiers() async throws {
        let sent = LockedBox(Sent())
        try await service("{}", sent: sent).deleteLiveStream(id: "s1", channelID: "c1")
        #expect(sent.value.method == "DELETE")
        await #expect(throws: (any Error).self) {
            try await service("{}").deleteLiveStream(id: "../videos/1", channelID: "c1")
        }
    }

    @Test func refusalsKeepTheirReason() async throws {
        for (status, code) in [
            (402, Refusal.liveHoursUsed), (403, Refusal.liveConcurrentLimit), (403, Refusal.liveStreamRemoved),
        ] {
            await #expect(throws: CoreError.refused(Refusal(code: code))) {
                try await service(#"{"error":"\#(code)"}"#, status: status).startLiveStream(id: "s1", channelID: "c1")
            }
        }
    }

    @Test func creatorAccessSaysWhyNotLive() throws {
        func read(_ live: String) throws -> CreatorAccess.LiveRefusal? {
            try JSONDecoder().decode(
                CreatorAccess.self, from: Data(#"{"canUpload":true,"canCreateChannel":true\#(live)}"#.utf8)
            ).liveRefusal
        }
        #expect(try read(#","live":{"allowed":false,"reason":"hours_used"}"#) == .hoursUsed)
        #expect(try read(#","live":{"allowed":false,"reason":"pending_deletion"}"#) == .pendingDeletion)
        #expect(try read(#","live":{"allowed":true,"reason":null}"#) == nil)
        #expect(try read(#","live":{"allowed":false,"reason":"something_new"}"#) == nil)
        #expect(try read("") == nil)
    }
}
