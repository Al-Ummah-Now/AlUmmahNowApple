import AUNCoreBridge
import AUNDesign
import AUNWidgetParts
import Foundation

/// What one placed widget shows. A kind without a choice keeps the usual period and preset.
public struct AdminWidgetNeed: Hashable, Sendable {
    public static let usualPeriod = 30

    public var kind: AdminWidgetKind
    public var period: Int
    public var preset: AdminWidgetPreset

    public init(kind: AdminWidgetKind, period: Int = usualPeriod, preset: AdminWidgetPreset = .all) {
        self.kind = kind
        self.period = period
        self.preset = preset
    }

    /// The parts of the figures it is made of.
    public var parts: Set<AdminFigurePart> {
        kind == .overview ? preset.kinds.reduce(into: []) { $0.formUnion($1.parts) } : kind.parts
    }
}

extension AdminWidgetKind {
    fileprivate var parts: Set<AdminFigurePart> {
        switch self {
        // Its numbers are those of its preset.
        case .overview: []
        case .attention: [.attention]
        case .health: [.health]
        case .live: [.live]
        case .jobs: [.jobs]
        case .users: [.users]
        case .visits: [.visits]
        case .views: [.videos]
        case .playback: [.playback]
        case .content: [.content]
        case .costs: [.costs]
        // The usage is shown with the bill it belongs to.
        case .cloud: [.costs, .cloud]
        case .newsletter: [.newsletter]
        }
    }
}

/// What the app leaves for its widgets. It has no name, no address and no account in it.
public struct AdminWidgetSnapshot: Codable, Sendable {
    static let currentVersion = 1

    public enum Status: String, Codable, Sendable { case signedIn, signedOut, notStaff, passkey }

    /// The figures of one period, and which parts were asked for: a widget placed since then waits for its own.
    public struct Reading: Codable, Sendable {
        var parts: Set<AdminFigurePart>
        var figures: AdminFigures

        public init(parts: Set<AdminFigurePart>, figures: AdminFigures) {
            self.parts = parts
            self.figures = figures
        }
    }

    var version = currentVersion
    public var status: Status
    public var language: AppLanguage
    public var themeID: String
    public var frequency: WidgetFrequency
    /// By period.
    public var readings: [Int: Reading] = [:]
    /// The last reading did not work.
    public var hasFailed = false

    public init(status: Status, language: AppLanguage, themeID: String, frequency: WidgetFrequency) {
        self.status = status
        self.language = language
        self.themeID = themeID
        self.frequency = frequency
    }

    /// Everything but the numbers.
    public func isAlike(_ other: AdminWidgetSnapshot) -> Bool {
        status == other.status && language == other.language && themeID == other.themeID && frequency == other.frequency
            && hasFailed == other.hasFailed
    }

    /// Numbers older than this are no longer shown.
    static let shownFor: TimeInterval = 24 * 3600

    func state(_ need: AdminWidgetNeed, now: Date) -> AdminWidgetState {
        switch status {
        case .signedOut: return .signedOut
        case .notStaff: return .notStaff
        case .passkey: return .passkey
        case .signedIn: break
        }
        guard let reading = readings[need.period], need.parts.isSubset(of: reading.parts) else {
            return hasFailed ? .failed : .waiting
        }
        return now.timeIntervalSince(reading.figures.asOf) > Self.shownFor ? .expired : .ready(reading.figures)
    }

    /// Now, and when the same numbers have to be shown differently: when they become old, at midnight, where times get
    /// their day, and when they are no longer shown.
    public static func moments(
        _ need: AdminWidgetNeed, _ snapshot: AdminWidgetSnapshot?, now: Date, calendar: Calendar = .current
    ) -> [Date] {
        guard let snapshot, case .ready(let figures) = snapshot.state(need, now: now) else { return [now] }
        let old = [snapshot.frequency.oldAfter, shownFor].map { figures.asOf.addingTimeInterval($0 + 1) }
        let midnight = calendar.dateInterval(of: .day, for: now)?.end
        return Set((old + [now, midnight].compactMap(\.self)).filter { $0 >= now }).sorted()
    }

    /// Made-up numbers for the gallery, where a widget is shown before it is placed.
    public static func sample(_ language: AppLanguage = .device(), now: Date = .now) -> AdminWidgetSnapshot {
        var snapshot = AdminWidgetSnapshot(
            status: .signedIn, language: language, themeID: FanousThemeID.fallback.rawValue, frequency: .often)
        let reading = Reading(parts: Set(AdminFigurePart.allCases), figures: AdminSampleBoard.figures(language, now: now))
        for days in AdminPeriod.all { snapshot.readings[days] = reading }
        return snapshot
    }
}

/// The file the app and its widget extension share.
public struct AdminWidgetStore: Sendable {
    public let folder: WidgetFolder

    public init(folder: WidgetFolder) { self.folder = folder }

    /// Nil in a build without the shared folder.
    public static func shared() -> AdminWidgetStore? { WidgetFolder.shared().map(AdminWidgetStore.init) }

    public func read() -> AdminWidgetSnapshot? {
        folder.read(AdminWidgetSnapshot.self).flatMap { $0.version == AdminWidgetSnapshot.currentVersion ? $0 : nil }
    }
}

extension AdminWidgetView {
    /// The widget as the app left it. Before that there is only the device's language to go by.
    public init(need: AdminWidgetNeed, size: WidgetSize, snapshot: AdminWidgetSnapshot?, now: Date) {
        self.init(
            kind: need.kind, size: size, period: need.period, preset: need.preset,
            state: snapshot?.state(need, now: now) ?? .waiting, language: snapshot?.language ?? .device(),
            themeID: snapshot.flatMap { FanousThemeID(rawValue: $0.themeID) } ?? .fallback,
            oldAfter: (snapshot?.frequency ?? .often).oldAfter, now: now)
    }
}
