import Foundation

/// How often the app reads new numbers for its widgets: one choice for all of them, on this device.
///
/// While the app is open it keeps to its interval. While it is closed only iOS wakes it, at a time iOS picks, so the
/// background interval is the earliest moment the app asks for and never a promise.
public enum WidgetFrequency: String, Codable, CaseIterable, Sendable {
    case nearRealTime, often, balanced, seldom, whenOpen

    /// Between two readings while the app is on screen; nil reads when it opens and not again.
    public var openInterval: TimeInterval? {
        switch self {
        case .nearRealTime: 60
        case .often: 15 * 60
        case .balanced: 3600
        case .seldom: 6 * 3600
        case .whenOpen: nil
        }
    }

    /// The earliest next reading while the app is not on screen; nil never asks for one.
    public var backgroundInterval: TimeInterval? {
        self == .nearRealTime ? Self.often.openInterval : openInterval
    }

    /// From this age on a widget points out that its numbers are old.
    public var oldAfter: TimeInterval {
        switch self {
        case .nearRealTime, .often, .balanced: 3 * 3600
        case .seldom: 12 * 3600
        case .whenOpen: 24 * 3600
        }
    }

    /// How long the app waits after readings that failed in a row: one minute, then two, four… up to an hour.
    public static func pause(afterFailures failures: Int) -> TimeInterval {
        min(3600, 60 * pow(2, Double(min(failures, 7) - 1)))
    }

    /// The strings' key: `widget.updates.<name>` and `.about`.
    public var key: String { "widget.updates.\(rawValue)" }
}
