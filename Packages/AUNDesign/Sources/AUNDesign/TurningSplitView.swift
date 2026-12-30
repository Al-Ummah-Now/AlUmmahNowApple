import SwiftUI

/// The sidebar and the page beside it. On the Mac they change sides as soon as another language is picked. AppKit keeps
/// room for the sidebar on one side of the page and frees it only when the sidebar goes away while the direction is still
/// the old one; otherwise an empty strip as wide as the sidebar stays. What is open on the page stays open.
public struct TurningSplitView<Sidebar: View, Detail: View>: View {
    private let sidebar: Sidebar
    private let detail: Detail
    #if os(macOS)
        @Environment(\.windowTurns) private var windowTurns
        @Environment(\.layoutDirection) private var direction
        @State private var columns = NavigationSplitViewVisibility.automatic
        /// What the columns were before the sidebar went away for a turn.
        @State private var kept: NavigationSplitViewVisibility?
        /// The direction AppKit started in, while a new split view frees the room kept for that side.
        @State private var first: LayoutDirection?
    #endif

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
            .environment(\.layoutDirection, first ?? direction)
            .onChange(of: windowTurns) { _, turns in setAway(turns) }
            .task { await start() }
        #else
            NavigationSplitView {
                sidebar
            } detail: {
                detail
            }
        #endif
    }

    #if os(macOS)
        private func setAway(_ away: Bool) {
            withTransaction(.atOnce) {
                if away {
                    if kept == nil { kept = columns }
                    columns = .detailOnly
                } else if let before = kept {
                    kept = nil
                    columns = before
                }
            }
        }

        /// A split view made after the language changed, for example by signing in: the header still has the room for the
        /// traffic lights on their old side, and in an app that started right to left the page also has the sidebar's.
        private func start() async {
            guard AppKitLayoutDirection.hasTurned else { return }
            await AppKitLayoutDirection.settle()
            if AppKitLayoutDirection.startedRightToLeft, direction == .leftToRight, !windowTurns {
                AppKitLayoutDirection.isBackAtStart = true
                first = .rightToLeft
                await AppKitLayoutDirection.settle()
                setAway(true)
                await AppKitLayoutDirection.settle()
                AppKitLayoutDirection.isBackAtStart = false
                first = nil
                await AppKitLayoutDirection.settle()
                if !windowTurns { setAway(false) }
                await AppKitLayoutDirection.settle()
            }
            await AppKitLayoutDirection.layOutToolbars()
        }
    #endif
}
