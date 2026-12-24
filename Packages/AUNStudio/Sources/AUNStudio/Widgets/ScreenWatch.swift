#if os(macOS)
    import AppKit

    /// Whether somebody can see the Mac's screen: it is on, unlocked and shows this person's session.
    @MainActor
    public final class ScreenWatch {
        public var isInUse: Bool { away.isEmpty }
        private var away: Set<String> = []
        private var observers: [(NotificationCenter, any NSObjectProtocol)] = []

        private let onChange: () -> Void

        public init(onChange: @escaping () -> Void) {
            self.onChange = onChange
            let workspace = NSWorkspace.shared.notificationCenter
            watch(workspace, "asleep", NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification)
            watch(
                workspace, "switched", NSWorkspace.sessionDidResignActiveNotification,
                NSWorkspace.sessionDidBecomeActiveNotification)
            watch(
                DistributedNotificationCenter.default(), "locked", Notification.Name("com.apple.screenIsLocked"),
                Notification.Name("com.apple.screenIsUnlocked"))
        }

        isolated deinit { for (center, observer) in observers { center.removeObserver(observer) } }

        private func watch(
            _ center: NotificationCenter, _ reason: String, _ leaves: Notification.Name, _ returns: Notification.Name
        ) {
            for (name, isAway) in [(leaves, true), (returns, false)] {
                let observer = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.set(reason, isAway) }
                }
                observers.append((center, observer))
            }
        }

        func set(_ reason: String, _ isAway: Bool) {
            let before = isInUse
            if isAway { away.insert(reason) } else { away.remove(reason) }
            if before != isInUse { onChange() }
        }
    }
#endif
