import AUNCoreBridge
import AUNDesign
import SwiftUI

/// Card content shared by phone, tablet, desktop and TV: the web's `.video-card`, a lifted thumbnail over plain text.
/// The title and meta lines sit in fixed line boxes, so a card is the same height in English and Arabic.
struct VideoCardContent: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let video: Video
    var lifted = false
    /// Off where the page puts its own meta line under the card (Up next, whose channel name is a link).
    var showsMeta = true
    /// On Apple TV, the live cards' text size, for a row that mixes the two kinds.
    var matchesLiveCards = false

    private func role(_ base: FanousTextRole) -> FanousTextRole {
        #if os(tvOS)
            matchesLiveCards ? .tvBody : base
        #else
            base
        #endif
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ThumbnailImage(url: video.thumbnailURL, lifted: lifted)
                .overlay(alignment: .bottomTrailing) {
                    if let duration = video.durationSeconds {
                        DurationBadge(DisplayFormat.duration(duration, l10n.language)).padding(6)
                    }
                }
            VStack(alignment: .leading, spacing: 3) {
                if dynamicTypeSize.isAccessibilitySize {
                    Text(video.displayTitle(l10n.language))
                        .fanousFont(role(.label))
                        .fontWeight(.semibold)
                        .foregroundStyle(Fanous.part(\.cardVideoTitle))
                        .multilineTextAlignment(.leading)
                } else {
                    Text(video.displayTitle(l10n.language))
                        .fanousFont(role(.label))
                        .fontWeight(.semibold)
                        .foregroundStyle(Fanous.part(\.cardVideoTitle))
                        .multilineTextAlignment(.leading)
                        .fanousLineBox(role(.label), lines: 2)
                }
                if showsMeta { metadata }
            }
            .padding(.horizontal, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var metadata: some View {
        VStack(alignment: .leading, spacing: 0) {
            let credits = video.credits(l10n.language)
            if !credits.isEmpty {
                CardCredit(channels: credits)
            } else if let channel = video.displayChannelName(l10n.language), !channel.isEmpty {
                Text(DisplayFormat.meta([channel], l10n.language))
            }
            VideoStatsText(video: video)
        }
        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .fanousFont(role(.caption))
        .foregroundStyle(Fanous.part(\.cardVideoMeta))
    }
}

/// A video's views, then its date, wherever a viewer sees it (`DisplayFormat.viewerStats`); nothing when both are unknown.
struct VideoStatsText: View {
    @Environment(\.l10n) private var l10n
    let video: Video

    var body: some View {
        if let stats = DisplayFormat.viewerStats(video, l10n) { Text(stats) }
    }
}

/// A card that lifts and shows the thumbnail edge while pressed, as the web does on hover and focus.
struct VideoCardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .offset(y: configuration.isPressed ? -2 : 0)
            .animation(.easeOut(duration: FanousScale.durationStandard), value: configuration.isPressed)
    }
}

extension View {
    @ViewBuilder func accessibilityFocused(optional binding: AccessibilityFocusState<Bool>.Binding?) -> some View {
        if let binding { accessibilityFocused(binding) } else { self }
    }
}

struct RailHeader: View {
    @Environment(\.l10n) private var l10n
    let rail: HomeRail

    private var title: String {
        guard let label = rail.rankingLabel else { return l10n(rail.kind.titleKey) }
        if label == "top" { return l10n("viewer.rail.top", rail.categoryLabel?.value(for: l10n.language, fallback: "") ?? "") }
        return l10n("viewer.rail." + label)
    }

    var body: some View {
        Text(title)
            .fanousFont(.title)
            .fontWeight(.bold)
            .foregroundStyle(Fanous.textPrimary)
            .fanousLineBox(.title)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Language, appearance, diagnostics and support, available from the viewer header.
struct SettingsMenu: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.l10n) private var l10n
    @State private var showingSettings = false
    @State private var openBlockedListAfterDismissal = false
    let environment: AppEnvironment
    var telemetry: any TelemetryServicing = NullTelemetryService.shared
    var onOpenBlockedList: (() -> Void)?

    var body: some View {
        #if os(iOS)
            Button {
                showingSettings = true
            } label: {
                settingsLabel
            }
            .accessibilityIdentifier("settings-menu")
            .popover(isPresented: $showingSettings) {
                SettingsPopover {
                    ForEach(LanguageChoice.allCases, id: \.self) { choice in
                        Button {
                            settings.languageChoice = choice
                            showingSettings = false
                        } label: {
                            SettingsPopoverRow(
                                choice.title(device: settings.deviceLanguage, l10n),
                                symbol: settings.languageChoice == choice ? "checkmark" : nil)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(settings.languageChoice == choice ? .isSelected : [])
                        .accessibilityIdentifier("language-\(choice.rawValue)")
                    }
                    Divider()
                    ForEach(AppTheme.allCases, id: \.self) { theme in
                        Button {
                            settings.theme = theme
                            showingSettings = false
                        } label: {
                            SettingsPopoverRow(
                                l10n("theme.\(theme.rawValue)"),
                                symbol: settings.theme == theme ? "checkmark" : nil)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(settings.theme == theme ? .isSelected : [])
                    }
                    Divider()
                    DiagnosticsConsentView(telemetry: telemetry, identifier: "settings-diagnostics")
                        .padding(.vertical, FanousScale.spacingSm)
                    supportLinks
                }
                .fanousMenuPanel()
                .onDisappear {
                    if openBlockedListAfterDismissal {
                        openBlockedListAfterDismissal = false
                        onOpenBlockedList?()
                    }
                }
            }
        #else
            @Bindable var settings = settings
            Menu {
                Picker(l10n("common.language"), selection: $settings.languageChoice) {
                    ForEach(LanguageChoice.allCases, id: \.self) { choice in
                        Text(choice.title(device: settings.deviceLanguage, l10n)).tag(choice)
                    }
                }
                Picker(l10n("common.theme"), selection: $settings.theme) {
                    ForEach(AppTheme.allCases, id: \.self) { theme in
                        Text(l10n("theme.\(theme.rawValue)")).tag(theme)
                    }
                }
                Divider()
                Button {
                    showingSettings = true
                } label: {
                    Label(
                        l10n("diagnostics.toggle") + ": "
                            + l10n(settings.telemetryEnabled ? "diagnostics.on" : "diagnostics.off"),
                        systemImage: "waveform.path.ecg")
                }
                .accessibilityIdentifier("settings-diagnostics-open")
                supportLinks
            } label: {
                settingsLabel
            }
            .accessibilityIdentifier("settings-menu")
            .sheet(isPresented: $showingSettings) {
                DiagnosticsConsentSheet(telemetry: telemetry, identifier: "settings-diagnostics")
            }
        #endif
    }

    private var settingsLabel: some View {
        Image(systemName: "gearshape")
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(Fanous.part(\.navIcon))
            .accessibilityLabel(l10n("common.settings"))
    }

    @ViewBuilder private var supportLinks: some View {
        if let onOpenBlockedList {
            Divider()
            Button {
                #if os(iOS)
                    // The root owns the sheet so rebuilding Home during an unblock does not dismiss it.
                    openBlockedListAfterDismissal = true
                    showingSettings = false
                #else
                    onOpenBlockedList()
                #endif
            } label: {
                menuLabel("safety.blockedList.title", symbol: "hand.raised.slash")
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("settings-blocked-list")
        }
        Divider()
        Link(destination: AUNSupportLinks.help(language: l10n.language.rawValue, environment: environment)) {
            menuLabel("common.help", symbol: "questionmark.circle")
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("settings-help")
        Link(destination: AUNSupportLinks.contact(language: l10n.language.rawValue, environment: environment)) {
            menuLabel("common.contact", symbol: "envelope")
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("settings-contact")
        Link(destination: AUNSupportLinks.privacy(language: l10n.language.rawValue, environment: environment)) {
            menuLabel("common.privacyPolicy", symbol: "hand.raised")
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("settings-privacy")
        Link(destination: AUNSupportLinks.terms(language: l10n.language.rawValue, environment: environment)) {
            menuLabel("common.termsOfService", symbol: "doc.text")
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("settings-terms")
    }

    @ViewBuilder private func menuLabel(_ key: String, symbol: String) -> some View {
        #if os(iOS)
            SettingsPopoverRow(l10n(key), symbol: symbol)
        #else
            Label(l10n(key), systemImage: symbol)
        #endif
    }
}

extension [HomeRail] {
    /// The cards a rail shows under the hero: the hero is the first rail's first video, so that rail starts with the next.
    func cards(of rail: HomeRail) -> [Video] {
        rail.id == first?.id ? [Video](rail.videos.dropFirst()) : rail.videos
    }
}
