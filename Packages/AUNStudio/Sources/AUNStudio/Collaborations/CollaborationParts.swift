import AUNAccount
import AUNCoreBridge
import AUNDesign
import SwiftUI

/// "Quran Study Circle invited you", with the channel's picture.
struct CollaborationChannelLine: View {
    @Environment(\.l10n) private var l10n
    let channel: CollaborationChannel
    /// An L10n key with a place for the name.
    let key: String

    var body: some View {
        let name = channel.displayName(l10n.language)
        // A channel that is gone or hidden comes without a name.
        if !name.isEmpty {
            HStack(spacing: FanousScale.spacingSm) {
                AvatarView(name: name, url: channel.avatarURL, size: 28, ring: false)
                Text(l10n(key, DisplayFormat.isolate(name))).fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                    .lineLimit(2)
            }
        }
    }
}

/// How far an invitation is: always an icon and a word, never the colour alone.
struct CollaboratorStateChip: View {
    @Environment(\.l10n) private var l10n
    let state: CollaboratorRow.State

    private var icon: String {
        switch state {
        case .new: "paperplane"
        case .waiting, .expired: "clock"
        case .accepted: "checkmark"
        case .declined, .refused: "xmark"
        case .withdrawn: "rectangle.portrait.and.arrow.right"
        }
    }

    private var tint: AnyShapeStyle? {
        switch state {
        case .accepted: AnyShapeStyle(Fanous.successText)
        case .waiting: AnyShapeStyle(Fanous.accent)
        case .refused: AnyShapeStyle(Fanous.errorText)
        case .new, .declined, .expired, .withdrawn: nil
        }
    }

    var body: some View {
        // Not a Label: a form on iPhone and iPad gives a label's icon a column of its own, and the word had no room left.
        HStack(spacing: FanousScale.spacingXs) {
            Image(systemName: icon).accessibilityHidden(true)
            Text(l10n("studio.collab.states.\(state.rawValue)"))
        }
        .fanousFont(.caption).fontWeight(.medium)
        .foregroundStyle(tint ?? (state == .new ? AnyShapeStyle(Fanous.textPrimary) : AnyShapeStyle(Fanous.textSecondary)))
        .lineLimit(1)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background {
            if let tint {
                Capsule().fill(tint.opacity(0.16))
            } else {
                Capsule().strokeBorder(Fanous.outline, lineWidth: 1)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("collab-state-\(state.rawValue)")
    }
}

/// A count in the notifications' red.
struct CollaborationCount: View {
    @Environment(\.l10n) private var l10n
    let count: Int

    var body: some View {
        Text(DisplayFormat.number(count, l10n.language))
            .font(.system(size: 12, weight: .bold)).monospacedDigit()
            .foregroundStyle(Fanous.onBadge)
            .padding(.horizontal, 6)
            .frame(minWidth: 20, minHeight: 20)
            .background(Capsule().fill(Fanous.badge))
            .accessibilityHidden(true)
    }
}
