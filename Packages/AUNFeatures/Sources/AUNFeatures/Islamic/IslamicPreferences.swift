import AUNCoreBridge
import AUNDesign
import Foundation
import Observation

/// The viewer's Islamic features switch and its choices (spec E21 §5.1). Off by default: with it off nothing Islamic
/// shows anywhere in the app. Each part also needs its admin switch (`prayerTimes`, `qibla`, `hijriCalendar`,
/// `ramadanMode`); a part whose switch is off has no row, card or rail. Launch arguments (`-AUNIslamicEnabled YES`)
/// land in UserDefaults, so UI tests set any state.
@MainActor @Observable
final class IslamicPreferences {
    static let shared = IslamicPreferences()

    private let defaults: UserDefaults
    let service: any IslamicServicing
    /// The admin switches, from `/api/me/features`; the shells set it when they load features.
    var available = UserFeatures.none

    var enabled: Bool { didSet { defaults.set(enabled, forKey: Keys.enabled) } }
    var cityID: String? { didSet { defaults.set(cityID, forKey: Keys.city) } }
    var asr: AsrMethod { didSet { defaults.set(asr.rawValue, forKey: Keys.asr) } }
    var reminders: Set<Prayer> {
        didSet { defaults.set(reminders.map(\.rawValue).sorted().joined(separator: ","), forKey: Keys.reminders) }
    }
    var pauseAtPrayer: Bool { didSet { defaults.set(pauseAtPrayer, forKey: Keys.pause) } }
    var qibla: Bool { didSet { defaults.set(qibla, forKey: Keys.qibla) } }
    var hijri: Bool { didSet { defaults.set(hijri, forKey: Keys.hijri) } }
    var hijriShift: Int { didSet { defaults.set(hijriShift, forKey: Keys.hijriShift) } }
    var ramadanMode: Bool { didSet { defaults.set(ramadanMode, forKey: Keys.ramadan) } }

    private enum Keys {
        static let enabled = "AUNIslamicEnabled"
        static let city = "AUNIslamicCity"
        static let asr = "AUNIslamicAsr"
        static let reminders = "AUNIslamicReminders"
        static let pause = "AUNIslamicPause"
        static let qibla = "AUNIslamicQibla"
        static let hijri = "AUNIslamicHijri"
        static let hijriShift = "AUNIslamicHijriShift"
        static let ramadan = "AUNIslamicRamadan"
    }

    init(defaults: UserDefaults = .standard, service: any IslamicServicing = FixtureIslamicService()) {
        self.defaults = defaults
        self.service = service
        enabled = defaults.bool(forKey: Keys.enabled)
        cityID = defaults.string(forKey: Keys.city)
        asr = defaults.string(forKey: Keys.asr).flatMap(AsrMethod.init(rawValue:)) ?? .standard
        reminders = Set(
            (defaults.string(forKey: Keys.reminders) ?? "").split(separator: ",").compactMap { Prayer(rawValue: String($0)) })
        pauseAtPrayer = defaults.bool(forKey: Keys.pause)
        // Qibla, the Hijri date and Ramadan mode (which shows only in season) come on with the master switch; reminders and
        // the prayer-time pause are opt-in.
        qibla = defaults.object(forKey: Keys.qibla) as? Bool ?? true
        hijri = defaults.object(forKey: Keys.hijri) as? Bool ?? true
        hijriShift = max(-2, min(2, defaults.integer(forKey: Keys.hijriShift)))
        ramadanMode = defaults.object(forKey: Keys.ramadan) as? Bool ?? true
    }

    // MARK: What shows

    var showsPrayerTimes: Bool { enabled && available.isOn(.prayerTimes) }
    var showsQibla: Bool { enabled && qibla && available.isOn(.qibla) && city != nil }
    var showsHijri: Bool { enabled && hijri && available.isOn(.hijriCalendar) }
    /// Ramadan mode needs both data switches and an active season (spec §6).
    var showsRamadan: Bool {
        enabled && ramadanMode && available.isOn(.ramadanMode) && available.isOn(.prayerTimes)
            && available.isOn(.hijriCalendar) && season != nil
    }
    /// Whether More lists the Islamic features page at all: some part is switched on by the admins.
    var hasAnyFeature: Bool {
        [.prayerTimes, .qibla, .hijriCalendar, .ramadanMode].contains { available.isOn($0) }
    }

    var city: PrayerCity? { cityID.flatMap(service.city(id:)) }

    /// The clock: held at the fixture's 2:00 PM on 12 December 2026 under fixtures, so every frame shows the same day.
    var now: (date: Date, minute: Int) {
        if UserDefaults.standard.bool(forKey: "AUNUseFixtures") {
            return (FixtureIslamicService.demoDay, FixtureIslamicService.demoMinute)
        }
        let parts = Calendar.current.dateComponents([.hour, .minute], from: .now)
        return (.now, (parts.hour ?? 0) * 60 + (parts.minute ?? 0))
    }

    var today: PrayerDay? {
        guard showsPrayerTimes, let cityID else { return nil }
        return service.prayerDay(cityID: cityID, on: now.date)
    }

    var season: IslamicSeason? { service.season(on: now.date) }

    /// The secondary Hijri date for a Gregorian date, with the viewer's shift; nil when off or not downloaded.
    func hijriText(for date: Date, _ l10n: L10n) -> String? {
        guard showsHijri,
            let shifted = Calendar(identifier: .gregorian).date(byAdding: .day, value: hijriShift, to: date),
            let parts = service.hijri(on: shifted)
        else { return nil }
        return DisplayFormat.hijri(day: parts.day, month: parts.month, year: parts.year, l10n)
    }

    /// "Asr 2:47 PM" and "in 47 min", for the strip and the card.
    func next(_ l10n: L10n) -> (title: String, countdown: String)? {
        guard let today, let next = today.next(after: now.minute), let minute = today.minutes[next.prayer] else { return nil }
        let title = l10n(
            "islamic.next", l10n("islamic.prayer.\(next.prayer.rawValue)"), DisplayFormat.minuteOfDay(minute, l10n.language))
        return (title, Self.countdown(next.minutesLeft, l10n))
    }

    static func countdown(_ minutes: Int, _ l10n: L10n) -> String {
        if minutes >= 60 {
            return l10n(
                "islamic.countdown.hours", DisplayFormat.number(minutes / 60, l10n.language, grouping: false),
                DisplayFormat.number(minutes % 60, l10n.language, grouping: false))
        }
        let category = DisplayFormat.pluralCategory(minutes, l10n.language)
        return l10n("islamic.countdown.\(category)", DisplayFormat.number(minutes, l10n.language, grouping: false))
    }

    /// The method as the settings row and the card name it: "Automatic — Egyptian General Authority".
    func methodName(_ l10n: L10n) -> String {
        l10n("islamic.method.auto", l10n("islamic.method.\(today?.methodID ?? "egypt")"))
    }
}
