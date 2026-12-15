import Foundation
import Testing

@testable import AUNCoreBridge

/// The Videos filters' API shapes (AlUmmahNow docs/studio/VIDEO-FILTERS.md §4).
struct ContentFiltersBridgeTests {
    @Test func theSummaryReadsNeedsAttentionAndDuplicatesWhenTheServerHasThem() {
        let newer = ContentSummary(raw: [
            "all": 10, "published": 9, "drafts": 1, "needs_attention": 4, "duplicates": 2, "later": 3,
        ])
        #expect(newer.counts == [.published: 9, .drafts: 1])
        #expect(newer.all == 10)
        #expect(newer.needsAttention == 4)
        #expect(newer.duplicates == 2)
        let older = ContentSummary(raw: ["published": 9])
        #expect(older.all == nil)
        #expect(older.needsAttention == nil)
        #expect(older.duplicates == nil)
    }

    @Test func aRowReadsItsReasonsAndSkipsUnknownOnes() throws {
        let json = #"""
            {"id":"v1","title":"T","studioStatus":"published","attention":["caption_failed","from_the_future","duplicate"],
             "duplicateGroupId":"g1","captionTitleReady":true}
            """#
        let video = try JSONDecoder().decode(StudioVideo.self, from: Data(json.utf8))
        #expect(video.attention == [.captionFailed, .duplicate])
        #expect(video.duplicateGroupID == "g1")
        #expect(video.captionTitleReady)
        let plain = try JSONDecoder().decode(StudioVideo.self, from: Data(#"{"id":"v2"}"#.utf8))
        #expect(plain.attention.isEmpty)
        #expect(plain.duplicateGroupID == nil)
    }

    @Test func theTwoViewsAreStatusValues() {
        #expect(ContentQuery(needsAttention: true).statusValue == "needs_attention")
        #expect(ContentQuery(allStatuses: true).statusValue == "all")
        #expect(ContentQuery(status: .failed).statusValue == "failed")
    }
}
