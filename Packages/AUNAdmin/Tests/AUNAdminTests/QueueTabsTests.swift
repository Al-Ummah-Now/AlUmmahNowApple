#if os(macOS)
    import AUNCoreBridge
    import AUNDesign
    import AppKit
    import SwiftUI
    import Testing

    @testable import AUNAdmin

    @MainActor @Suite(.serialized)
    struct QueueTabsTests {
        private struct Shell: View {
            @State private var selection: String?
            let model: QueueModel
            let session: AdminSession

            var body: some View {
                NavigationSplitView {
                    QueueColumn(model: model, selection: $selection, session: session)
                        .navigationSplitViewColumnWidth(min: 280, ideal: 320)
                } detail: {
                    Color.clear
                }
                .fanousTheme(.fallback, dark: true)
            }
        }

        /// The window is never shown.
        private func queue(_ model: QueueModel) -> (NSWindow, NSView) {
            _ = NSApplication.shared
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 900, height: 700), styleMask: [.titled, .resizable],
                backing: .buffered, defer: true)
            let host = NSHostingView(rootView: Shell(model: model, session: AdminSessionTests().session()))
            window.contentView = host
            return (window, host)
        }

        private func settle(_ view: NSView) async throws {
            for _ in 0..<6 {
                view.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(50))
            }
        }

        /// The queue once hung for good when another of its lists was chosen.
        @Test func choosingAnotherListDoesNotHang() async throws {
            // A hang holds the main thread, so nothing on it could report this.
            let finished = DispatchSemaphore(value: 0)
            Thread.detachNewThread {
                if finished.wait(timeout: .now() + 90) == .timedOut {
                    fatalError("The Admin queue hangs when another list is chosen (QueueTabs)")
                }
            }
            defer { finished.signal() }

            let model = QueueModel(service: FixtureReviewService(), senior: false)
            await model.load()
            let (window, view) = queue(model)
            defer { window.contentView = nil }
            try await settle(view)
            for tab in [ReviewTab.history, .recorded, .actionNeeded, .passed, .actionNeeded] {
                model.tab = tab
                try await Task.sleep(for: .milliseconds(100))
            }
            #expect(model.tab == .actionNeeded)
        }
    }
#endif
