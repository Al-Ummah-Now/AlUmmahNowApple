import AUNCoreBridge
import Foundation
import Testing

@testable import AUNFeatures

struct ViewerSearchCategoryTests {
    private func offered(_ values: [String]) throws -> [ViewerExplorePage.Category] {
        let json = values.map { ["value": $0, "label": ["en": $0], "count": 1] as [String: Any] }
        return try JSONDecoder().decode([ViewerExplorePage.Category].self, from: JSONSerialization.data(withJSONObject: json))
    }

    @Test func aPickedCategoryStopsFilteringOnceItIsNotOffered() throws {
        var query = ViewerSearchQuery(text: "kahf")
        query.category = "fiqh"
        query.date = "week"
        #expect(query.keeping(try offered(["hadith", "fiqh"])) == query)

        // One category is gone, or all are hidden: only the category goes.
        for left in [["hadith"], []] {
            let kept = query.keeping(try offered(left))
            #expect(kept.category == nil)
            #expect(kept.date == "week")
            #expect(kept.text == "kahf")
        }
    }
}
