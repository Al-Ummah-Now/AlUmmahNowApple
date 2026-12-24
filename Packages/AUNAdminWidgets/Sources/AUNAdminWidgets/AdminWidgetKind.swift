import AUNCoreBridge
import AUNWidgetParts
import Foundation

/// The widgets there are: the twelve of the Tools desktop, and an overview made of their numbers.
public enum AdminWidgetKind: String, CaseIterable, Identifiable, Sendable {
    case overview, attention, health, live, jobs, users, visits, views, playback, content, costs, cloud, newsletter

    public var id: String { rawValue }
    public var titleKey: String { "admin.widget.\(rawValue)" }

    public var icon: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .attention: "bell.badge"
        case .health: "waveform.path.ecg"
        case .live: "dot.radiowaves.left.and.right"
        case .jobs: "gearshape.arrow.triangle.2.circlepath"
        case .users: "person.2"
        case .visits: "globe"
        case .views: "play.rectangle"
        case .playback: "waveform"
        case .content: "film.stack"
        case .costs: "creditcard"
        case .cloud: "gauge.with.dots.needle.50percent"
        case .newsletter: "envelope.open"
        }
    }

    /// The Lock Screen is only for what may be read over a shoulder: never costs, usage or subscribers.
    public var sizes: [WidgetSize] {
        switch self {
        case .overview, .costs, .cloud, .content, .newsletter: [.small, .medium, .large]
        case .attention, .health, .live, .jobs, .users, .visits, .views, .playback: WidgetSize.allCases
        }
    }

    /// Whether a period can be chosen.
    public var hasPeriod: Bool { [.users, .visits, .views, .playback, .content, .newsletter].contains(self) }

    /// The page of the app a touch opens (`AdminPage`).
    public var path: String {
        switch self {
        case .overview, .attention: "overview"
        case .health: "site"
        case .live, .jobs, .users, .visits, .views, .playback, .content, .costs, .newsletter: rawValue
        case .cloud: "costs"
        }
    }

    public static func link(_ path: String) -> URL? { URL(string: "\(AdminApp.urlScheme)://page/\(path)") }
}

/// Which numbers the overview shows: the Tools presets.
public enum AdminWidgetPreset: String, CaseIterable, Sendable {
    case all, critical, users, costs, analytics, minimal

    public var titleKey: String { "admin.preset.\(rawValue)" }

    public var kinds: [AdminWidgetKind] {
        switch self {
        case .all: [.attention, .health, .costs, .users, .jobs, .visits, .live, .views]
        case .critical: [.attention, .health, .costs, .jobs, .live]
        case .users: [.users, .newsletter, .visits]
        case .costs: [.costs, .cloud]
        case .analytics: [.visits, .views, .playback, .content]
        case .minimal: [.attention, .health]
        }
    }
}

/// What a widget has to show. Old numbers never stand for a missing sign-in: signing out leaves no figures behind.
public enum AdminWidgetState: Sendable {
    case ready(AdminFigures)
    /// The app was not opened yet.
    case waiting
    case signedOut
    /// The account lost its role, or the passkey it needs.
    case notStaff, passkey
    case failed
    /// The numbers are over a day old, so they are no longer shown.
    case expired

    var key: String {
        switch self {
        case .ready, .waiting: "admin.widget.state.waiting"
        case .signedOut: "admin.widget.state.signedOut"
        case .notStaff: "admin.widget.state.notStaff"
        case .passkey: "admin.widget.state.passkey"
        case .failed: "admin.widget.state.failed"
        case .expired: "admin.widget.state.expired"
        }
    }

    var icon: String {
        switch self {
        case .ready, .waiting: "hourglass"
        case .signedOut: "person.crop.circle.badge.questionmark"
        case .notStaff: "lock"
        case .passkey: "person.badge.key"
        case .failed: "wifi.exclamationmark"
        case .expired: "clock.arrow.circlepath"
        }
    }
}
