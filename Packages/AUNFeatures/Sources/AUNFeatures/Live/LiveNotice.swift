import AUNCoreBridge
import AUNDesign
import SwiftUI

/// In place of the player: what is coming, over, or cancelled.
struct LiveNotice: View {
    @Environment(\.l10n) private var l10n
    let content: LiveContent
    let untilStart: Double?

    private var isPremiere: Bool { content.timed.state.kind == .premiere }
    private var start: Date? { content.timed.state.scheduledStart ?? content.stream.scheduledStart }

    var body: some View {
        VStack(spacing: FanousScale.spacingMd) {
            switch content.mode {
            case .soon:
                countdown
                Text(l10n(isPremiere ? "live.premiere.together" : "live.soon.body")).liveFont(.body)
                    .foregroundStyle(Fanous.textSecondary)
                if let start {
                    Text(l10n("live.scheduledFor", DisplayFormat.dateTime(start, l10n.language))).liveFont(.body)
                        .foregroundStyle(Fanous.textSecondary)
                }
            case .cancelled: headline(l10n(isPremiere ? "live.premiere.cancelled" : "live.cancelled"))
            default:
                headline(l10n(isPremiere ? "live.premiere.ended" : "live.ended"))
                if !isPremiere { Text(l10n("live.recordingPreparing")).liveFont(.body).foregroundStyle(Fanous.textSecondary) }
            }
        }
        .multilineTextAlignment(.center)
        .padding()
        .frame(maxWidth: .infinity, minHeight: 200)
        .fanousMaterial(.card) { .rounded($0.lg) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live-notice")
    }

    @ViewBuilder private var countdown: some View {
        if !isPremiere {
            headline(l10n("live.soon"))
        } else if let untilStart, untilStart > 0 {
            if untilStart >= 86_400 {
                let days = Int(untilStart / 86_400)
                headline(
                    l10n(
                        "live.premiere.inDays.\(DisplayFormat.pluralCategory(days, l10n.language))",
                        DisplayFormat.number(days, l10n.language)))
            } else {
                Text(l10n("live.premiere.in")).liveFont(.body).foregroundStyle(Fanous.textSecondary)
                Text(DisplayFormat.duration(untilStart.rounded(.up), l10n.language))
                    .liveFont(.title, tvRole: .tvHero).fontWeight(.bold).monospacedDigit()
                    .foregroundStyle(Fanous.textPrimary)
                    .environment(\.layoutDirection, .leftToRight)
                    .accessibilityIdentifier("live-countdown")
            }
        } else {
            headline(l10n("live.premiere.starting"))
        }
    }

    private func headline(_ text: String) -> some View {
        Text(text).liveFont(.headline, tvRole: .tvHero).foregroundStyle(Fanous.textPrimary)
    }
}
