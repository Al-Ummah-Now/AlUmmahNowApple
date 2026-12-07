import Foundation

/// Bounded back/forward navigation history for Studio screens.
/// Deduplicates consecutive visits, drops forward entries on new navigation, and skips destinations
/// that are no longer visible (for example, a section hidden by capabilities or a feature switch).
public struct StudioNavigationHistory<Destination: Equatable>: Equatable {
    private var entries: [Destination]
    private var index: Int
    public let capacity: Int

    public init(_ initial: Destination, capacity: Int = 50) {
        self.capacity = max(1, capacity)
        entries = [initial]
        index = 0
    }

    /// The active destination.
    public var current: Destination { entries[index] }

    /// Total number of recorded entries in history.
    public var count: Int { entries.count }

    /// Whether there is any earlier entry in history.
    public var canGoBack: Bool { index > 0 }

    /// Whether there is any later entry in history.
    public var canGoForward: Bool { index + 1 < entries.count }

    /// Whether there is an earlier visible destination distinct from `current`.
    public func canGoBack(isVisible: (Destination) -> Bool) -> Bool {
        previousVisibleIndex(isVisible: isVisible) != nil
    }

    /// Whether there is a later visible destination distinct from `current`.
    public func canGoForward(isVisible: (Destination) -> Bool) -> Bool {
        nextVisibleIndex(isVisible: isVisible) != nil
    }

    /// Records navigating to `destination`. Consecutive visits to `current` are ignored so forward history stays intact.
    /// Any forward entries after `current` are cleared, and oldest entries are dropped past `capacity`.
    public mutating func visit(_ destination: Destination) {
        guard destination != current else { return }
        if index + 1 < entries.count {
            entries.removeSubrange((index + 1)..<entries.count)
        }
        entries.append(destination)
        index = entries.count - 1
        if entries.count > capacity {
            let overflow = entries.count - capacity
            entries.removeFirst(overflow)
            index -= overflow
        }
    }

    /// Replaces `current` in place (for example, when the current section becomes hidden and Studio falls back to a
    /// visible one), collapsing adjacent duplicates without growing the history stack.
    public mutating func replaceCurrent(_ destination: Destination) {
        guard destination != current else { return }
        entries[index] = destination
        if index > 0, entries[index - 1] == destination {
            entries.remove(at: index)
            index -= 1
        }
        if index + 1 < entries.count, entries[index + 1] == destination {
            entries.remove(at: index + 1)
        }
    }

    /// Moves to the nearest earlier destination matching `isVisible` (and distinct from `current`), or returns `nil`.
    @discardableResult
    public mutating func goBack(isVisible: (Destination) -> Bool = { _ in true }) -> Destination? {
        guard let target = previousVisibleIndex(isVisible: isVisible) else { return nil }
        index = target
        return entries[index]
    }

    /// Moves to the nearest later destination matching `isVisible` (and distinct from `current`), or returns `nil`.
    @discardableResult
    public mutating func goForward(isVisible: (Destination) -> Bool = { _ in true }) -> Destination? {
        guard let target = nextVisibleIndex(isVisible: isVisible) else { return nil }
        index = target
        return entries[index]
    }

    /// Drops history and starts fresh at `destination`.
    public mutating func reset(_ destination: Destination) {
        entries = [destination]
        index = 0
    }

    private func previousVisibleIndex(isVisible: (Destination) -> Bool) -> Int? {
        guard index > 0 else { return nil }
        for candidate in stride(from: index - 1, through: 0, by: -1) {
            let destination = entries[candidate]
            if destination != current, isVisible(destination) {
                return candidate
            }
        }
        return nil
    }

    private func nextVisibleIndex(isVisible: (Destination) -> Bool) -> Int? {
        guard index + 1 < entries.count else { return nil }
        for candidate in (index + 1)..<entries.count {
            let destination = entries[candidate]
            if destination != current, isVisible(destination) {
                return candidate
            }
        }
        return nil
    }
}

extension StudioNavigationHistory: Sendable where Destination: Sendable {}
