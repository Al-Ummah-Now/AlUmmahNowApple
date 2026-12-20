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

        var body: some View {
            NotificationBellButton(unseenCount: badge.unseenCount) { showingInbox = true }
                .task(id: scenePhase) {
                    guard scenePhase == .active, let counts = try? await session.services.notifications.badge(),
                        !Task.isCancelled
                    else { return }
                    badge = counts
                }
                .sheet(isPresented: $showingInbox) {
                    NotificationsSheetView(
                        service: session.services.notifications, quietHoursEnabled: session.shows(.quietHours),
                        onOpenItem: openItem
                    ) { badge = $0 }
                    #if os(macOS)
                        .frame(minWidth: 640, minHeight: 600)
                    #endif
                    .environment(\.layoutDirection, l10n.language.isRTL ? .rightToLeft : .leftToRight)
                }
        }

        private func openItem(_ target: String) {
            let base = session.services.environment.webBaseURL
            guard let url = URL(string: target, relativeTo: base)?.absoluteURL, url.scheme == "https" else { return }
            if case .studio(let link) = AppLink.parse(url), url.host() == base.host() {
                Task { await window.open(link, in: session) }
            } else {
                openURL(url)
            }
        }
    }
#endif
