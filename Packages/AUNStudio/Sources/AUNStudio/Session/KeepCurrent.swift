import SwiftUI

#if os(macOS)
    import AppKit
#endif

/// When the page on screen is read again: when it is opened, when Studio is in front again, after an upload, and every
/// ``whileProcessing`` while a video is being processed. The page keeps what it shows meanwhile, also when the read fails.
@MainActor
final class KeepCurrent {
    static let whileProcessing = Duration.seconds(15)
    /// Studio can come to the front many times in a row: a page is not read more often than this.
    static let shortest = Duration.seconds(3)

    private let now: () -> ContinuousClock.Instant
    private var readAt: ContinuousClock.Instant?
    private var isWanted = false
    private var isReading = false

    init(now: @escaping () -> ContinuousClock.Instant = { ContinuousClock.now }) { self.now = now }

    /// Read it at the next look, also when it is being read now: that read may have begun before.
    func want() { isWanted = true }

    /// Reads the page when it is due. `refresh` is false when what is shown changed meanwhile, so the answer was not used.
    func tick(isProcessing: () -> Bool, refresh: () async -> Bool) async {
        guard !isReading else { return }
        let since = readAt.map { $0.duration(to: now()) }
        if let since, since < Self.shortest { return }
        guard isWanted || (isProcessing() && since.map { $0 >= Self.whileProcessing } ?? true) else { return }
        isWanted = false
        isReading = true
        readAt = now()
        let isUsed = await refresh()
        isReading = false
        if Task.isCancelled {
            // The page left the screen in the middle of it: it is read at once when it is back.
            isWanted = true
            readAt = nil
        } else if !isUsed {
            isWanted = true
        }
    }
}

extension View {
    /// Keeps this page current while it is on screen; a new value of `change` asks for a read, as an upload that ended.
    func keepsCurrent(
        after change: some Equatable, isProcessing: @escaping () -> Bool, refresh: @escaping () async -> Bool
    ) -> some View {
        modifier(KeepsCurrent(change: change, isProcessing: isProcessing, refresh: refresh))
    }
}

private struct KeepsCurrent<Change: Equatable>: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase
    @State private var keep = KeepCurrent()
    let change: Change
    let isProcessing: () -> Bool
    let refresh: () async -> Bool

    func body(content: Content) -> some View {
        content
            // Starts when the page appears or Studio's place on the screen changes, and ends when the page goes.
            .task(id: scenePhase) {
                #if os(iOS)
                    guard scenePhase == .active else { return }
                #endif
                keep.want()
                while !Task.isCancelled {
                    if Self.isOnScreen { await keep.tick(isProcessing: isProcessing, refresh: refresh) }
                    try? await Task.sleep(for: .seconds(1))
                }
            }
            .onChange(of: change) { _, _ in keep.want() }
            #if os(macOS)
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    keep.want()
                }
            #endif
    }

    /// False while every window is minimized, hidden or covered.
    private static var isOnScreen: Bool {
        #if os(macOS)
            NSApplication.shared.occlusionState.contains(.visible)
        #else
            true
        #endif
    }
}
