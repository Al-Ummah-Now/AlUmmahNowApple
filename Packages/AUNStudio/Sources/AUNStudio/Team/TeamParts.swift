import AUNCoreBridge
import AUNDesign
import SwiftUI

/// What the server said about a change, under the control that asked for it and read out by VoiceOver.
struct TeamNotice: View {
    let text: String
    let isError: Bool
    let identifier: String

    var body: some View {
        Label {
            Text(text).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: isError ? "exclamationmark.circle" : "checkmark.circle").accessibilityHidden(true)
        }
        .fanousFont(.body)
        .foregroundStyle(isError ? Fanous.errorText : Fanous.successText)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(identifier)
        .onChange(of: text, initial: true) { _, text in AccessibilityNotification.Announcement(text).post() }
    }
}

/// A role to choose: the roles this person may give, by name.
struct RoleMenu: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.fanous) private var theme
    let label: String
    let roles: [StudioChannel.Role]
    let role: StudioChannel.Role
    let identifier: String
    let choose: (StudioChannel.Role) -> Void

    var body: some View {
        Menu {
            Picker(label, selection: Binding(get: { role }, set: choose)) {
                ForEach(roles, id: \.self) { Text(TeamText.role($0, l10n)).tag($0) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            let shape = FanousShape.rounded(theme.radius.lg)
            HStack(spacing: FanousScale.spacingSm) {
                Text(TeamText.role(role, l10n)).fanousFont(.body)
                Image(systemName: "chevron.down").font(.system(size: 13, weight: .semibold)).accessibilityHidden(true)
            }
            .foregroundStyle(Fanous.part(\.formInputText))
            .padding(.horizontal, FanousScale.spacingMd)
            .frame(minHeight: 44)
            .background(Fanous.part(\.formInputBg), in: shape)
            .overlay { shape.strokeBorder(Fanous.part(\.formInputBorder), lineWidth: 1) }
            .contentShape(shape)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(label)
        .accessibilityValue(TeamText.role(role, l10n))
        .accessibilityIdentifier(identifier)
    }
}

/// A row's text with its controls beside it, or under it at the trailing end when the width or the text size leaves no room.
struct TeamRow<Main: View, Controls: View>: View {
    @ViewBuilder let main: Main
    @ViewBuilder let controls: Controls

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: FanousScale.spacingMd) {
                main
                Spacer(minLength: FanousScale.spacingSm)
                controls
            }
            VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                main
                FlowLayout { controls }.frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A failed read: what happened, and Try again.
struct TeamLoadFailure: View {
    @Environment(\.l10n) private var l10n
    let key: String
    let retry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingMd) {
            Text(l10n(key)).fanousFont(.body).foregroundStyle(Fanous.errorText).accessibilityIdentifier("team-load-error")
            Button(l10n("common.retry"), action: retry).buttonStyle(FanousButtonStyle(.primary))
                .accessibilityIdentifier("retry")
        }
    }
}

struct TeamLoading: View {
    let text: String

    var body: some View {
        HStack(spacing: FanousScale.spacingSm) {
            ProgressView().controlSize(.small).accessibilityHidden(true)
            Text(text).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A card's title and its rows, a divider between each two.
struct TeamCard<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        FanousCard {
            VStack(alignment: .leading, spacing: FanousScale.spacingMd) {
                Text(title).fanousFont(.title).foregroundStyle(Fanous.textPrimary).accessibilityAddTraits(.isHeader)
                content
            }
        }
    }
}
