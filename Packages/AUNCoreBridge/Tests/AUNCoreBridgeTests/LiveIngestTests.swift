import Foundation
import Testing

@testable import AUNCoreBridge

/// The API's side of going live from this device, against a fake HTTP server.
struct LiveIngestTests {
    private func service(_ body: String, sent: LockedBox<URLRequest?>? = nil) -> NativeStudioService {
        NativeStudioService(
            baseURL: URL(string: "https://videos.api.qa.alummahnow.net")!,
            accounts: FixtureAccountService(signedIn: [FixtureAccountService.creator]),
            session: StubURLProtocol.session { request in
                sent?.value = request
                return (200, ["Content-Type": "application/json"], Data(body.utf8))
            })
    }

    private func answer(_ transport: String) -> String {
        """
        {"success":true,"result":{"ingest":{"protocol":"\(transport)","url":"https://live.example.test/ingest/s-1",
        "streamKey":"1.secret","ffmpegExample":"ffmpeg https://live.example.test/ingest/s-1/1.secret/"},"state":{}}}
        """
    }

    @Test func settingsAreAskedForWithTheAppsProtocol() async throws {
        let sent = LockedBox<URLRequest?>(nil)
        let ingest = try #require(
            try await service(answer("https-hls"), sent: sent).liveIngest(streamID: "s1", channelID: "c1"))
        #expect(sent.value?.url?.path() == "/api/live-streams/s1/ingest")
        #expect(sent.value?.url?.query() == "protocol=https-hls")
        #expect(sent.value?.value(forHTTPHeaderField: "channelId") == "c1")
        #expect(ingest.folder?.absoluteString == "https://live.example.test/ingest/s-1/1.secret/")
        #expect(!"\(ingest)".contains("secret"))
    }

    @Test func anotherProtocolHasNoFolderToSendTo() async throws {
        let ingest = try #require(try await service(answer("rtmp")).liveIngest(streamID: "s1", channelID: nil))
        #expect(ingest.transport == "rtmp")
        #expect(ingest.folder == nil)
    }

    @Test func aFinishedStreamHasNoSettings() async throws {
        let ingest = try await service(#"{"success":true,"result":{"ingest":null,"state":{}}}"#)
            .liveIngest(streamID: "s1", channelID: nil)
        #expect(ingest == nil)
    }

    @Test func endingPostsToTheStream() async throws {
        let sent = LockedBox<URLRequest?>(nil)
        try await service("{}", sent: sent).endLiveStream(streamID: "s1", channelID: nil)
        #expect(sent.value?.httpMethod == "POST")
        #expect(sent.value?.url?.path() == "/api/live-streams/s1/end")
    }
}
