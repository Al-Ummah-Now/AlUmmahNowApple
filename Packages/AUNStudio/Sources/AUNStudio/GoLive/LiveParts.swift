import AUNCoreBridge
import AUNDesign
import SwiftUI

// What the live pages on iPhone, iPad and Mac are made of. Everything over the camera's picture uses the player's
// colours, which are dark in every theme and mode.

/// A label over the picture.
struct LivePill<Content: View>: View {
    @Environment(\.fanous) private var theme
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: FanousScale.spacingSm) { content }
            .fanousFont(.label).fontWeight(.semibold)
            .foregroundStyle(Color(theme.player.icon))
            .padding(.horizontal, FanousScale.spacingMd)
            .padding(.vertical, FanousScale.spacingXs)
            .frame(minHeight: 32)
            .fanousLayers(theme.player.pill, shape: .rounded(16))
    }
}

/// LIVE and the time on air.
struct LiveTimePill: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.fanous) private var theme
    let model: LiveStudioModel

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let time = DisplayFormat.duration(model.elapsed(at: context.date), l10n.language)
            HStack(spacing: FanousScale.spacingSm) {
                Text(l10n("studio.live.badge"))
                Text(time).monospacedDigit()
            }
            .fanousFont(.label).fontWeight(.semibold)
            .foregroundStyle(Color(theme.player.liveText))
            .padding(.horizontal, FanousScale.spacingMd)
            .padding(.vertical, FanousScale.spacingXs)
            .frame(minHeight: 32)
            .background(Color(theme.player.live), in: Capsule())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(l10n("studio.live.time.label", time))
        }
        .accessibilityIdentifier("live-time")
    }
}

struct LiveViewersPill: View {
    @Environment(\.l10n) private var l10n
    let viewers: Int

    var body: some View {
        let count = DisplayFormat.count(viewers, l10n.language)
        LivePill {
            Image(systemName: "eye")
            Text(count).monospacedDigit()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(l10n("live.watching", count))
        .accessibilityIdentifier("live-viewers")
    }
}

/// How the sending goes: a pill while it is good, a banner with what it means for viewers when it is not.
struct LiveConnectionView: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.fanous) private var theme
    let connection: LiveStudioModel.Connection

    var body: some View {
        if let text = Self.text(connection) {
            HStack(spacing: FanousScale.spacingMd) {
                Image(systemName: icon).foregroundStyle(Color(theme.player.accent)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: FanousScale.spacingXxs) {
                    Text(l10n(text.title)).fanousFont(.label).fontWeight(.semibold).foregroundStyle(Color(theme.player.icon))
                    Text(l10n(text.body)).fanousFont(.caption).foregroundStyle(Color(theme.player.dim))
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(FanousScale.spacingMd)
            .frame(maxWidth: 480, alignment: .leading)
            .fanousLayers(theme.player.pill, shape: .rounded(theme.radius.lg))
            .overlay { FanousShape.rounded(theme.radius.lg).strokeBorder(Color(theme.player.accent), lineWidth: 1) }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("live-connection")
            .onAppear { AccessibilityNotification.Announcement(l10n(text.title)).post() }
        } else {
            LivePill {
                Image(systemName: "cellularbars").foregroundStyle(Color(theme.player.accent)).accessibilityHidden(true)
                Text(l10n("studio.live.connection.good"))
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("live-connection")
        }
    }

    private var icon: String {
        switch connection {
        case .good, .weak: "cellularbars"
        case .reconnecting: "wifi.exclamationmark"
        case .paused: "pause.circle"
        }
    }

    /// nil while there is nothing to explain.
    static func text(_ connection: LiveStudioModel.Connection) -> (title: String, body: String)? {
        switch connection {
        case .good: nil
        case .weak: ("studio.live.connection.weak", "studio.live.connection.weak.body")
        case .reconnecting: ("studio.live.connection.reconnecting", "studio.live.connection.reconnecting.body")
        case .paused(.appInBackground): ("studio.live.paused", "studio.live.paused.background")
        case .paused(.inUseElsewhere): ("studio.live.paused", "studio.live.paused.inUse")
        case .paused(.cameraUnavailable): ("studio.live.paused", "studio.live.paused.camera")
        }
    }

    /// One word, for the Mac's row of numbers.
    static func word(_ connection: LiveStudioModel.Connection) -> String {
        switch connection {
        case .good: "studio.live.connection.word.good"
        case .weak: "studio.live.connection.word.weak"
        case .reconnecting: "studio.live.connection.reconnecting"
        case .paused: "studio.live.paused"
        }
    }
}

/// A round button over the picture, with its name under it when there is one to show.
struct LiveRoundButton: View {
    @Environment(\.fanous) private var theme
    let icon: String
    let label: String
    var showsLabel = true
    var isOn = false
    let action: () -> Void
    @ScaledMetric(relativeTo: .body) private var size: CGFloat = 52

    var body: some View {
        let side = min(size, 72)
        Button(action: action) {
            VStack(spacing: FanousScale.spacingXs) {
                Image(systemName: icon)
                    .font(.system(size: side * 0.38, weight: .medium))
                    .foregroundStyle(Color(isOn ? theme.player.tipText : theme.player.icon))
                    .frame(width: showsLabel ? side : 44, height: showsLabel ? side : 44)
                    .fanousLayers(isOn ? theme.player.tipBg : theme.player.pill, shape: .circle)
                if showsLabel {
                    Text(label).fanousFont(.caption).fontWeight(.semibold).foregroundStyle(Color(theme.player.icon))
                        .lineLimit(2).multilineTextAlignment(.center)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// The red button that ends something.
struct LiveDestructiveButtonStyle: ButtonStyle {
    @Environment(\.fanous) private var theme
    @Environment(\.isEnabled) private var isEnabled
    var isCapsule = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .fanousFont(.label).fontWeight(.semibold)
            .foregroundStyle(Fanous.onBadge)
            .padding(.horizontal, 18)
            .padding(.vertical, FanousScale.spacingSm)
            .frame(minHeight: 44)
            .background(Fanous.badge, in: FanousShape.rounded(isCapsule ? 22 : theme.radius.pill))
            .opacity(configuration.isPressed || !isEnabled ? 0.7 : 1)
            .contentShape(Rectangle())
    }
}

// MARK: Form

/// A choice as a field: its icon, the value and a chevron.
struct LiveMenuField<Content: View>: View {
    @Environment(\.fanous) private var theme
    let title: String
    let icon: String
    let value: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
            Text(title).fanousFont(.caption).foregroundStyle(Fanous.textSecondary).accessibilityHidden(true)
            Menu {
                content
            } label: {
                HStack(spacing: FanousScale.spacingSm) {
                    Image(systemName: icon).foregroundStyle(Fanous.accent)
                    Text(value).fanousFont(.body).foregroundStyle(Fanous.part(\.formInputText))
                        .multilineTextAlignment(.leading).lineLimit(2)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down").font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Fanous.part(\.formInputText))
                }
                .liveField()
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .accessibilityLabel(title)
            .accessibilityValue(value)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension View {
    /// The box of a form field.
    func liveField() -> some View { modifier(LiveFieldBox()) }
}

private struct LiveFieldBox: ViewModifier {
    @Environment(\.fanous) private var theme

    func body(content: Content) -> some View {
        let shape = FanousShape.rounded(theme.radius.lg)
        content
            .padding(.horizontal, FanousScale.spacingMd)
            .padding(.vertical, FanousScale.spacingSm)
            .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
            .background(Fanous.part(\.formInputBg), in: shape)
            .overlay { shape.strokeBorder(Fanous.part(\.formInputBorder), lineWidth: 1) }
            .contentShape(shape)
    }
}

struct LiveTitleField: View {
    @Environment(\.l10n) private var l10n
    @Bindable var model: LiveStudioModel

    var body: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
            Text(l10n("studio.live.field.title")).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                .accessibilityHidden(true)
            TextField(l10n("studio.live.field.title"), text: $model.draft.title, prompt: Text(verbatim: ""))
                .textFieldStyle(.plain)
                .fanousFieldFont(.body).foregroundStyle(Fanous.part(\.formInputText))
                .fanousFieldAlignment()
                .submitLabel(.done)
                .liveField()
                .accessibilityIdentifier("live-title")
                .onChange(of: model.draft.title) { _, _ in model.titleChanged() }
            if model.isTitleMissing {
                Text(l10n("studio.live.titleRequired")).fanousFont(.caption).foregroundStyle(Fanous.errorText)
                    .accessibilityIdentifier("live-title-missing")
            }
        }
    }
}

struct LiveAudienceField: View {
    @Environment(\.l10n) private var l10n
    @Bindable var model: LiveStudioModel

    var body: some View {
        LiveMenuField(
            title: l10n("studio.live.field.audience"), icon: model.draft.isPrivate ? "lock" : "globe",
            value: l10n(model.draft.isPrivate ? "visibility.private" : "visibility.public")
        ) {
            Picker(l10n("studio.live.field.audience"), selection: $model.draft.isPrivate) {
                Text(l10n("visibility.public")).tag(false)
                Text(l10n("visibility.private")).tag(true)
            }
            .pickerStyle(.inline)
        }
        .accessibilityIdentifier("live-audience")
    }
}

struct LiveMicrophoneField: View {
    @Environment(\.l10n) private var l10n
    let model: LiveStudioModel

    var body: some View {
        LiveMenuField(
            title: l10n("studio.live.field.microphone"), icon: "mic",
            value: model.microphone?.name ?? l10n("studio.live.microphone.none")
        ) {
            ForEach(model.broadcaster?.microphones ?? []) { device in
                Button(device.name) { Task { await model.select(microphone: device) } }
            }
        }
        .accessibilityIdentifier("live-microphone")
    }
}

struct LiveChatToggle: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.fanous) private var theme
    @Bindable var model: LiveStudioModel

    var body: some View {
        if model.hasChatFeature {
            Toggle(isOn: $model.draft.allowsChat) {
                Text(l10n("live.chat")).fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)
            .tint(Color(theme.parts.formSwitchOn))
            .frame(minHeight: 44)
            .accessibilityIdentifier("live-chat-toggle")
        }
    }
}

/// A plain fact beside an information mark.
struct LiveNote: View {
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: FanousScale.spacingSm) {
            Image(systemName: "info.circle").foregroundStyle(Fanous.accent).accessibilityHidden(true)
            Text(text).fanousFont(.caption).foregroundStyle(Fanous.textSecondary).fixedSize(horizontal: false, vertical: true)
        }
        .fanousFont(.caption)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// What went wrong, and the way on when there is one outside the app.
struct LiveProblemView: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.openURL) private var openURL
    let key: String
    var opensSettings = false

    var body: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
            HStack(alignment: .firstTextBaseline, spacing: FanousScale.spacingSm) {
                Image(systemName: "exclamationmark.circle").accessibilityHidden(true)
                Text(l10n(key)).fanousFont(.label).fixedSize(horizontal: false, vertical: true)
            }
            .fanousFont(.label)
            .foregroundStyle(Fanous.errorText)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("live-problem")
            if opensSettings, let url = Self.settings {
                Button(l10n("studio.live.openSettings")) { openURL(url) }.buttonStyle(FanousButtonStyle(.secondary))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { AccessibilityNotification.Announcement(l10n(key)).post() }
        .onChange(of: key) { _, now in AccessibilityNotification.Announcement(l10n(now)).post() }
    }

    private static var settings: URL? {
        #if os(iOS)
            URL(string: UIApplication.openSettingsURLString)
        #elseif os(macOS)
            URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy")
        #else
            nil
        #endif
    }
}

struct GoLiveButton: View {
    @Environment(\.l10n) private var l10n
    let model: LiveStudioModel

    var body: some View {
        Button {
            Task { await model.goLive() }
        } label: {
            HStack(spacing: FanousScale.spacingSm) {
                if model.isStarting {
                    ProgressView().controlSize(.small).tint(Fanous.onPrimary)
                } else {
                    Image(systemName: "dot.radiowaves.left.and.right").accessibilityHidden(true)
                }
                Text(l10n(model.isStarting ? "studio.live.starting" : "studio.live.go"))
            }
            .frame(maxWidth: .infinity, minHeight: 50)
        }
        .buttonStyle(FanousButtonStyle(.primary, textRole: .body))
        .disabled(model.isStarting || model.isEncoderStarted)
        .accessibilityIdentifier("live-go")
    }
}

// MARK: Chat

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
            .liveField()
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

// MARK: Numbers

/// Numbers in a row, each over its name; one under the other when the text is large.
struct LiveStats: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    struct Item: Identifiable {
        let id: String
        let value: String
        let label: String
    }
    let items: [Item]

    var body: some View {
        let layout =
            dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: FanousScale.spacingLg)) : AnyLayout(HStackLayout(alignment: .top))
        layout {
            ForEach(items) { item in
                VStack(spacing: FanousScale.spacingXs) {
                    Text(item.value).fanousFont(.title).fontWeight(.bold).monospacedDigit()
                        .foregroundStyle(Fanous.textPrimary)
                    Text(item.label).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(item.label)
                .accessibilityValue(item.value)
                .accessibilityAddTraits(.isStaticText)
                .accessibilityIdentifier("live-stat-\(item.id)")
            }
        }
    }
}

// MARK: End stream

extension View {
    /// Asks before the stream ends.
    func confirmsLiveEnd(_ isPresented: Binding<Bool>, end: @escaping () -> Void) -> some View {
        modifier(LiveEndConfirmation(isPresented: isPresented, end: end))
    }
}

private struct LiveEndConfirmation: ViewModifier {
    @Environment(\.l10n) private var l10n
    @Environment(\.fanous) private var theme
    @Binding var isPresented: Bool
    let end: () -> Void

    func body(content: Content) -> some View {
        content
            .accessibilityHidden(isPresented)
            .overlay {
                if isPresented {
                    ZStack {
                        FanousSurface(fills: theme.player.scrim, shape: .rect).ignoresSafeArea()
                            .onTapGesture { isPresented = false }
                            .accessibilityHidden(true)
                        ScrollView {
                            card.padding(FanousScale.spacingXl)
                        }
                        .scrollBounceBehavior(.basedOnSize)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingLg) {
            Text(l10n("studio.live.end.title")).fanousFont(.title).foregroundStyle(Fanous.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Text(l10n("studio.live.end.body")).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: FanousScale.spacingMd) { buttons }
                VStack(spacing: FanousScale.spacingMd) { buttons }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(FanousScale.spacingXl)
        .frame(maxWidth: 420, alignment: .leading)
        .fanousMaterial(.card) { .rounded($0.xl) }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityIdentifier("live-end-dialog")
    }

    @ViewBuilder private var buttons: some View {
        Button {
            isPresented = false
        } label: {
            Text(l10n("studio.live.end.stay")).lineLimit(1).frame(maxWidth: .infinity)
        }
        .buttonStyle(FanousButtonStyle(.secondary))
        .keyboardShortcut(.cancelAction)
        .accessibilityIdentifier("live-end-stay")
        Button {
            isPresented = false
            end()
        } label: {
            Text(l10n("studio.live.end")).lineLimit(1).frame(maxWidth: .infinity)
        }
        .buttonStyle(LiveDestructiveButtonStyle())
        .accessibilityIdentifier("live-end-confirm")
    }
}
