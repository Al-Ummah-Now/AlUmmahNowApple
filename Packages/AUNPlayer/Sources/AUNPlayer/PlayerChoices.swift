import AUNCoreBridge
import AUNDesign
import SwiftUI

/// The qualities of what plays, the one in use ticked, for a menu.
public struct QualityChoices: View {
    @Environment(\.l10n) private var l10n
    let controller: PlayerController

    public init(controller: PlayerController) { self.controller = controller }

    public var body: some View {
        ForEach(controller.qualityOptions, id: \.self) { option in
            Toggle(
                option.label(l10n),
                isOn: Binding(get: { controller.quality == option }, set: { _ in controller.setQuality(option) }))
        }
    }
}

/// The subtitles of what plays, and none, for a menu; with Arabic ones, their font too.
public struct SubtitleChoices: View {
    @Environment(\.l10n) private var l10n
    let controller: PlayerController

    public init(controller: PlayerController) { self.controller = controller }

    public var body: some View {
        Toggle(
            l10n("player.subtitles.off"),
            isOn: Binding(get: { controller.selectedSubtitleID == nil }, set: { _ in controller.selectSubtitle(id: nil) })
        )
        ForEach(controller.item?.subtitles ?? []) { track in
            Toggle(
                track.label,
                isOn: Binding(
                    get: { controller.selectedSubtitleID == track.id },
                    set: { _ in controller.selectSubtitle(id: track.id) }))
        }
        if controller.hasArabicSubtitles { captionFontSection }
    }

    private var captionFontSection: some View {
        Section(l10n("player.captionFont")) {
            Toggle(
                l10n("player.captionFont.usual"),
                isOn: Binding(
                    get: { !CaptionFont.shared.addsVowelMarks }, set: { _ in CaptionFont.shared.addsVowelMarks = false }))
            Toggle(
                isOn: Binding(
                    get: { CaptionFont.shared.addsVowelMarks }, set: { _ in CaptionFont.shared.addsVowelMarks = true })
            ) {
                // A menu shows the second text as a line under the first
                Text(l10n("player.captionFont.vowelMarks"))
                Text(l10n("player.captionFont.vowelMarks.note"))
            }
        }
    }
}
