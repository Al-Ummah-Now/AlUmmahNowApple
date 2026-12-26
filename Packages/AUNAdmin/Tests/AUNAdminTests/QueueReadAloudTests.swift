#if os(macOS)
    import AUNCoreBridge
    import AUNDesign
    import AppKit
    import SwiftUI
    import Testing

    @testable import AUNAdmin

    @MainActor
    struct QueueReadAloudTests {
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
            }
        }

        /// Reads the window as VoiceOver does.
        private func read(_ element: Any, depth: Int = 0) {
            guard depth < 40, let element = element as? any NSAccessibilityProtocol else { return }
            _ = element.accessibilityLabel()
            _ = element.accessibilityValue()
            for child in element.accessibilityChildren() ?? [] { read(child, depth: depth + 1) }
        }

        /// The queue once hung for good when its list was changed while something read the window. The window is never shown.
        @Test func changingTheListWhileTheWindowIsReadDoesNotHang() async throws {
            // A hang holds the main thread, so nothing on it could report this.
            let finished = DispatchSemaphore(value: 0)
            Thread.detachNewThread {
                if finished.wait(timeout: .now() + 90) == .timedOut {
                    fatalError("The Admin queue hangs when its list changes while the window is read (QueueTabs)")
                }
            }
            defer { finished.signal() }

            _ = NSApplication.shared
            let model = QueueModel(service: FixtureReviewService(), senior: false)
            await model.load()
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 900, height: 700), styleMask: [.titled, .resizable],
                backing: .buffered, defer: true)
            let host = NSHostingView(rootView: Shell(model: model, session: AdminSessionTests().session()))
            window.contentView = host
            for _ in 0..<6 {
                host.layoutSubtreeIfNeeded()
                read(window)
                try await Task.sleep(for: .milliseconds(50))
            }
            for tab in [ReviewTab.history, .recorded, .actionNeeded, .passed, .actionNeeded] {
                model.tab = tab
                try await Task.sleep(for: .milliseconds(100))
                read(window)
            }
            #expect(model.tab == .actionNeeded)
        }
    }
#endif
