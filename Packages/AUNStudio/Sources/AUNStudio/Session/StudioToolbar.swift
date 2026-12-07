import AUNDesign
import SwiftUI

/// Back/forward navigation state and callbacks wired from `StudioShell` into `StudioToolbar`.
struct StudioNavigationActions {
    let canGoBack: Bool
    let canGoForward: Bool
    let goBack: () -> Void
    let goForward: () -> Void
}

/// The iPhone and iPad header: the screen title at the leading edge in the header's text colour, the identity menu
/// (the only identity control) at the trailing edge, and back/forward buttons on regular-width iPad where the bar has
/// room without crowding the `.inlineLarge` title. iPhone and compact iPad widths omit history buttons so they never
/// squeeze iOS 26 toolbar titles or `MobileEditorView`'s leading import action. The Mac keeps identity at the head of
/// its sidebar and places back/forward beside the section title in `.navigation`.
struct StudioToolbar: ToolbarContent {
    @Environment(\.l10n) private var l10n
    let title: String
    let session: StudioSession
    @Binding var showingAccounts: Bool
    let navigation: StudioNavigationActions?

    #if os(iOS)
        @Environment(\.horizontalSizeClass) private var horizontalSizeClass

        private var showsHistoryButtons: Bool {
            navigation != nil && UIDevice.current.userInterfaceIdiom == .pad && horizontalSizeClass == .regular
        }

        private var identity: some ToolbarContent {
            ToolbarItem(placement: .topBarTrailing) { IdentityMenu(session: session, showingAccounts: $showingAccounts) }
        }
    #endif

    @ViewBuilder private func navigationButtons(_ actions: StudioNavigationActions) -> some View {
        Button(action: actions.goBack) {
            Label(l10n("studio.nav.back"), systemImage: "chevron.backward")
                .labelStyle(.iconOnly)
        }
        .disabled(!actions.canGoBack)
        .help(l10n("studio.nav.back.help"))
        .accessibilityLabel(l10n("studio.nav.back"))
        .accessibilityIdentifier("studio-nav-back")
        .keyboardShortcut("[", modifiers: .command)

        Button(action: actions.goForward) {
            Label(l10n("studio.nav.forward"), systemImage: "chevron.forward")
                .labelStyle(.iconOnly)
        }
        .disabled(!actions.canGoForward)
        .help(l10n("studio.nav.forward.help"))
        .accessibilityLabel(l10n("studio.nav.forward"))
        .accessibilityIdentifier("studio-nav-forward")
        .keyboardShortcut("]", modifiers: .command)
    }

    var body: some ToolbarContent {
        #if os(iOS)
            // The title is the bar's own (large, leading, in navText via FanousHeaderText); a custom leading item was
            // squeezed into a "…" bubble by the iOS 26 toolbar. Regular-width iPad places Back/Forward in the trailing
            // bar beside the identity menu; iPhone and compact widths keep the bar free for the title and tab bar.
            if showsHistoryButtons, let navigation {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    navigationButtons(navigation)
                }
            }
            if #available(iOS 26, *) {
                identity.sharedBackgroundVisibility(.hidden)
            } else {
                identity
            }
        #else
            if let navigation {
                ToolbarItemGroup(placement: .navigation) {
                    navigationButtons(navigation)
                }
            }
            ToolbarItem(placement: .navigation) { FanousHeaderTitle(title) }
        #endif
    }
}

extension View {
    /// The web header on the bar (opaque), so content never shows through the bar's controls as it scrolls.
    func studioNavigationBar() -> some View {
        #if os(iOS)
            modifier(SolidNavigationBar())
        #else
            self
        #endif
    }
}

#if os(iOS)
    private struct SolidNavigationBar: ViewModifier {
        func body(content: Content) -> some View {
            // Every Studio screen, pushed ones included, uses the same large leading title (a pushed screen left on the
            // automatic mode drew no visible title on the iOS 26 header).
            let solid = content.toolbarTitleDisplayMode(.inlineLarge).fanousHeaderBar()
            if #available(iOS 26, *) {
                // Hard edges: scrolled text never shows through the header or the glass tab bar.
                solid.scrollEdgeEffectStyle(.hard, for: [.top, .bottom])
            } else {
                solid
            }
        }
    }
#endif
