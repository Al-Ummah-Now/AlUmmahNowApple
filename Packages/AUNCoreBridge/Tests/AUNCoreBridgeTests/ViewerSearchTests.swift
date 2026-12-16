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
}
