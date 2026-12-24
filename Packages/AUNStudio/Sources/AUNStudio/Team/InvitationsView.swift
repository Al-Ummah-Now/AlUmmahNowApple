import AUNCoreBridge
import AUNDesign
import SwiftUI

/// The channels that invited this person, each with who sent it, the role and what it allows. A role starts only once the
/// invitation is accepted.
struct InvitationsView: View {
    @Environment(\.l10n) private var l10n
    let session: StudioSession
    /// Opens the channel that was joined and closes the page.
    let open: (StudioChannel) -> Void

    private var model: InvitationsModel { session.invitations }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FanousScale.spacingLg) {
                Text(l10n("studio.invitations.description")).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let message = model.message(for: nil) { banner(message) }
                if model.failed {
                    FanousCard {
                        TeamLoadFailure(key: "studio.team.error.invitationsLoadFailed") { Task { await model.load(session) } }
                    }
                }
                if let invitations = model.invitations {
                    if invitations.isEmpty, !model.failed {
                        FanousCard {
                            Text(l10n("studio.invitations.empty")).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
                                .accessibilityIdentifier("invitations-empty")
                        }
                    }
                    ForEach(invitations) { card($0) }
                } else if !model.failed {
                    TeamLoading(text: l10n("studio.invitations.loading"))
                }
            }
            .padding(FanousScale.spacingLg)
            .frame(maxWidth: 820, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .refreshable { await model.load(session) }
        .fanousPage()
        .task {
            model.clearMessage()
            await model.load(session)
        }
    }

    private func text(_ message: InvitationsModel.Message) -> String {
        guard let joined = message.joined else { return l10n(message.key) }
        return l10n(
            message.key, DisplayFormat.isolate(joined.channel.displayName(l10n.language)), TeamText.role(joined.role, l10n))
    }

    private func banner(_ message: InvitationsModel.Message) -> some View {
        FanousCard {
            VStack(alignment: .leading, spacing: FanousScale.spacingMd) {
                TeamNotice(text: text(message), isError: message.isError, identifier: "invitations-message")
                if let id = message.joined?.channel.id, let channel = session.allChannels.first(where: { $0.id == id }) {
                    Button(l10n("studio.invitations.open")) { open(channel) }
                        .buttonStyle(FanousButtonStyle(.secondary))
                        .accessibilityIdentifier("invitations-open")
                }
            }
        }
    }

    private func card(_ invitation: MyChannelInvite) -> some View {
        let channel = invitation.channel
        let name = channel.displayName(l10n.language)
        return FanousCard {
            VStack(alignment: .leading, spacing: FanousScale.spacingMd) {
                HStack(alignment: .top, spacing: FanousScale.spacingMd) {
                    AvatarView(name: name, url: channel.avatarUrl, size: 48).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
                        Text(DisplayFormat.isolate(name)).fanousFont(.title).foregroundStyle(Fanous.textPrimary)
                            .accessibilityAddTraits(.isHeader)
                        if let handle = channel.handle {
                            Text(verbatim: "@\(handle)").fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                                .environment(\.layoutDirection, .leftToRight)
                        }
                        Text(
                            l10n(
                                "studio.invitations.invitedBy",
                                invitation.invitedBy.displayName.map(DisplayFormat.isolate) ?? l10n("studio.team.someone"),
                                TeamText.role(invitation.role, l10n))
                        )
                        .fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                        Text(l10n("studio.team.roleHelp.\(invitation.role.rawValue)")).fanousFont(.body)
                            .foregroundStyle(Fanous.textSecondary)
                        Text(TeamText.expires(invitation.expiresAt, l10n)).fanousFont(.caption)
                            .foregroundStyle(Fanous.textSecondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                if let message = model.message(for: invitation.id) {
                    TeamNotice(text: text(message), isError: message.isError, identifier: "invitations-message")
                }
            }
        } actions: {
            Button(l10n("studio.invitations.decline")) { answer(invitation, accept: false) }
                .buttonStyle(FanousButtonStyle(.secondary))
                .accessibilityLabel("\(l10n("studio.invitations.decline")), \(name)")
                .accessibilityIdentifier("invitation-decline-\(invitation.id)")
            Button(l10n("studio.invitations.accept")) { answer(invitation, accept: true) }
                .buttonStyle(FanousButtonStyle(.primary))
                .accessibilityLabel("\(l10n("studio.invitations.accept")), \(name)")
                .accessibilityIdentifier("invitation-accept-\(invitation.id)")
        }
        .disabled(model.busy != nil)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("invitation-\(invitation.id)")
    }

    private func answer(_ invitation: MyChannelInvite, accept: Bool) {
        Task { await model.answer(invitation, accept: accept, in: session) }
    }
}
