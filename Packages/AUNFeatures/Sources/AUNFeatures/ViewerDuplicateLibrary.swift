#if os(iOS) || os(macOS)
    import AUNCoreBridge
    import AUNDesign
    import SwiftUI

    struct ViewerDuplicateLibrary: View {
        @Environment(\.dismiss) private var dismiss
        @Environment(\.l10n) private var l10n
        let service: any DuplicateServicing
        let collections: [DuplicateLibraryCollection]
        let onFeatureOff: () async -> Void

        var body: some View {
            NavigationStack {
                List(collections) { collection in
                    NavigationLink {
                        DuplicatesView(
                            model: DuplicatesModel(
                                service: service, collection: collection.id, onFeatureOff: onFeatureOff))
                    } label: {
                        VStack(alignment: .leading) {
                            Text(collection.title?.value(for: l10n.language, fallback: "") ?? l10n("duplicates.watchLater"))
                            Text(l10n("duplicates.removeEntries")).font(.subheadline)
                        }
                    }
                    .accessibilityIdentifier(collection.id == .watchLater ? "duplicates-watch-later" : "duplicates-personal")
                }
                .scrollContentBackground(.hidden)
                .fanousPage()
                .navigationTitle(l10n("duplicates.library"))
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(l10n("duplicates.close")) { dismiss() }
                    }
                }
            }
            .environment(\.layoutDirection, l10n.language.isRTL ? .rightToLeft : .leftToRight)
        }
    }
#endif
