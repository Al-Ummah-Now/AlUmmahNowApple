import Foundation
import Network

#if canImport(UIKit)
    import UIKit
#endif

/// Tells the queue when the network comes, goes or changes, and when the app leaves the screen or comes back.
@MainActor
final class UploadSurroundings {
    private let monitor = NWPathMonitor()
    private var observers: [any NSObjectProtocol] = []
    private var line: String?

    init(_ queue: UploadQueue) {
        monitor.pathUpdateHandler = { [weak self, weak queue] path in
            let isOnline = path.status == .satisfied
            let line = path.availableInterfaces.first.map { "\($0.type)" }
            Task { @MainActor in
                guard let self, let queue else { return }
                let same = !isOnline || self.line == nil || self.line == line
                if isOnline { self.line = line }
                queue.networkChanged(isOnline: isOnline, sameLine: same)
            }
        }
        monitor.start(queue: DispatchQueue(label: "studio.upload.network"))
        #if os(iOS)
            observe(UIApplication.willResignActiveNotification) { [weak queue] in queue?.appLeaves() }
            observe(UIApplication.didBecomeActiveNotification) { [weak queue] in queue?.appReturns() }
        #endif
    }

    isolated deinit {
        monitor.cancel()
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    private func observe(_ name: Notification.Name, _ act: @escaping @MainActor () -> Void) {
        // These come on the main thread. Acting at once matters: a moment later the app no longer counts as in front.
        observers.append(
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { _ in
                MainActor.assumeIsolated { act() }
            })
    }
}

/// The half minute iOS gives an app that leaves the screen, asked for anew with every piece. Without the handler iOS ends
/// an app whose time is over.
@MainActor
final class UploadBackgroundTime {
    #if canImport(UIKit)
        private var current = UIBackgroundTaskIdentifier.invalid

        func renew() {
            let before = current
            current = UIApplication.shared.beginBackgroundTask(withName: "studio-upload") { [weak self] in
                MainActor.assumeIsolated { self?.end() }
            }
            if before != .invalid { UIApplication.shared.endBackgroundTask(before) }
        }

        func end() {
            guard current != .invalid else { return }
            UIApplication.shared.endBackgroundTask(current)
            current = .invalid
        }
    #else
        func renew() {}
        func end() {}
    #endif
}
