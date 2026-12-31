import Foundation
import Testing

@testable import AUNCoreBridge

private let base = URL(string: "https://api.test")!

@Suite struct ShortsServiceTests {
    private func page(_ body: String) async throws -> ShortsPage {
        let session = StubURLProtocol.session { _ in (200, [:], Data(body.utf8)) }
        return try await NativeCatalogService(baseURL: base, session: session).shorts(after: nil, limit: 12)
    }

    @Test func readsEveryFieldOfAShort() async throws {
        let page = try await page(
            """
            {"items":[
              {"id":"s1","format":"short","title":"One","titleLocalized":{"en":"One","ar":"واحد"},"views":1300,
               "channelId":"c1","channelName":"Chan","channelNameLocalized":{"ar":"قناة"},"channelHandle":"chan",
               "channelAvatarUrl":"https://cdn.test/a.jpg","madeForKids":true,"width":1080,"height":1920,
               "durationSeconds":58,"poster":"https://cdn.test/s1.jpg?sig=1","mp4":null,"hls":null,
               "expiresAt":"2026-12-31T12:00:00.000Z","watchUrl":"https://x.test/shorts/s1"},
              {"id":"s2","title":"Two","poster":null,"expiresAt":"2026-12-31T11:00:00.000Z"}],
             "next":"s2"}
            """)
        let first = try #require(page.items.first)
        #expect(first.displayTitle(.ar) == "واحد")
        #expect(first.displayChannelName(.ar) == "قناة")
        #expect(first.views == 1300)
        #expect(first.isShort)
        #expect(first.madeForKids)
        #expect(first.thumbnailURL?.query == "sig=1")
        #expect(first.durationSeconds == 58)
        #expect(page.items[1].thumbnailURL == nil)
        #expect(page.next == "s2")
        // The first picture to expire decides when the row is read again.
        #expect(page.expiresAt == ISO8601DateFormatter().date(from: "2026-12-31T11:00:00Z"))
    }

    /// Production may still run the server from before this change.
    @Test func anOlderServersAnswerStillFillsTheRow() async throws {
        let page = try await page(
            #"{"items":[{"id":"s1","title":"One","channelName":"Chan","poster":"https://cdn.test/1.jpg"},{"title":"No id"}],"next":null}"#
        )
        #expect(page.items.map(\.id) == ["s1"])
        #expect(page.items[0].views == 0)
        #expect(page.next == nil)
        #expect(page.expiresAt == nil)
    }

    @Test func asksForTwelveAndGoesOnAfterAShort() async throws {
        let session = StubURLProtocol.session { request in
            let query = request.url?.query ?? ""
            guard request.url?.path == "/api/v1/shorts", query == "limit=12" || query == "limit=20&after=s9" else {
                return (400, [:], Data())
            }
            return (200, [:], Data(#"{"items":[],"next":null}"#.utf8))
        }
        let service = NativeCatalogService(baseURL: base, session: session)
        _ = try await service.shorts(after: nil, limit: 12)
        _ = try await service.shorts(after: "s9", limit: 20)
    }

    @Test func anUnavailableServerIsAnError() async {
        let session = StubURLProtocol.session { _ in (503, [:], Data(#"{"error":"shorts_unavailable"}"#.utf8)) }
        await #expect(throws: CoreError.self) {
            _ = try await NativeCatalogService(baseURL: base, session: session).shorts(after: nil, limit: 12)
        }
    }
}
