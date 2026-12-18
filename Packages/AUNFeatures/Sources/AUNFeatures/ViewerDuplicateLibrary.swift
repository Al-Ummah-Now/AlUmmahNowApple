import AUNCoreBridge
import AUNDesign
import SwiftUI

struct ViewerDuplicateLibrary: View {
    @Environment(\.l10n) private var l10n
    let service: any DuplicateServicing
    let collections: [DuplicateLibraryCollection]
    let onFeatureOff: () async -> Void

    var body: some View {
        List(collections) { collection in
            NavigationLink {
                DuplicatesView(
                    model: DuplicatesModel(
                        service: service, collection: collection.id, onFeatureOff: onFeatureOff),
                    inWindow: true)
            } label: {
                HStack(spacing: 14) {
                    Image(systemName: collection.id == .watchLater ? "clock" : "list.and.film")
                        .font(.title2).padding(12)
                        .background(Fanous.surfaceRaised, in: RoundedRectangle(cornerRadius: 10))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(collection.title?.value(for: l10n.language, fallback: "") ?? l10n("duplicates.watchLater"))
                        Text(l10n("duplicates.removeEntries")).font(.subheadline).foregroundStyle(Fanous.textMuted)
                    }
                }
            }
            #if os(tvOS)
                .buttonStyle(TVRowButtonStyle())
            #endif
            .accessibilityIdentifier(collection.id == .watchLater ? "duplicates-watch-later" : "duplicates-personal")
        }
        .fanousPage()
        .navigationTitle(l10n("viewer.managePlaylists"))
        #if os(iOS) || os(macOS)
            .fanousHeaderBar()
        #endif
        .environment(\.layoutDirection, l10n.language.isRTL ? .rightToLeft : .leftToRight)
    }
}
