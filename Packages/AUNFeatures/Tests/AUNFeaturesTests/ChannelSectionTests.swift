import AUNDesign
import Foundation
import Testing

@testable import AUNCoreBridge
@testable import AUNFeatures

/// The sections of a channel's Home: which are shown, and under which name.
@MainActor
struct ChannelSectionTests {
    private func sections(_ json: String) throws -> [ViewerChannelSection] {
        try JSONDecoder().decode([ViewerChannelSection].self, from: Data(json.utf8))
    }

    private func store() -> ViewerBlockStore {
        ViewerBlockStore(defaults: UserDefaults(suiteName: "sections-\(UUID().uuidString)")!)
    }

    private static let credited = #"""
        {"id":"credited","type":"collaborations","isEmpty":false,"populatedContent":{
          "videos":[{"id":"v","title":"V","channelId":"b","channelName":"B"}],
          "streams":[{"id":"s","title":"S","status":"ended","channelId":"b","channelName":"B"}]}}
        """#

    /// The server says "not empty", and there is nothing in it: no heading, whatever the type.
    @Test(arguments: [
        #"{"id":"s","type":"collaborations","isEmpty":false,"populatedContent":{"videos":[],"streams":[]}}"#,
        #"{"id":"s","type":"collaborations","populatedContent":{}}"#,
        #"{"id":"s","type":"recent_uploads","title":"Latest","isEmpty":false,"populatedContent":{"videos":[]}}"#,
        #"{"id":"s","type":"live_streams","populatedContent":{"streams":[]}}"#,
        #"{"id":"s","type":"channel_spotlight","populatedContent":{"spotlight":{}}}"#,
        #"{"id":"s","type":"recent_uploads","isEmpty":false}"#,
    ])
    func aSectionWithoutItemsIsNotShown(json: String) throws {
        #expect(store().filterSections(try sections("[\(json)]")).isEmpty)
    }

    @Test func sectionsWithItemsStayInTheirOrder() throws {
        let list = try sections(
            """
            [{"id":"videos","type":"recent_uploads","populatedContent":{"videos":[{"id":"v","title":"V"}]}},
             {"id":"none","type":"shorts","populatedContent":{"videos":[]}},
             \(Self.credited),
             {"id":"spotlight","type":"channel_spotlight","populatedContent":{"spotlight":{"trailer":{"id":"t","title":"T"}}}},
             {"id":"posts","type":"community_posts","populatedContent":{"posts":[{"id":"p","content":"Words"}]}}]
            """)
        #expect(store().filterSections(list).map(\.id) == ["videos", "credited", "spotlight", "posts"])
        #expect(store().filterSections(list, hidesPosts: true).map(\.id) == ["videos", "credited", "spotlight"])
    }

    /// Blocking the only channel in it empties the section, and the page falls back to the channel's own shelves.
    @Test func aBlockedChannelTakesTheSectionWithIt() throws {
        let list = try sections("[\(Self.credited)]")
        let store = store()
        #expect(store.filterSections(list).count == 1)
        store.blockChannel(id: "b", name: "B")
        #expect(store.filterSections(list).isEmpty)
    }

    @Test func theSectionHasItsOwnNameInBothLanguages() throws {
        // Without a title, and with the one the server keeps for the type
        for title in ["null", #""collaborations section""#, #""  ""#] {
            let section = try #require(try sections(#"[{"id":"s","type":"collaborations","title":\#(title)}]"#).first)
            #expect(section.heading(L10n(.en), fallback: "Page") == "Collaborations")
            #expect(section.heading(L10n(.ar), fallback: "Page") == "التعاونات")
        }
        let named = try #require(try sections(#"[{"id":"s","type":"collaborations","title":"With friends"}]"#).first)
        #expect(named.heading(L10n(.en), fallback: "Page") == "With friends")
    }
}
