import AUNCoreBridge
import AUNDesign
import SwiftUI

private struct LiveChatLine: View {
    @Environment(\.fanous) private var theme
    let message: LiveChatMessage
    /// Over the picture: the player's colours.
    let isOverlay: Bool
    @ScaledMetric(relativeTo: .caption) private var side: CGFloat = 28

    var body: some View {
        HStack(alignment: .top, spacing: FanousScale.spacingSm) {
            Text(message.authorName.prefix(1)).fanousFont(.caption).fontWeight(.semibold)
                .foregroundStyle(Fanous.initialText)
                .frame(width: side, height: side)
                .background(Fanous.initialFill, in: Circle())
                .overlay { Circle().strokeBorder(Fanous.initialEdge, lineWidth: 1) }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(message.authorName).fanousFont(.caption)
                    .foregroundStyle(isOverlay ? AnyShapeStyle(Color(theme.player.dim)) : AnyShapeStyle(Fanous.textSecondary))
                Text(message.text).fanousFont(.label)
                    .foregroundStyle(isOverlay ? AnyShapeStyle(Color(theme.player.icon)) : AnyShapeStyle(Fanous.textPrimary))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The newest messages over the picture.
struct LiveChatBubbles: View {
    @Environment(\.fanous) private var theme
    let messages: [LiveChatMessage]
    var limit = 3

    var body: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
            ForEach(messages.suffix(limit)) { message in
                LiveChatLine(message: message, isOverlay: true)
                    .padding(FanousScale.spacingSm)
                    .padding(.trailing, FanousScale.spacingXs)
                    .fanousLayers(theme.player.pill, shape: .rounded(theme.radius.lg))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live-chat-bubbles")
    }
}

/// The whole chat, and the field to write to viewers.
struct LiveChatPanel: View {
    @Environment(\.l10n) private var l10n
    @Bindable var model: LiveStudioModel

    var body: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingMd) {
            Text(l10n("live.chat")).fanousFont(.title).foregroundStyle(Fanous.textPrimary).accessibilityAddTraits(.isHeader)
            ScrollView {
                VStack(alignment: .leading, spacing: FanousScale.spacingLg) {
                    if model.messages.isEmpty {
                        Text(l10n("live.chat.empty")).fanousFont(.label).foregroundStyle(Fanous.textSecondary)
                    }
                    ForEach(model.messages) { LiveChatLine(message: $0, isOverlay: false) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .defaultScrollAnchor(model.messages.count > 6 ? .bottom : .top)
            .frame(maxHeight: .infinity)
            if let problem = model.chatProblem {
                Text(l10n(problem)).fanousFont(.caption).foregroundStyle(Fanous.errorText)
                    .accessibilityIdentifier("live-chat-problem")
            }
            if model.canPost { composer }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live-chat")
    }

    private var composer: some View {
        HStack(spacing: FanousScale.spacingSm) {
            TextField(
                l10n("studio.live.chat.write"), text: $model.reply, prompt: fanousPrompt(l10n("studio.live.chat.write"))
            )
            .textFieldStyle(.plain)
            .fanousFieldFont(.body).foregroundStyle(Fanous.part(\.formInputText))
            .fanousFieldAlignment()
            .submitLabel(.send)
            .onSubmit(send)
            .fanousFieldBox()
            .accessibilityIdentifier("live-chat-field")
            Button(action: send) {
                Image(systemName: "paperplane").flipsForRightToLeftLayoutDirection(true)
            }
            .buttonStyle(FanousButtonStyle(.primary))
            .disabled(LiveDraft.isBlank(model.reply) || model.isSending)
            .accessibilityLabel(l10n("studio.live.chat.send"))
            .accessibilityIdentifier("live-chat-send")
        }
    }

    private func send() { Task { await model.sendReply() } }
}
