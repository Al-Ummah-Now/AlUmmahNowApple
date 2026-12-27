#if os(iOS) || os(macOS)
    import AUNCoreBridge
    import AUNDesign
    import SwiftUI

    struct StudioNotificationBell: View {
        @Environment(\.openURL) private var openURL
        @Environment(\.l10n) private var l10n
        @Environment(\.scenePhase) private var scenePhase
        @Environment(StudioWindowState.self) private var window
        let session: StudioSession
        @State private var badge = NotificationBadge()
        @State private var showingInbox = false
        /// What to open once the inbox is closed: one sheet cannot open over another that is closing.
        @State private var afterInbox: OpenedNotification.Item?

        var body: some View {
            NotificationBellButton(unseenCount: badge.unseenCount) { showingInbox = true }
                .task(id: scenePhase) {
                    guard scenePhase == .active, let counts = try? await session.services.notifications.badge(),
                        !Task.isCancelled
                    else { return }
                    badge = counts
                }
                .onChange(of: window.readBadge) { _, counts in if let counts { badge = counts } }
                .onChange(of: showingInbox) { _, isOpen in window.inboxOpen = isOpen }
                .onChange(of: window.inboxOpen) { _, isOpen in if !isOpen { showingInbox = false } }
                .sheet(isPresented: $showingInbox, onDismiss: openAfterInbox) {
                    NotificationsSheetView(
                        service: session.services.notifications, quietHoursEnabled: session.shows(.quietHours),
                        onOpenItem: { afterInbox = $0 }
                    ) { badge = $0 }
                    #if os(macOS)
                        .frame(minWidth: 640, minHeight: 600)
                    #endif
                    .environment(\.layoutDirection, l10n.language.isRTL ? .rightToLeft : .leftToRight)
                }
        }

        private func openAfterInbox() {
            guard let item = afterInbox else { return }
            afterInbox = nil
            Task { await window.open(item, in: session, language: l10n.language) { openURL($0) } }
        }
    }
#endif
