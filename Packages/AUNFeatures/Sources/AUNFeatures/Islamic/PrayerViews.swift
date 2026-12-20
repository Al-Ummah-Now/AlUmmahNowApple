import AUNCoreBridge
import AUNDesign
import AUNPlayer
import SwiftUI

extension Prayer {
    /// The sky at that time of day.
    var symbol: String {
        switch self {
        case .fajr: "sun.haze"
        case .sunrise: "sunrise"
        case .dhuhr: "sun.max"
        case .asr: "sun.min"
        case .maghrib: "sunset"
        case .isha: "moon.stars"
        }
    }
}

/// The compact strip at the top of Home: the next prayer, its time and how long until it, and the city
/// ("Asr 2:47 PM · in 47 min · Cairo"). Only while the master switch is on and a city is chosen.
struct PrayerStrip: View {
    @Environment(\.l10n) private var l10n
    private var preferences: IslamicPreferences { .shared }
    let open: () -> Void

    var body: some View {
        if let next = preferences.next(l10n), let city = preferences.city, let today = preferences.today,
            let prayer = today.next(after: preferences.now.minute)?.prayer
        {
            Button(action: open) {
                HStack(spacing: FanousScale.spacingMd) {
                    Image(systemName: prayer.symbol)
                        .foregroundStyle(Fanous.link)
                        .accessibilityHidden(true)
                    Text(
                        DisplayFormat.meta(
                            [next.title, next.countdown, city.name.value(for: l10n.language, fallback: "")], l10n.language)
                    )
                    .fanousFont(stripRole).fontWeight(.semibold)
                    .foregroundStyle(Fanous.textPrimary)
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)
                    Spacer(minLength: FanousScale.spacingSm)
                    Image(systemName: "chevron.forward")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Fanous.textMuted)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, FanousScale.spacingLg)
                .padding(.vertical, stripPadding)
                .frame(maxWidth: .infinity)
                #if !os(tvOS)
                    .fanousMaterial(.card) { .rounded($0.lg) }
                    .contentShape(Rectangle())
                #endif
            }
            #if os(tvOS)
                .buttonStyle(.card)
            #else
                .buttonStyle(.plain)
            #endif
            .accessibilityIdentifier("prayer-strip")
        }
    }

    private var stripRole: FanousTextRole {
        #if os(tvOS)
            .tvBody
        #else
            .label
        #endif
    }

    private var stripPadding: CGFloat {
        #if os(tvOS)
            FanousScale.spacingXl
        #else
            FanousScale.spacingMd
        #endif
    }
}

/// Today's five prayers and sunrise with the next one marked, the Hijri date, the method and its credit, and the Qibla
/// as a number. Phones and tablets add Show compass; Apple TV and the Mac show the number only (spec §8).
struct PrayerTimesView: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.openURL) private var openURL
    private var preferences: IslamicPreferences { .shared }
    var openSettings: (() -> Void)?

    var body: some View {
        Group {
            if let today = preferences.today, let city = preferences.city {
                content(today, city)
            } else {
                EmptyStateView(title: l10n("islamic.times.title"), message: nil)
            }
        }
        .navigationTitle(l10n("islamic.times.title"))
        .accessibilityIdentifier("prayer-times")
    }

    private func content(_ today: PrayerDay, _ city: PrayerCity) -> some View {
        ScrollView {
            #if os(tvOS)
                HStack(alignment: .top, spacing: 80) {
                    times(today).frame(width: 860)
                    VStack(alignment: .leading, spacing: 48) {
                        heading(today, city)
                        if preferences.showsQibla { qibla(city) }
                        method
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, FanousScale.tvSafeAreaHorizontal)
                .padding(.vertical, 40)
            #else
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: FanousScale.spacingXl) {
                        VStack(alignment: .leading, spacing: FanousScale.spacingXl) {
                            heading(today, city)
                            times(today)
                        }
                        .frame(minWidth: 380, maxWidth: 520)
                        VStack(alignment: .leading, spacing: FanousScale.spacingXl) {
                            if preferences.showsQibla { qibla(city) }
                            method
                        }
                        .frame(minWidth: 280, maxWidth: 360)
                    }
                    VStack(alignment: .leading, spacing: FanousScale.spacingXl) {
                        heading(today, city)
                        times(today)
                        if preferences.showsQibla { qibla(city) }
                        method
                    }
                }
                .padding(FanousScale.spacingLg)
                .frame(maxWidth: .infinity, alignment: .top)
            #endif
        }
        .fanousPage()
    }

    private func heading(_ today: PrayerDay, _ city: PrayerCity) -> some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
            Text(city.name.value(for: l10n.language, fallback: ""))
                .fanousFont(isTV ? .tvHero : .headline).fontWeight(.bold)
                .foregroundStyle(Fanous.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Text(DisplayFormat.longDay(today.date, l10n.language, weekday: true))
                .fanousFont(bodyRole).foregroundStyle(Fanous.textSecondary)
            if let hijri = preferences.hijriText(for: today.date, l10n) {
                Text(hijri).fanousFont(bodyRole).foregroundStyle(Fanous.link)
                    .accessibilityIdentifier("prayer-hijri")
            }
        }
    }

    private func times(_ today: PrayerDay) -> some View {
        let next = today.next(after: preferences.now.minute)
        return VStack(spacing: isTV ? FanousScale.spacingSm : 0) {
            ForEach(Prayer.allCases, id: \.self) { prayer in
                PrayerRow(
                    prayer: prayer, minute: today.minutes[prayer] ?? 0, isNext: next?.prayer == prayer,
                    countdown: next?.prayer == prayer ? next.map { IslamicPreferences.countdown($0.minutesLeft, l10n) } : nil)
            }
        }
        .padding(isTV ? 0 : FanousScale.spacingSm)
        #if !os(tvOS)
            .fanousMaterial(.card) { .rounded($0.lg) }
        #endif
    }

    private func qibla(_ city: PrayerCity) -> some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
            Text(l10n("islamic.qibla.title")).fanousFont(isTV ? .tvBody : .title).fontWeight(.bold)
                .foregroundStyle(Fanous.textPrimary)
                .accessibilityAddTraits(.isHeader)
            HStack(alignment: .firstTextBaseline, spacing: FanousScale.spacingSm) {
                Text(DisplayFormat.degrees(city.qiblaDegrees, l10n))
                    .fanousFont(isTV ? .tvHero : .display).fontWeight(.bold)
                    .foregroundStyle(Fanous.textPrimary)
                Text(l10n("islamic.qibla.fromNorth"))
                    .fanousFont(bodyRole).foregroundStyle(Fanous.textSecondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("prayer-qibla")
            #if os(iOS)
                Button {
                } label: {
                    Label(l10n("islamic.qibla.compass"), systemImage: "location.north.line")
                }
                .buttonStyle(FanousButtonStyle(.secondary))
                .accessibilityIdentifier("prayer-compass")
            #endif
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(isTV ? 0 : FanousScale.spacingLg)
        #if !os(tvOS)
            .fanousMaterial(.card) { .rounded($0.lg) }
        #endif
    }

    private var method: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
            Text(l10n("islamic.times.asr", l10n("islamic.asr.\(preferences.asr.rawValue)")))
            Text(l10n("islamic.times.adjustments"))
            Text(l10n("islamic.method.\(preferences.today?.methodID ?? "egypt")"))
                .accessibilityIdentifier("prayer-method")
            #if os(tvOS)
                Text(l10n("islamic.times.credit")).foregroundStyle(Fanous.textMuted)
            #else
                Button(l10n("islamic.times.credit")) {
                    if let url = URL(string: "https://aladhan.com") { openURL(url) }
                }
                .buttonStyle(.plain)
                .foregroundStyle(Fanous.link)
                .padding(.top, FanousScale.spacingXs)
                .accessibilityIdentifier("prayer-credit")
            #endif
        }
        .fanousFont(isTV ? .tvBody : .caption)
        .foregroundStyle(Fanous.textSecondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var bodyRole: FanousTextRole { isTV ? .tvBody : .body }

    private var isTV: Bool {
        #if os(tvOS)
            true
        #else
            false
        #endif
    }
}

/// One time on the card. The next prayer is marked with the selected material and "Next" with its countdown. On Apple
/// TV each row takes focus, so the remote can move down the day.
private struct PrayerRow: View {
    @Environment(\.l10n) private var l10n
    let prayer: Prayer
    let minute: Int
    let isNext: Bool
    let countdown: String?

    var body: some View {
        #if os(tvOS)
            Button {
            } label: {
                row
            }
            .buttonStyle(.card)
            .accessibilityIdentifier("prayer-row-\(prayer.rawValue)")
        #else
            row.accessibilityIdentifier("prayer-row-\(prayer.rawValue)")
        #endif
    }

    private var row: some View {
        HStack(spacing: FanousScale.spacingMd) {
            Image(systemName: prayer.symbol)
                .foregroundStyle(isNext ? Fanous.link : Fanous.textMuted)
                .frame(width: isTV ? 44 : 24)
                .accessibilityHidden(true)
            Text(l10n("islamic.prayer.\(prayer.rawValue)"))
                .fanousFont(role).fontWeight(isNext ? .bold : .regular)
                .foregroundStyle(prayer.isPrayer ? Fanous.textPrimary : Fanous.textSecondary)
            if isNext {
                Text(DisplayFormat.meta([l10n("islamic.next.label"), countdown], l10n.language))
                    .fanousFont(isTV ? .tvBody : .caption)
                    .foregroundStyle(Fanous.link)
                    .lineLimit(1)
            }
            Spacer(minLength: FanousScale.spacingSm)
            Text(DisplayFormat.minuteOfDay(minute, l10n.language))
                .fanousFont(role).fontWeight(isNext ? .bold : .regular)
                .monospacedDigit()
                .foregroundStyle(prayer.isPrayer ? Fanous.textPrimary : Fanous.textSecondary)
        }
        .padding(.horizontal, isTV ? FanousScale.spacingXl : FanousScale.spacingMd)
        .padding(.vertical, isTV ? FanousScale.spacingLg : FanousScale.spacingMd)
        .background {
            #if !os(tvOS)
                if isNext { Color.clear.fanousMaterial(.selected) { .rounded($0.md) } }
            #endif
        }
        .accessibilityElement(children: .combine)
    }

    private var role: FanousTextRole { isTV ? .tvBody : .body }

    private var isTV: Bool {
        #if os(tvOS)
            true
        #else
            false
        #endif
    }
}

/// What the player shows around a prayer-time pause (spec 21.1): the Time for salah card, then, after Resume later, a
/// Resume button until playback starts again. Keep watching closes the card and plays at once.
struct SalahPauseOverlay: View {
    @Environment(\.l10n) private var l10n
    @Binding var pause: SalahPause
    @FocusState private var resumeFocused: Bool
    let player: PlayerController
    var shade = 0.55

    var body: some View {
        ZStack {
            if pause != .none {
                Rectangle().fill(.black.opacity(shade)).ignoresSafeArea().accessibilityHidden(true)
            }
            switch pause {
            case .none:
                EmptyView()
            case .card(let prayer):
                SalahPauseCard(prayer: prayer) {
                    // Pausing also saves the place
                    player.pause()
                    pause = .waiting
                } keepWatching: {
                    resume()
                }
            case .waiting:
                Button(action: resume) {
                    Label(l10n("islamic.salah.resume"), systemImage: "play.fill")
                }
                .buttonStyle(FanousButtonStyle(.primary, size: buttonSize))
                .focused($resumeFocused)
                .onAppear { resumeFocused = true }
                .accessibilityIdentifier("salah-resume")
                // Its own container, so the player's identifier doesn't replace the button's
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityElement(children: .contain)
            }
        }
        // Started from the player's own controls instead
        .onChange(of: player.isPlaying) { _, playing in
            if playing, pause == .waiting { pause = .none }
        }
    }

    private func resume() {
        pause = .none
        player.play()
    }

    private var buttonSize: FanousButtonStyle.Size {
        #if os(tvOS)
            .tenFoot
        #else
            .regular
        #endif
    }
}

/// Shown over the paused player at prayer time when Pause videos is on for this device (spec 21.1): it never plays adhan
/// audio and never resumes by itself.
struct SalahPauseCard: View {
    @Environment(\.l10n) private var l10n
    let prayer: Prayer
    let resumeLater: () -> Void
    let keepWatching: () -> Void
    @FocusState private var primaryFocused: Bool

    var body: some View {
        VStack(spacing: isTV ? FanousScale.spacingXl : FanousScale.spacingMd) {
            VStack(spacing: FanousScale.spacingXs) {
                Label(
                    l10n("islamic.salah.title", l10n("islamic.prayer.\(prayer.rawValue)")),
                    systemImage: prayer.symbol
                )
                .fanousFont(isTV ? .tvHero : .title).fontWeight(.bold)
                .foregroundStyle(Fanous.textPrimary)
                .accessibilityAddTraits(.isHeader)
                Text(l10n("islamic.salah.message"))
                    .fanousFont(isTV ? .tvBody : .caption)
                    .foregroundStyle(Fanous.textSecondary)
            }
            .multilineTextAlignment(.center)
            // Wider on Apple TV, so the focus ring stays clear of the other button
            HStack(spacing: isTV ? FanousScale.spacingXxl : FanousScale.spacingMd) {
                Button(l10n("islamic.salah.resumeLater"), action: resumeLater)
                    .buttonStyle(FanousButtonStyle(.primary, size: isTV ? .tenFoot : .regular))
                    .focused($primaryFocused)
                    .accessibilityIdentifier("salah-resume-later")
                Button(l10n("islamic.salah.keepWatching"), action: keepWatching)
                    .buttonStyle(FanousButtonStyle(.secondary, size: isTV ? .tenFoot : .regular))
                    .accessibilityIdentifier("salah-keep-watching")
            }
        }
        .padding(isTV ? FanousScale.spacingXxxl : FanousScale.spacingLg)
        .fanousMaterial(.raised) { .rounded($0.xl) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("salah-card")
        .onAppear { primaryFocused = true }
    }

    private var isTV: Bool {
        #if os(tvOS)
            true
        #else
            false
        #endif
    }
}

/// The Ramadan rail's title with today's ifṭar (Maghrib) and suhoor (Fajr) markers (spec 21.2).
struct RamadanRailHeader: View {
    @Environment(\.l10n) private var l10n
    private var preferences: IslamicPreferences { .shared }

    var body: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
            Text(preferences.season?.title.value(for: l10n.language, fallback: "") ?? "")
                .fanousFont(isTV ? .tvHero : .title).fontWeight(.bold)
                .foregroundStyle(Fanous.textPrimary)
                .accessibilityAddTraits(.isHeader)
            if let today = preferences.today, let maghrib = today.minutes[.maghrib], let fajr = today.minutes[.fajr] {
                Label {
                    Text(
                        DisplayFormat.meta(
                            [
                                l10n("islamic.ramadan.iftar", DisplayFormat.minuteOfDay(maghrib, l10n.language)),
                                l10n("islamic.ramadan.suhoor", DisplayFormat.minuteOfDay(fajr, l10n.language)),
                            ], l10n.language))
                } icon: {
                    Image(systemName: "moon.stars").foregroundStyle(Fanous.link)
                }
                .fanousFont(isTV ? .tvBody : .caption)
                .foregroundStyle(Fanous.textSecondary)
            }
        }
        .accessibilityIdentifier("ramadan-header")
    }

    private var isTV: Bool {
        #if os(tvOS)
            true
        #else
            false
        #endif
    }
}

/// When the player pauses for a prayer. The trigger runs on the device's clock against the downloaded month; UI
/// automation shows the card at launch (`-AUNIslamicSalah maghrib`, fixtures only).
enum SalahPause: Equatable {
    case none
    /// The Time for salah card is up.
    case card(Prayer)
    /// Resume later was chosen: still paused, its place kept.
    case waiting

    @MainActor static var atLaunch: SalahPause {
        let defaults = UserDefaults.standard
        let preferences = IslamicPreferences.shared
        guard defaults.bool(forKey: "AUNUseFixtures"), preferences.enabled, preferences.pauseAtPrayer,
            preferences.available.isOn(.prayerTimes) || defaults.bool(forKey: "AUNFixtureIslamic")
        else { return .none }
        guard let prayer = defaults.string(forKey: "AUNIslamicSalah").flatMap(Prayer.init(rawValue:)), prayer.isPrayer
        else { return .none }
        return .card(prayer)
    }
}
