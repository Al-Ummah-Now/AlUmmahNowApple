import AUNCoreBridge
import AUNDesign
import Foundation
import Testing

@testable import AUNFeatures

struct ViewerSearchNothingFoundTests {
    /// A search service with an Explore page, or one that fails.
    private struct Explore: ViewerExploring {
        var page: ViewerExplorePage?

        func explore(language: String?) async throws -> ViewerExplorePage {
            guard let page else { throw CoreError.offline }
            return page
        }
        func trending(language: String?) async throws -> ViewerExplorePage.Rail { throw CoreError.offline }
        func search(_ query: ViewerSearchQuery) async throws -> ViewerSearchPage { throw CoreError.offline }
        func suggestions(for text: String) async throws -> [ViewerSuggestion] { [] }
    }

    private struct SearchOnly: ViewerSearching {
        func search(_ query: ViewerSearchQuery) async throws -> ViewerSearchPage { throw CoreError.offline }
        func suggestions(for text: String) async throws -> [ViewerSuggestion] { [] }
    }

    @Test func offersUpToSixChannelsAndEightTopicsInExploresOrder() async throws {
        let json: [String: Any] = [
            "seasonal": [],
            "newChannels": (1...12).map { ["id": "c\($0)", "name": "Channel \($0)"] },
            "categories": (1...12).map { ["value": "t\($0)", "label": ["en": "Topic \($0)"], "count": $0] },
        ]
        let page = try JSONDecoder().decode(ViewerExplorePage.self, from: JSONSerialization.data(withJSONObject: json))
        let ideas = try #require(await ViewerSearchIdeas.load(from: Explore(page: page)))
        #expect(ideas.channels.map(\.id) == (1...6).map { "c\($0)" })
        #expect(ideas.topics.map(\.value) == (1...8).map { "t\($0)" })
    }

    @Test func aFailedOrMissingExploreOffersNothing() async {
        #expect(await ViewerSearchIdeas.load(from: Explore(page: nil)) == nil)
        #expect(await ViewerSearchIdeas.load(from: SearchOnly()) == nil)
    }

    @Test func theQueryStaysOnOneLineAndIsCutWhenLong() {
        #expect(ViewerSearchNothingFound.shown("kahf") == "kahf")
        #expect(ViewerSearchNothingFound.shown("a\n b") == "a b")
        let cut = ViewerSearchNothingFound.shown(String(repeating: "ك", count: 90))
        #expect(cut.count == 40 && cut.hasSuffix("…"))
    }

    @Test func theWordsAreTheAgreedOnes() {
        func visible(_ text: String) -> String {
            text.replacingOccurrences(of: "\u{2068}", with: "").replacingOccurrences(of: "\u{2069}", with: "")
        }
        let (en, ar) = (L10n(.en), L10n(.ar))
        #expect(en("viewer.search.empty") == "No results found")
        #expect(ar("viewer.search.empty") == "لم يتم العثور على نتائج")
        #expect(
            visible(en("viewer.search.empty.message", "xyz"))
                == "Nothing matches “xyz”. Check the spelling or try other words.")
        #expect(
            visible(ar("viewer.search.empty.message", "xyz"))
                == "لا شيء يطابق «xyz». تحقق من الإملاء أو جرّب كلمات أخرى.")
        // The query keeps its own direction inside the sentence.
        #expect(ar("viewer.search.empty.message", "xyz").contains("\u{2068}xyz\u{2069}"))
    }
}
