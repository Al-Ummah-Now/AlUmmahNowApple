import Foundation

extension WidgetLive {
    /// A stream can end any minute, so an older reading no longer says that it is on air.
    public static let currentFor: TimeInterval = 30 * 60

    public func isCurrent(at now: Date) -> Bool { now.timeIntervalSince(readAt) < Self.currentFor }
}
