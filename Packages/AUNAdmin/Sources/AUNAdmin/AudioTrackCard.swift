import AUNCoreBridge
import AUNDesign
import AUNPlayer
import SwiftUI

/// An extra audio track that waits for a decision: what it is, and a player for the sound alone.
struct AudioTrackCard: View {
    @Environment(\.l10n) private var l10n
    /// Nil when the server could not say which track it is; the sound may still play.
    let track: ReviewTrack?
    let duration: Double?
    let player: PlayerController
    let retry: () -> Void

    /// "Français · French · Dub"; the language only when the creator's name for the track does not say it.
    static func line(_ track: ReviewTrack, _ l10n: L10n) -> String {
        let language =
            AdminText.optional("videoLanguage.\(track.language)", l10n)
            ?? l10n.language.locale.localizedString(forLanguageCode: track.language)
        return DisplayFormat.meta(
            [
                track.label, language?.caseInsensitiveCompare(track.label) == .orderedSame ? nil : language,
                AdminText.optional("admin.audio.kind.\(track.kind)", l10n),
            ], l10n.language)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
            Text(l10n("admin.audio.title")).fanousFont(.label).foregroundStyle(Fanous.textSecondary)
                .accessibilityAddTraits(.isHeader)
            if let track {
                Text(Self.line(track, l10n)).fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                    .accessibilityIdentifier("audio-track")
            }
            if player.phase == .failed {
                Text(l10n("admin.audio.failed")).fanousFont(.label).foregroundStyle(Fanous.errorText)
                    .accessibilityIdentifier("audio-failed")
                Button(l10n("common.retry"), action: retry).buttonStyle(FanousButtonStyle(.secondary))
                    .accessibilityIdentifier("audio-retry")
            } else {
                AudioControls(controller: player, knownDuration: duration)
            }
            Text(l10n("admin.audio.hint")).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(FanousScale.spacingLg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fanousMaterial(.card) { .rounded($0.md) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("audio-card")
    }
}
