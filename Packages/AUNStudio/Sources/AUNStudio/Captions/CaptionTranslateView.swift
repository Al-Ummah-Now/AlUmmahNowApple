import AUNCoreBridge
import AUNDesign
import SwiftUI

/// Translates one version into the languages picked. Each language becomes a new version of its own.
struct CaptionTranslateView: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.dismiss) private var dismiss
    let captions: CaptionsModel
    @State private var sourceID: String
    @State private var chosen: Set<String> = []

    init(captions: CaptionsModel, source: CaptionVersion) {
        self.captions = captions
        _sourceID = State(initialValue: source.id)
    }

    private var source: CaptionVersion? { captions.translationSources.first { $0.id == sourceID } }
    private var choices: CaptionTranslationChoices? { captions.minutes?.translation }
    private var languages: [String] { (choices?.languages ?? []).filter { $0 != source?.language } }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: FanousScale.spacingLg) {
                    Text(l10n("studio.captions.translate.title")).fanousFont(.title).foregroundStyle(Fanous.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    text(l10n("studio.captions.translate.body"), .body)
                    from
                    into
                    if let minutes = captions.minutes {
                        if let note = CaptionsPanel.costNote(minutes, languages: max(chosen.count, 1), l10n) {
                            text(note, .body).accessibilityIdentifier("translate-cost")
                        }
                        if !minutes.canStart { MinutesMeter(minutes: minutes) }
                    }
                    text(l10n("studio.captions.translate.quran"), .caption)
                }
                .padding(FanousScale.spacingXl)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            HStack {
                Spacer()
                Button(l10n("common.cancel")) { dismiss() }
                    .buttonStyle(FanousButtonStyle(.ghost)).keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("translate-cancel")
                Button(l10n("studio.captions.translate.start")) { start() }
                    .buttonStyle(FanousButtonStyle(.primary))
                    .disabled(!canStart)
                    .accessibilityIdentifier("translate-start")
            }
            .padding(FanousScale.spacingLg)
        }
        #if os(macOS)
            .frame(width: 520, height: 560)
        #endif
        .fanousPage()
        .environment(\.layoutDirection, l10n.language.isRTL ? .rightToLeft : .leftToRight)
        // A language can't be translated into itself.
        .onChange(of: sourceID) { chosen.subtract([source?.language ?? ""]) }
    }

    private func text(_ text: String, _ font: FanousTextRole) -> some View {
        Text(text).fanousFont(font).foregroundStyle(Fanous.textSecondary).fixedSize(horizontal: false, vertical: true)
    }

    private var from: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
            Text(l10n("studio.captions.translate.from")).fanousFont(.label).foregroundStyle(Fanous.textPrimary)
            Picker(l10n("studio.captions.translate.from"), selection: $sourceID) {
                ForEach(captions.translationSources) { version in
                    Text(
                        l10n(
                            "studio.captions.version.pair", languageName(version.language, l10n),
                            CaptionWords.title(version, l10n))
                    )
                    .tag(version.id)
                }
            }
            .labelsHidden()
            .accessibilityLabel(l10n("studio.captions.translate.from"))
            .accessibilityIdentifier("translate-source")
        }
    }

    private var into: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
            Text(l10n("studio.captions.translate.into")).fanousFont(.label).foregroundStyle(Fanous.textPrimary)
            ForEach(languages, id: \.self) { code in
                let on = chosen.contains(code)
                Button {
                    if on { chosen.remove(code) } else { chosen.insert(code) }
                } label: {
                    HStack(spacing: FanousScale.spacingMd) {
                        Image(systemName: on ? "checkmark.square.fill" : "square")
                            .foregroundStyle(on ? Fanous.accent : Fanous.textSecondary)
                        Text(languageName(code, l10n)).fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!on && !(choices?.canAdd(code, to: chosen) ?? true))
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier("translate-into-\(code)")
            }
            if let choices, languages.contains(where: { !chosen.contains($0) && !choices.canAdd($0, to: chosen) }) {
                text(l10n("studio.error.captions.languages"), .caption)
            }
        }
    }

    private var canStart: Bool {
        source != nil && !chosen.isEmpty && !captions.busy && captions.minutes?.canStart == true
            && captions.minutes?.minutesNeeded != nil
    }

    private func start() {
        guard let source else { return }
        // In the order shown, so the versions appear in it too.
        let into = languages.filter(chosen.contains)
        Task { if await captions.translate(from: source, into: into) { dismiss() } }
    }
}
