import AUNCoreBridge
import SwiftUI

#if os(iOS) || os(macOS)
    /// The switch of the notices about collaborations: it covers those in the bell and on the device. Nothing where the
    /// server has no such setting.
    struct CollaborationNoticesCard: View {
        @Environment(\.l10n) private var l10n
        @Binding var isOn: Bool?
        let service: any NotificationsServicing

        var body: some View {
            if let on = isOn {
                Toggle(isOn: Binding(get: { on }, set: { save($0) })) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(l10n("viewer.notifications.collaborations")).fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                        Text(l10n("viewer.notifications.collaborations.hint")).fanousFont(.caption)
                            .foregroundStyle(Fanous.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch)
                .padding(FanousScale.spacingLg)
                .fanousMaterial(.card) { .rounded($0.lg) }
                .accessibilityIdentifier("notifications-collaborations-toggle")
            }
        }

        private func save(_ on: Bool) {
            let previous = isOn
            isOn = on
            Task {
                do {
                    isOn = try await service.setCollaborationNotices(on)
                } catch {
                    isOn = previous
                }
            }
        }
    }

    extension NotificationsSheetView {
        /// The sentence of a notice about a collaboration; nil for every other notice, or where a name is missing.
        static func formattedCollaborationMessage(key: String, p: FormattedParams, l10n: L10n) -> String? {
            guard key.hasPrefix("collaboration"), !p.channel.isEmpty, !p.video.isEmpty else { return nil }
            let message = "notifications.item.\(key).msg"
            switch key {
            case "collaborationInvited" where !p.ownerChannel.isEmpty, "collaborationRemoved" where !p.ownerChannel.isEmpty:
                return l10n(message, p.ownerChannel, p.channel, p.video)
            case "collaborationFileReplaced" where !p.ownerChannel.isEmpty,
                "collaborationAudienceChanged" where !p.ownerChannel.isEmpty:
                return l10n(message, p.ownerChannel, p.video, p.channel)
            case "collaborationAccepted", "collaborationDeclined", "collaborationWithdrawn", "collaborationCancelledByTeam":
                return l10n(message, p.channel, p.video)
            case "collaborationRemovedByTeam" where !p.reason.isEmpty:
                return l10n(message, p.channel, p.video, p.reason)
            case "collaborationTakenDown":
                return l10n(message, p.video, p.channel)
            default: return nil
            }
        }
    }
#endif
