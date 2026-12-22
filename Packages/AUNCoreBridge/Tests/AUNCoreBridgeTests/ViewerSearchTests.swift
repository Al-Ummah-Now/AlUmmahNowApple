import Foundation
import Testing

@testable import AUNCoreBridge

struct ViewerSearchTests {
    @Test func preservesArabicAndOpaqueCursor() {
        var query = ViewerSearchQuery(text: "  مرئيات  ")
        query.type = "video"
        query.format = "short"
        query.cursor = "+/=&"
        #expect(
            Dictionary(uniqueKeysWithValues: query.parameters.map { ($0.name, $0.value ?? "") }) == [
                "q": "مرئيات", "type": "video", "format": "short", "cursor": "+/=&",
            ])
    }

    @Test func decodesChannelMetadataAlongsidePlaylist() throws {
        let json = """
            {"results":[{"type":"playlist","id":"p","playlist":{"name":"Collection","titleLocalized":{"ar":"مجموعة"}},
            "channel":{"id":"c","name":"Channel"}}],"nextCursor":null}
            """
        let page = try JSONDecoder().decode(ViewerSearchPage.self, from: Data(json.utf8))
        #expect(page.results.first?.playlist?.titleLocalized?.ar == "مجموعة")
        #expect(page.results.first?.channel?.name == "Channel")
    }

    /// Cards take the publish date, else the upload; a bad or missing date never drops the video, and the server's
    /// start of 1970 is no date. The plain decoder is the one the subscriptions feed uses.
    @Test func cardsCarryThePublishDateFirst() throws {
        let json = """
            {"data":[{"id":"a","title":"A","publishedAt":"2026-12-01T10:00:00Z","dateCreated":"2026-12-10T10:00:00.000Z"},
            {"id":"b","title":"B","dateCreated":"2026-12-10T10:00:00.000Z"},{"id":"c","title":"C","dateCreated":"soon"},
            {"id":"d","title":"D","dateCreated":"1970-01-01T00:00:00.000Z"},{"id":"e","title":"E","publishedAt":null}],
            "cursor":null}
            """
        let page = try JSONDecoder().decode(SubscriptionFeedPage.self, from: Data(json.utf8))
        let dates = page.data.map { $0.card.publishedDate }
        #expect(dates[0] == (try Date("2026-12-01T10:00:00Z", strategy: .iso8601)))
        #expect(dates[1] == (try Date("2026-12-10T10:00:00Z", strategy: .iso8601)))
        #expect(dates[2...].allSatisfy { $0 == nil })
    }
}
