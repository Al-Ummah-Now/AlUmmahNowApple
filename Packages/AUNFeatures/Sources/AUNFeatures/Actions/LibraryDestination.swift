import AUNCoreBridge
import AUNDesign
import SwiftUI

/// A screen inside the library.
enum LibraryRoute: Hashable {
    case history, watchLater, playlists, liked, subscriptions
    case playlist(ViewerPlaylist)

    var control: ViewerControl {
        switch self {
        case .history: .history
        case .watchLater, .playlists, .playlist: .save
        case .liked: .like
        case .subscriptions: .subscribe
        }
    }

    /// A playlist places the notice itself, above its Save bar.
    var showsOwnNotice: Bool {
        if case .playlist = self { true } else { false }
    }
}

#if os(iOS) || os(macOS)
    struct LibraryDestination<Content: View>: View {
        @Environment(\.dismiss) private var dismiss
        let actions: ViewerActions
        let control: ViewerControl
        @ViewBuilder let content: () -> Content

        var body: some View {
            content()
                .onChange(of: actions.isHidden(control)) { _, hidden in
                    if hidden { dismiss() }
                }
                .onAppear {
                    if actions.isHidden(control) { dismiss() }
                }
        }
    }

    /// The library's pages (`LibraryRoute`), registered on the navigation stack that holds the library, so a page can
    /// open with the list under it in one step.
    struct LibraryDestinations: ViewModifier {
        let actions: ViewerActions
        let openVideo: (String) -> Void

        func body(content: Content) -> some View {
            content.navigationDestination(for: LibraryRoute.self) { route in
                LibraryDestination(actions: actions, control: route.control) {
                    screen(route)
                }
                .scrollContentBackground(.hidden)
                .fanousPage()
                #if os(iOS)
                    .navigationBarTitleDisplayMode(.inline)
                    .fanousHeaderBar()
                #endif
                .overlay(alignment: .bottom) { if !route.showsOwnNotice { ViewerActionToast(actions: actions) } }
            }
        }

        @ViewBuilder private func screen(_ route: LibraryRoute) -> some View {
            switch route {
            case .history: HistoryScreen(actions: actions, openVideo: openVideo)
            case .watchLater:
                VideoListScreen(
                    titleKey: "duplicates.watchLater", emptyKey: "viewer.library.watchLaterEmpty", identifier: "watch-later",
                    control: .save, actions: actions, openVideo: openVideo,
                    page: { try await actions.library.watchLater(cursor: $0) },
                    remove: { try await actions.library.setWatchLater(false, videoID: $0.id) })
            case .liked:
                VideoListScreen(
                    titleKey: "viewer.library.liked", emptyKey: "viewer.library.likedEmpty", identifier: "liked",
                    control: .like, actions: actions, openVideo: openVideo,
                    page: { try await actions.library.liked(cursor: $0) },
                    remove: { try await actions.engagement.setLiked(false, videoID: $0.id) })
            case .playlists: PlaylistsScreen(actions: actions)
            case .playlist(let playlist): PlaylistScreen(playlist: playlist, actions: actions, openVideo: openVideo)
            case .subscriptions: SubscriptionsScreen(actions: actions)
            }
        }
    }

    extension View {
        /// The words or icon of a button on a library page's bar: the site header on iPhone and iPad.
        func libraryBarLabel(icon: Bool = true) -> some View {
            #if os(iOS)
                foregroundStyle(icon ? Fanous.part(\.navIcon) : Fanous.part(\.navText))
            #else
                foregroundStyle(Fanous.textPrimary)
            #endif
        }

        /// Registers the library's pages on this navigation stack.
        func libraryDestinations(actions: ViewerActions, openVideo: @escaping (String) -> Void) -> some View {
            modifier(LibraryDestinations(actions: actions, openVideo: openVideo))
        }
    }
#endif
