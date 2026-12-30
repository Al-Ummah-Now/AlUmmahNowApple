#if os(macOS)
    import AppKit
    import SwiftUI
    import Testing

    @testable import AUNDesign

    /// A sheet's page follows its content until the screen has no more room. Nothing is shown.
    @MainActor struct MacSheetHeightTests {
        private func height(content: CGFloat) -> CGFloat {
            let page = HeightLimit(most: 400) { ScrollView { Color.clear.frame(height: content) } }.frame(width: 420)
            return NSHostingView(rootView: page).fittingSize.height
        }

        @Test func aShortPageHasItsOwnHeight() { #expect(height(content: 150) == 150) }

        @Test func aLongPageStopsAtTheRoomThereIs() { #expect(height(content: 900) == 400) }
    }
#endif
