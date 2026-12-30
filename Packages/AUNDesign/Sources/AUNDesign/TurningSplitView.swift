import SwiftUI

/// The sidebar and the page beside it. On the Mac they change sides as soon as another language is picked: AppKit keeps an
/// open split view and its header as they are, until the sidebar is away for a moment. What is open on the page stays.
public struct TurningSplitView<Sidebar: View, Detail: View>: View {
    @Environment(\.l10n) private var l10n
    @State private var columns = NavigationSplitViewVisibility.automatic
    private let sidebar: Sidebar
    private let detail: Detail

    public init(@ViewBuilder sidebar: () -> Sidebar, @ViewBuilder detail: () -> Detail) {
        self.sidebar = sidebar()
        self.detail = detail()
    }

    public var body: some View {
        #if os(macOS)
            NavigationSplitView(columnVisibility: $columns) {
                sidebar
            } detail: {
                detail
            }
            .onChange(of: l10n.language.isRTL) { Task { await turn() } }
        #else
            NavigationSplitView {
                sidebar
            } detail: {
                detail
            }
        #endif
    }

    #if os(macOS)
        private func turn() async {
            let shown = columns
            var atOnce = Transaction()
            atOnce.disablesAnimations = true
            try? await Task.sleep(for: .milliseconds(50))
            withTransaction(atOnce) { columns = .detailOnly }
            try? await Task.sleep(for: .milliseconds(100))
            withTransaction(atOnce) { columns = shown }
            try? await Task.sleep(for: .milliseconds(100))
            await AppKitLayoutDirection.layOutToolbars()
        }
    #endif
}
