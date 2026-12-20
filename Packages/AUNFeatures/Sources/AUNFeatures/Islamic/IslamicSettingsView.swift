import AUNCoreBridge
import AUNDesign
import SwiftUI

/// Settings → Islamic features (spec E21 §4, 21.1 and 21.2). The master switch is the only row until it is on; each
/// part below it shows only while its admin switch is on. Credits are not here: they are never optional.
struct IslamicSettingsView: View {
    @Environment(\.l10n) private var l10n
    @Bindable var preferences: IslamicPreferences = .shared

    var body: some View {
        ScrollViewReader { proxy in
            Form {
                Section {
                    Toggle(isOn: $preferences.enabled) {
                        titled(l10n("islamic.title"), detail: l10n("islamic.subtitle"))
                    }
                    .accessibilityIdentifier("islamic-master")
                }
                if preferences.enabled {
                    if preferences.available.isOn(.prayerTimes) { prayerSections }
                    if preferences.available.isOn(.qibla) { qiblaSection }
                    if preferences.available.isOn(.hijriCalendar) { hijriSection }
                    if preferences.available.isOn(.ramadanMode) { ramadanSection }
                }
            }
            .formStyle(.grouped)
            #if os(macOS)
                .toggleStyle(.switch)
            #elseif os(tvOS)
                // The app's gold tint marks links; a TV row's label stays in the system's focus colours.
                .tint(Color.primary)
            #endif
            .navigationTitle(l10n("islamic.title"))
            .accessibilityIdentifier("islamic-settings")
            .task {
                // UI automation: the lower sections of a long page (`-AUNIslamicScroll bottom`).
                guard UserDefaults.standard.string(forKey: "AUNIslamicScroll") == "bottom", preferences.enabled else { return }
                // More than once: the sections arrive with the admin switches, which load after the page opens.
                for _ in 0..<5 {
                    try? await Task.sleep(for: .milliseconds(400))
                    proxy.scrollTo("islamic-ramadan", anchor: .bottom)
                }
            }
        }
    }

    private func titled(_ title: String, detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).foregroundStyle(IslamicRowStyle.primary)
            if let detail {
                Text(detail)
                    #if os(tvOS)
                        .font(.callout)
                    #else
                        .fanousFont(.caption)
                    #endif
                    .foregroundStyle(IslamicRowStyle.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func header(_ key: String) -> some View {
        Text(l10n(key)).accessibilityAddTraits(.isHeader)
    }

    /// A footer never takes focus, so it keeps the theme's colour on Apple TV too.
    private func footer(_ text: String) -> some View {
        Text(text).foregroundStyle(Fanous.textSecondary)
    }

    @ViewBuilder private var prayerSections: some View {
        Section {
            HStack(spacing: FanousScale.spacingMd) {
                titled(l10n("islamic.city"), detail: preferences.city?.name.value(for: l10n.language, fallback: ""))
                Spacer(minLength: 0)
                Button(l10n("islamic.city.change")) {}
                    .accessibilityIdentifier("islamic-city-change")
            }
            Button {
            } label: {
                Label(l10n("islamic.city.useLocation"), systemImage: "location")
            }
            .accessibilityIdentifier("islamic-use-location")
        } header: {
            header("islamic.section.prayer")
        } footer: {
            footer(l10n("islamic.city.privacy"))
        }
        Section {
            NavigationLink {
                IslamicMethodList()
            } label: {
                titled(l10n("islamic.method"), detail: preferences.methodName(l10n))
            }
            asrRow
            NavigationLink {
                PrayerRemindersView()
            } label: {
                HStack {
                    Text(l10n("islamic.reminders")).foregroundStyle(IslamicRowStyle.primary)
                    Spacer(minLength: FanousScale.spacingSm)
                    Text(reminderSummary).foregroundStyle(IslamicRowStyle.secondary).lineLimit(1)
                }
            }
            .accessibilityIdentifier("islamic-reminders")
            Toggle(l10n("islamic.pause"), isOn: $preferences.pauseAtPrayer)
                .accessibilityIdentifier("islamic-pause")
        } footer: {
            footer(l10n("islamic.pause.footer"))
        }
    }

    private var asrRow: some View {
        #if os(tvOS)
            // A focusable row that cycles, as the TV settings row does: tvOS has no inline segmented control in a form.
            Button {
                preferences.asr = preferences.asr == .standard ? .hanafi : .standard
            } label: {
                HStack {
                    titled(l10n("islamic.asr"), detail: l10n("islamic.asr.help"))
                    Spacer(minLength: FanousScale.spacingSm)
                    Text(l10n("islamic.asr.\(preferences.asr.rawValue)")).foregroundStyle(IslamicRowStyle.secondary)
                }
            }
            .accessibilityIdentifier("islamic-asr")
        #else
            // Titled above, as the day shift is: in a form a segmented picker shows no label of its own.
            VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                Text(l10n("islamic.asr")).foregroundStyle(IslamicRowStyle.primary)
                Picker(l10n("islamic.asr"), selection: $preferences.asr) {
                    ForEach(AsrMethod.allCases, id: \.self) { Text(l10n("islamic.asr.\($0.rawValue)")).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Text(l10n("islamic.asr.help"))
                    .fanousFont(.caption)
                    .foregroundStyle(IslamicRowStyle.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, FanousScale.spacingXs)
            .accessibilityIdentifier("islamic-asr")
        #endif
    }

    private var reminderSummary: String {
        let chosen = Prayer.prayers.filter(preferences.reminders.contains)
        guard !chosen.isEmpty else { return l10n("islamic.reminders.off") }
        return chosen.map { l10n("islamic.prayer.\($0.rawValue)") }.joined(separator: DisplayFormat.separator(l10n.language))
    }

    private var qiblaSection: some View {
        Section {
            Toggle(l10n("islamic.qibla.toggle"), isOn: $preferences.qibla)
                .accessibilityIdentifier("islamic-qibla")
        } header: {
            header("islamic.section.qibla")
        } footer: {
            if let city = preferences.city {
                footer(
                    DisplayFormat.meta(
                        [
                            city.name.value(for: l10n.language, fallback: ""),
                            l10n("islamic.qibla.bearing", DisplayFormat.degrees(city.qiblaDegrees, l10n)),
                        ], l10n.language))
            }
        }
    }

    private var hijriSection: some View {
        Section {
            Toggle(l10n("islamic.hijri.toggle"), isOn: $preferences.hijri)
                .accessibilityIdentifier("islamic-hijri")
            if preferences.hijri { shiftRow }
        } header: {
            header("islamic.section.hijri")
        } footer: {
            if preferences.hijri { footer(l10n("islamic.hijri.shift.footer")) }
        }
    }

    private var shiftRow: some View {
        #if os(tvOS)
            Button {
                preferences.hijriShift = preferences.hijriShift >= 2 ? -2 : preferences.hijriShift + 1
            } label: {
                HStack {
                    Text(l10n("islamic.hijri.shift"))
                    Spacer(minLength: FanousScale.spacingSm)
                    Text(DisplayFormat.signedDays(preferences.hijriShift, l10n.language)).foregroundStyle(
                        IslamicRowStyle.secondary)
                }
            }
            .accessibilityIdentifier("islamic-hijri-shift")
        #else
            VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                Text(l10n("islamic.hijri.shift")).foregroundStyle(IslamicRowStyle.primary)
                Picker(l10n("islamic.hijri.shift"), selection: $preferences.hijriShift) {
                    ForEach(-2...2, id: \.self) { Text(DisplayFormat.signedDays($0, l10n.language)).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            .padding(.vertical, FanousScale.spacingXs)
            .accessibilityIdentifier("islamic-hijri-shift")
        #endif
    }

    private var ramadanSection: some View {
        Section {
            Toggle(l10n("islamic.ramadan.toggle"), isOn: $preferences.ramadanMode)
                .accessibilityIdentifier("islamic-ramadan-toggle")
        } header: {
            header("islamic.section.ramadan")
        } footer: {
            footer(l10n("islamic.ramadan.footer"))
        }
        .id("islamic-ramadan")
    }
}

/// The calculation methods: Automatic (the city's country default) first.
private struct IslamicMethodList: View {
    @Environment(\.l10n) private var l10n
    @State private var selected = "auto"

    var body: some View {
        Form {
            Section {
                ForEach(["auto", "egypt"], id: \.self) { id in
                    Button {
                        selected = id
                    } label: {
                        HStack {
                            Text(id == "auto" ? IslamicPreferences.shared.methodName(l10n) : l10n("islamic.method.\(id)"))
                                .foregroundStyle(IslamicRowStyle.primary)
                            Spacer(minLength: FanousScale.spacingSm)
                            if selected == id { Image(systemName: "checkmark").foregroundStyle(Fanous.link) }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(l10n("islamic.method"))
    }
}

/// One reminder switch per prayer, off until chosen; local notifications on this device only.
private struct PrayerRemindersView: View {
    @Environment(\.l10n) private var l10n
    @Bindable var preferences: IslamicPreferences = .shared

    var body: some View {
        Form {
            Section {
                ForEach(Prayer.prayers, id: \.self) { prayer in
                    Toggle(
                        l10n("islamic.prayer.\(prayer.rawValue)"),
                        isOn: Binding(
                            get: { preferences.reminders.contains(prayer) },
                            set: { on in
                                if on { preferences.reminders.insert(prayer) } else { preferences.reminders.remove(prayer) }
                            }))
                }
            } footer: {
                Text(l10n("islamic.reminders.footer", DisplayFormat.number(10, l10n.language))).foregroundStyle(
                    Fanous.textSecondary)
            }
        }
        .formStyle(.grouped)
        #if os(macOS)
            .toggleStyle(.switch)
        #endif
        .navigationTitle(l10n("islamic.reminders"))
    }
}

/// Row colours: the theme's on iPhone, iPad and Mac. On Apple TV the system's, which turn dark on the white focused
/// row; the theme's light text would vanish on it.
enum IslamicRowStyle {
    #if os(tvOS)
        static let primary = AnyShapeStyle(HierarchicalShapeStyle.primary)
        static let secondary = AnyShapeStyle(HierarchicalShapeStyle.secondary)
    #else
        static let primary = AnyShapeStyle(Fanous.textPrimary)
        static let secondary = AnyShapeStyle(Fanous.textSecondary)
    #endif
}
