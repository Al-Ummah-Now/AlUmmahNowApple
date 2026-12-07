import Foundation
import Testing

@testable import AUNCoreBridge

struct OfflineDownloadsServiceTests {
    private let base = URL(string: "https://videos.api.qa.alummahnow.net")!

    private struct StaticAuth: AuthSessionProviding {
        let token: String?
        func accessToken() async throws -> String? { token }
    }

    @Test func createDownloadRequiresAuthAndParsesProgressiveMP4() async throws {
        let reply =
            #"{"videoId":"vid_1","r2Rev":"rev_2","media":{"format":"mp4","#
            + #""url":"https://media.qa.alummahnow.net/pub/vid_1/rev_2/video.mp4","#
            + #""contentType":"video/mp4","bytes":123456,"rung":"480p"}}"#
        let session = StubURLProtocol.session { req in
            #expect(req.httpMethod == "POST")
            #expect(req.url?.path() == "/api/v1/videos/vid_1/downloads")
            #expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer tok_e14")
            return (200, [:], Data(reply.utf8))
        }
        let svc = NativeOfflineDownloadsService(baseURL: base, auth: StaticAuth(token: "tok_e14"), session: session)
        let media = try await svc.createDownload(videoId: "vid_1")
        #expect(media.videoId == "vid_1")
        #expect(media.rung == "480p")
        #expect(media.bytes == 123_456)
        #expect(media.url.absoluteString.hasSuffix("/video.mp4"))

        let guest = NativeOfflineDownloadsService(baseURL: base, auth: StaticAuth(token: nil), session: session)
        await #expect(throws: CoreError.signInRequired) {
            _ = try await guest.createDownload(videoId: "vid_1")
        }
    }

    @Test func fetchRevocationsAndSyncAvailabilitySendBearer() async throws {
        let revReply =
            #"{"entries":[{"seq":10,"videoId":"vid_bad"}],"nextCursor":10,"hasMore":false}"#
        let syncReply =
            #"{"results":[{"videoId":"vid_ok","available":true},{"videoId":"vid_gone","available":false,"reason":"unavailable"}]}"#
        let session = StubURLProtocol.session { req in
            #expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer tok_sync")
            switch (req.httpMethod, req.url?.path()) {
            case ("GET", "/api/v1/downloads/revocations"):
                #expect(req.url?.query() == "since=4")
                return (200, [:], Data(revReply.utf8))
            case ("POST", "/api/v1/downloads/sync"):
                return (200, [:], Data(syncReply.utf8))
            default:
                return (404, [:], Data())
            }
        }
        let svc = NativeOfflineDownloadsService(baseURL: base, auth: StaticAuth(token: "tok_sync"), session: session)
        let page = try await svc.fetchRevocations(since: 4)
        #expect(page.cursor == 10)
        #expect(!page.hasMore)
        #expect(page.entries == [DownloadRevocationEntry(seq: 10, videoId: "vid_bad")])

        let decisions = try await svc.syncAvailability(videoIds: ["vid_ok", "vid_gone"])
        #expect(decisions.count == 2)
        #expect(decisions[0].available)
        #expect(!decisions[1].available)
    }

    @Test func fetchAudioStreamCallsVideoAudioEndpoint() async throws {
        let reply =
            #"{"videoId":"vid_2","format":"hls","url":"https://media.qa.alummahnow.net/pub/vid_2/a/orig/index.m3u8","#
            + #""contentType":"application/vnd.apple.mpegurl","trackId":"orig","#
            + #""tracks":[{"id":"orig","language":"ar","label":"Arabic","kind":"original","isDefault":true}]}"#
        let session = StubURLProtocol.session { req in
            #expect(req.httpMethod == "GET")
            #expect(req.url?.path() == "/api/v1/videos/vid_2/audio")
            #expect(req.url?.query() == "trackId=orig")
            #expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer tok_listen")
            return (200, [:], Data(reply.utf8))
        }
        let svc = NativeOfflineDownloadsService(baseURL: base, auth: StaticAuth(token: "tok_listen"), session: session)
        let stream = try await svc.fetchAudioStream(videoId: "vid_2", trackId: "orig")
        #expect(stream.trackId == "orig")
        #expect(stream.tracks.count == 1)
    }
}
