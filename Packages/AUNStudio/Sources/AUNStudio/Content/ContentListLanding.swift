import AUNDesign
import SwiftUI

/// The content list's review-frame landing (`-AUNScrollTo <video id>`): the iPhone frame starts at a card instead of
/// the top of the list, so its last card ends whole above the tab bar (UITests/Shared/FrameEdges.swift). Nothing
/// changes unless a scroll target is requested.
struct ContentListRoom: View {
    let ids: [String]

    var body: some View {
        // Room after the last card, so a card near the end can still land at the top; a row of its own, not a card.
        ScrollTargetRoom(among: ids)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets())
    }
}

extension View {
    /// Scrolls this list to the requested video's card once the list has it.
    func landsOnRequestedVideo(ids: [String], ready: Bool) -> some View {
        ScrollViewReader { proxy in
            scrollsToRequestedSection(proxy, among: ids, ready: ready)
        }
    }
}
