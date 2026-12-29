#if os(iOS) || os(macOS)
    import AUNCoreBridge
    import AUNDesign
    import SwiftUI

    /// The bell in the header. Its list opens over the window (`studioInbox`), not from here: the header is made anew
    /// when a tab or a button comes, which happens in the first seconds after launch, and a list that hung on the bell
    /// closed with it.
    struct StudioNotificationBell: View {
        @Environment(\.scenePhase) private var scenePhase
        @Environment(StudioWindowState.self) private var window
        let session: StudioSession

        var body: some View {
            NotificationBellButton(unseenCount: window.badge.unseenCount) { window.inboxOpen = true }
                .task(id: scenePhase) {
                    guard scenePhase == .active, let counts = try? await session.services.notifications.badge(),
                        !Task.isCancelled
                    else { return }
                    window.badge = counts
                }
        }
    }

    extension View {
        /// The bell's list, open over the whole of Studio.
        func studioInbox(session: StudioSession) -> some View { modifier(StudioInbox(session: session)) }
    }

    private struct StudioInbox: ViewModifier {
        @Environment(\.openURL) private var openURL
        @Environment(\.l10n) private var l10n
        @Environment(StudioWindowState.self) private var window
        let session: StudioSession
        /// What to open once the inbox is closed: one sheet cannot open over another that is closing.
        @State private var afterInbox: OpenedNotification.Item?

        func body(content: Content) -> some View {
            content
                .sheet(isPresented: Bindable(window).inboxOpen, onDismiss: openAfterInbox) {
                    NotificationsSheetView(
                        service: session.services.notifications, quietHoursEnabled: session.shows(.quietHours),
                        onOpenItem: { afterInbox = $0 }
                    ) { window.badge = $0 }
                    #if os(macOS)
                        .frame(minWidth: 640, minHeight: 600)
                    #endif
                    .environment(\.layoutDirection, l10n.language.isRTL ? .rightToLeft : .leftToRight)
                }
                // Another account has its own list and count.
                .onChange(of: session.account?.id) { _, _ in (window.inboxOpen, window.badge) = (false, NotificationBadge()) }
        }

        private func openAfterInbox() {
            guard let item = afterInbox else { return }
            afterInbox = nil
            Task { await window.open(item, in: session, language: l10n.language) { openURL($0) } }
        }
    }
#endif
