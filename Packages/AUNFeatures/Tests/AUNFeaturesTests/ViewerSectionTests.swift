import Testing

@testable import AUNFeatures

@Suite struct ViewerSectionTests {
    @Test func thePhoneBarHasFiveButtonsAndTheMenuStartsWithHomeShortsExplore() {
        #expect(ViewerSection.phoneBar.map(\.id) == ["home", "shorts", "subscriptions", "you", "more"])
        #expect(ViewerSection.menu.map(\.id) == ["home", "shorts", "explore", "search", "more"])
    }

    @Test func anExplorePageOpensExploreWithMoreMarkedOnAPhone() {
        let phone = ViewerSection.place("explore", inPhoneBar: true)
        #expect(phone.section == "more")
        #expect(phone.page == .explore)
        let menu = ViewerSection.place("explore", inPhoneBar: false)
        #expect(menu.section == "explore")
        #expect(menu.page == nil)
    }

    /// Resizing a window, turning a phone or an old name never leads to an empty screen.
    @Test(arguments: ["home", "shorts", "explore", "search", "subscriptions", "you", "more", "library", "gone"])
    func everyPlaceIsInBothLayouts(_ id: String) {
        for inPhoneBar in [true, false] {
            let place = ViewerSection.place(id, inPhoneBar: inPhoneBar)
            let sections = inPhoneBar ? ViewerSection.phoneBar : ViewerSection.menu
            #expect(sections.contains { $0.id == place.section })
            #expect(place.page != nil || place.section == id || ["library", "gone"].contains(id))
        }
    }
}
