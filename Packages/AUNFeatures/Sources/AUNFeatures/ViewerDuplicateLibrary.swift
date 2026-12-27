import AUNCoreBridge
import AUNDesign
import SwiftUI

struct ViewerDuplicateLibrary: View {
    @Environment(\.l10n) private var l10n
    let service: any DuplicateServicing
    let collections: [DuplicateLibraryCollection]
    let onFeatureOff: () async -> Void

    /// On Apple TV the raised surface is the focused row's, on which the tile would not show.
    private var tile: some ShapeStyle {
        #if os(tvOS)
            Fanous.surface
        #else
            Fanous.surfaceRaised
        #endif
    }

    var body: some View {
        List {
            #if os(tvOS)
                TVPageTitle(l10n("viewer.managePlaylists"))
            #endif
            ForEach(collections) { collection in
                NavigationLink {
                    DuplicatesView(
                        model: DuplicatesModel(
                            service: service, collection: collection.id, onFeatureOff: onFeatureOff),
                        inWindow: true)
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: collection.id == .watchLater ? "clock" : "list.and.film")
                            .font(.title2).padding(12)
                            .background(tile, in: RoundedRectangle(cornerRadius: 10))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(collection.title?.value(for: l10n.language, fallback: "") ?? l10n("duplicates.watchLater"))
                            Text(l10n("duplicates.removeEntries")).font(.subheadline).foregroundStyle(Fanous.textMuted)
                        }
                    }
                }
                .fanousRows()
                .accessibilityIdentifier(collection.id == .watchLater ? "duplicates-watch-later" : "duplicates-personal")
            }
        }
        .fanousListPage()
        .barTitle(l10n("viewer.managePlaylists"))
        #if os(iOS) || os(macOS)
            .fanousHeaderBar()
        #endif
        .environment(\.layoutDirection, l10n.language.isRTL ? .rightToLeft : .leftToRight)
    }
}
