import Foundation

/// The five prayers and sunrise, in the order of the day (spec E21 §4, 21.1).
public enum Prayer: String, CaseIterable, Codable, Hashable, Sendable {
    case fajr, sunrise, dhuhr, asr, maghrib, isha

    /// Sunrise is listed with the prayers but is not one: no reminder, no pause.
    public var isPrayer: Bool { self != .sunrise }

    /// The five prayers a viewer can be reminded of or paused for.
    public static var prayers: [Prayer] { allCases.filter(\.isPrayer) }
}

/// Asr by the majority (standard) or the Hanafi school.
public enum AsrMethod: String, CaseIterable, Codable, Hashable, Sendable {
    case standard, hanafi
}

/// A Hijri date as numeric parts from the prayer provider (E21-D2): never computed on the device and never taken from
/// the provider's text. Month names come from the app's own strings.
public struct HijriDate: Hashable, Codable, Sendable {
    public var day: Int
    public var month: Int
    public var year: Int

    public init(day: Int, month: Int, year: Int) {
        self.day = day
        self.month = month
        self.year = year
    }

    /// Ramadan is the ninth month.
    public var isRamadan: Bool { month == 9 }
}

/// A city from the bundled catalogue (E21-D3): only its id leaves the device.
public struct PrayerCity: Hashable, Codable, Sendable, Identifiable {
    public var id: String
    public var name: LocalizedText
    /// The great-circle bearing to the Kaaba, clockwise from true north, computed on the device from the city's
    /// published coordinates.
    public var qiblaDegrees: Int

    public init(id: String, name: LocalizedText, qiblaDegrees: Int) {
        self.id = id
        self.name = name
        self.qiblaDegrees = qiblaDegrees
    }
}

/// One day of a downloaded month: each time as a minute of the day in the city's own time zone.
public struct PrayerDay: Hashable, Sendable {
    public var date: Date
    public var hijri: HijriDate
    public var minutes: [Prayer: Int]
    /// The provider's resolved method, as a key of the app's strings (`islamic.method.<id>`).
    public var methodID: String

    public init(date: Date, hijri: HijriDate, minutes: [Prayer: Int], methodID: String) {
        self.date = date
        self.hijri = hijri
        self.minutes = minutes
        self.methodID = methodID
    }

    /// The next prayer (never sunrise) after `minute`, and the minutes until it; nil after Isha.
    public func next(after minute: Int) -> (prayer: Prayer, minutesLeft: Int)? {
        for prayer in Prayer.prayers {
            if let at = minutes[prayer], at > minute { return (prayer, at - minute) }
        }
        return nil
    }
}

/// A season the admins publish (spec 21.2): its rail shows only while it is active and the viewer opted in.
public struct IslamicSeason: Hashable, Sendable {
    public var id: String
    public var title: LocalizedText
    public var videoIDs: [String]

    public init(id: String, title: LocalizedText, videoIDs: [String]) {
        self.id = id
        self.title = title
        self.videoIDs = videoIDs
    }
}

/// Prayer months, Hijri dates and seasons as the device holds them: downloaded months from the anonymous city proxy
/// (`GET /api/v1/prayer-times`, `GET /api/v1/hijri`) and the active season (`GET /api/islamic/season`). Reads are
/// synchronous because they only read what is already on the device; nil means the month is not downloaded.
public protocol IslamicServicing: Sendable {
    func city(id: String) -> PrayerCity?
    func prayerDay(cityID: String, on date: Date) -> PrayerDay?
    func hijri(on date: Date) -> HijriDate?
    func season(on date: Date) -> IslamicSeason?
}

/// Fixture data for UI tests and the design frames: Cairo on Saturday 12 December 2026 (3 Rajab 1448), with the
/// Egyptian General Authority's times, and a Ramadan season switched on. The clock is held at 2:00 PM, 47 minutes
/// before Asr.
public struct FixtureIslamicService: IslamicServicing {
    public init() {}

    public static let cairo = PrayerCity(id: "eg-cairo", name: LocalizedText(en: "Cairo", ar: "القاهرة"), qiblaDegrees: 136)

    /// Saturday 12 December 2026, noon UTC.
    public static let demoDay: Date = {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        return utc.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 12)) ?? .distantPast
    }()

    /// 2:00 PM in Cairo.
    public static let demoMinute = 14 * 60

    public static let demoMinutes: [Prayer: Int] = [
        .fajr: 5 * 60 + 12, .sunrise: 6 * 60 + 42, .dhuhr: 11 * 60 + 58, .asr: 14 * 60 + 47, .maghrib: 17 * 60 + 1,
        .isha: 18 * 60 + 25,
    ]

    public func city(id: String) -> PrayerCity? { id == Self.cairo.id ? Self.cairo : nil }

    public func prayerDay(cityID: String, on date: Date) -> PrayerDay? {
        guard cityID == Self.cairo.id, let hijri = hijri(on: Self.demoDay) else { return nil }
        return PrayerDay(date: Self.demoDay, hijri: hijri, minutes: Self.demoMinutes, methodID: "egypt")
    }

    /// A fixture table, as the provider would send it, from Rabi II to Sha’ban 1448: 1 Rabi II is 12 September 2026,
    /// Rabi II has 30 days, Jumada I 29, Jumada II 30 and Rajab 30, so 12 December 2026 is 3 Rajab. Outside it, as for
    /// a month not downloaded, nil.
    public func hijri(on date: Date) -> HijriDate? {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        guard let start = utc.date(from: DateComponents(year: 2026, month: 9, day: 12)),
            let offset = utc.dateComponents([.day], from: utc.startOfDay(for: start), to: utc.startOfDay(for: date)).day,
            offset >= 0
        else { return nil }
        var left = offset
        for (month, length) in [(4, 30), (5, 29), (6, 30), (7, 30), (8, 29)] {
            if left < length { return HijriDate(day: left + 1, month: month, year: 1448) }
            left -= length
        }
        return nil
    }

    public func season(on date: Date) -> IslamicSeason? {
        IslamicSeason(id: "ramadan-1448", title: LocalizedText(en: "Ramadan", ar: "رمضان"), videoIDs: [])
    }
}
