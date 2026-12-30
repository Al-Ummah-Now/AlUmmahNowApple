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
    #else
        private var macTitle: some ToolbarContent {
            ToolbarItem(placement: .navigation) { FanousHeaderTitle(title).id(title) }
        }

        private func macHistory(_ actions: StudioNavigationActions) -> some ToolbarContent {
            ToolbarItemGroup(placement: .navigation) {
                navigationButtons(actions).buttonStyle(.plain)
            }
        }
    #endif

    @ViewBuilder private func navigationButtons(_ actions: StudioNavigationActions) -> some View {
        Button(action: actions.goBack) {
            HistoryGlyph(systemImage: "chevron.backward", label: l10n("studio.nav.back"))
        }
        .disabled(!actions.canGoBack)
        .help(l10n("studio.nav.back.help"))
        .accessibilityLabel(l10n("studio.nav.back"))
        .accessibilityIdentifier("studio-nav-back")
        .keyboardShortcut("[", modifiers: .command)

        Button(action: actions.goForward) {
            HistoryGlyph(systemImage: "chevron.forward", label: l10n("studio.nav.forward"))
        }
        .disabled(!actions.canGoForward)
        .help(l10n("studio.nav.forward.help"))
        .accessibilityLabel(l10n("studio.nav.forward"))
        .accessibilityIdentifier("studio-nav-forward")
        .keyboardShortcut("]", modifiers: .command)
    }

    var body: some ToolbarContent {
        if session.phase == .signedIn {
            ToolbarItem(placement: .primaryAction) {
                StudioNotificationBell(session: session).id(session.account?.id)
            }
        }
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
                // No glass behind Back/Forward: the system's follows the window, so in light mode it was a white
                // capsule on the dark header with the arrows white on white. Plain buttons in the header's icon colour,
                // as the sidebar button.
                if #available(macOS 26, *) {
                    macHistory(navigation).sharedBackgroundVisibility(.hidden)
                } else {
                    macHistory(navigation)
                }
            }
            // The title is text on the header, not a control: no glass capsule behind it on macOS 26.
            if #available(macOS 26, *) {
                macTitle.sharedBackgroundVisibility(.hidden)
            } else {
                macTitle
            }
        #endif
    }
}

extension View {
    /// The web header on the bar (opaque), so content never shows through the bar's controls as it scrolls. `large`
    /// is the large leading title; iPad's tab roots turn it off, their tabs taking the middle of the bar instead.
    func studioNavigationBar(large: Bool = true) -> some View {
        #if os(iOS)
            modifier(SolidNavigationBar(large: large))
        #else
            self
        #endif
    }
}

#if os(iOS)
    private struct SolidNavigationBar: ViewModifier {
        let large: Bool

        func body(content: Content) -> some View {
            // Every Studio screen, pushed ones included, uses the same large leading title (a pushed screen left on the
            // automatic mode drew no visible title on the iOS 26 header). A large title leaves no room for a middle item.
            let solid = content.toolbarTitleDisplayMode(large ? .inlineLarge : .inline).fanousHeaderBar()
            if #available(iOS 26, *) {
                // Hard edges: scrolled text never shows through the header or the glass tab bar.
                solid.scrollEdgeEffectStyle(.hard, for: [.top, .bottom])
            } else {
                solid
            }
        }
    }
#endif

/// A Back or Forward arrow. On the Mac it is drawn in the header's icon colour with no glass behind it (dimmed while
/// there is nowhere to go); iOS keeps the system's bar button look.
private struct HistoryGlyph: View {
    @Environment(\.fanous) private var theme
    @Environment(\.isEnabled) private var isEnabled
    let systemImage: String
    let label: String

    var body: some View {
        #if os(macOS)
            Image(systemName: systemImage)
                .foregroundStyle(Color(theme.parts.navIcon))
                .opacity(isEnabled ? 1 : 0.4)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        #else
            Label(label, systemImage: systemImage).labelStyle(.iconOnly)
        #endif
    }
}
