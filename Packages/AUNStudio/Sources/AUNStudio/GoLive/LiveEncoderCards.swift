import AUNCoreBridge
import AUNDesign
import SwiftUI

#if os(iOS)
    import UIKit
#elseif os(macOS)
    import AppKit
#endif

/// The server and the stream key for OBS or another encoder. The key stays covered until it is asked for, and is copied
/// for this device only.
struct LiveKeyCard: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let ingest: LiveIngest?
    /// Asks the server for them; nil once they are here.
    var fetch: (() -> Void)?
    var isBusy = false
    @State private var showsKey = false
    @State private var answer: Answer?

    private enum Field { case server, key }
    /// What a copy button says on itself after a press.
    private struct Answer: Equatable {
        var field: Field
        var isCopied: Bool
    }
    private static let cover = String(repeating: "•", count: 16)

    var body: some View {
        FanousCard {
            VStack(alignment: .leading, spacing: FanousScale.spacingMd) {
                if let ingest {
                    LiveEncoderSteps(way: LiveEncoderWay(ingest))
                    field(l10n("studio.live.encoder.server"), value: ingest.url, spoken: ingest.url, id: "live-server") {
                        copyButton(.server, ingest.url)
                    }
                    let key = ingest.streamKey.reveal()
                    field(
                        l10n("studio.live.encoder.key"), value: showsKey ? key : Self.cover,
                        spoken: showsKey ? key : l10n("studio.live.encoder.key.hidden"), id: "live-key"
                    ) {
                        Button(l10n(showsKey ? "studio.live.encoder.hide" : "studio.live.encoder.show")) { showsKey.toggle() }
                            .buttonStyle(FanousButtonStyle(.secondary))
                            .accessibilityIdentifier("live-key-show")
                        copyButton(.key, key)
                    }
                    LiveNote(text: l10n("studio.live.encoder.private"))
                } else if let fetch {
                    Text(l10n("studio.live.encoder.help")).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(action: fetch) {
                        HStack(spacing: FanousScale.spacingSm) {
                            if isBusy { ProgressView().controlSize(.small) }
                            Text(l10n("studio.create.encoder.body")).multilineTextAlignment(.center)
                        }
                        .padding(.vertical, FanousScale.spacingXs)
                    }
                    .buttonStyle(FanousButtonStyle(.secondary))
                    .disabled(isBusy)
                    .accessibilityIdentifier("live-encoder-get")
                }
            }
        }
        // Another stream's key starts covered.
        .onChange(of: ingest) { _, _ in (showsKey, answer) = (false, nil) }
    }

    private func field(
        _ title: String, value: String, spoken: String, id: String, @ViewBuilder buttons: () -> some View
    ) -> some View {
        let layout =
            dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: FanousScale.spacingSm))
            : AnyLayout(HStackLayout(spacing: FanousScale.spacingSm))
        return VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
            Text(title).fanousFont(.caption).foregroundStyle(Fanous.textSecondary).accessibilityHidden(true)
            layout {
                Text(value)
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundStyle(Fanous.part(\.formInputText))
                    .lineLimit(1).truncationMode(.middle)
                    // An address and a key read left to right in every language.
                    .environment(\.layoutDirection, .leftToRight)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fanousFieldBox()
                    .privacySensitive()
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(title)
                    .accessibilityValue(spoken)
                    // Without a role the Mac drops the value, and VoiceOver reads only the title.
                    .accessibilityAddTraits(.isStaticText)
                    .accessibilityIdentifier(id)
                buttons()
            }
        }
    }

    private func copyButton(_ field: Field, _ text: String) -> some View {
        let own = answer?.field == field ? answer : nil
        return Button(l10n(Self.word(own?.isCopied))) {
            let isCopied = Self.copy(text)
            answer = Answer(field: field, isCopied: isCopied)
            AccessibilityNotification.Announcement(l10n(Self.word(isCopied))).post()
        }
        .buttonStyle(FanousButtonStyle(.secondary))
        .accessibilityLabel(l10n(field == .server ? "studio.live.encoder.copyServer" : "studio.live.encoder.copyKey"))
        .accessibilityIdentifier(field == .server ? "live-server-copy" : "live-key-copy")
        .task(id: own) {
            guard let own, (try? await Task.sleep(for: .seconds(2))) != nil else { return }
            if answer == own { answer = nil }
        }
    }

    private static func word(_ isCopied: Bool?) -> String {
        switch isCopied {
        case true?: "studio.live.encoder.copied"
        case false?: "studio.live.encoder.copyFailed"
        case nil: "studio.live.encoder.copy"
        }
    }

    /// Whether the text is on the clipboard now: a managed device can refuse it.
    private static func copy(_ text: String) -> Bool {
        #if os(iOS)
            let before = UIPasteboard.general.changeCount
            UIPasteboard.general.setItems([[UIPasteboard.typeAutomatic: text]], options: [.localOnly: true])
            return UIPasteboard.general.changeCount != before
        #elseif os(macOS)
            NSPasteboard.general.clearContents()
            return NSPasteboard.general.setString(text, forType: .string)
        #else
            return false
        #endif
    }
}

/// How the other encoder sends. OBS sends over RTMP with Start Streaming, and over HTTPS with Start Recording.
enum LiveEncoderWay: String, CaseIterable {
    case rtmp, https, other

    init(_ ingest: LiveIngest) {
        switch ingest.transport {
        case "rtmp", "rtmps": self = .rtmp
        case LiveIngest.httpsHLS: self = .https
        default: self = .other
        }
    }

    /// In the order they are done: the server takes the picture once Go live was pressed.
    var steps: [String] {
        [first] + (self == .rtmp ? ["studio.live.encoder.steps.rtmp.keyframes"] : [])
            + ["studio.live.encoder.steps.go", "studio.live.encoder.steps.\(rawValue).start"]
    }
    private var first: String {
        #if os(macOS)
            // Already on the computer: only the website's Studio is left to open.
            if self == .https { return "studio.live.encoder.steps.https.mac" }
        #endif
        return "studio.live.encoder.steps.\(rawValue)"
    }
    /// What is left to do after Go live.
    var next: String { "studio.live.encoder.next.\(rawValue)" }
}

private struct LiveEncoderSteps: View {
    @Environment(\.l10n) private var l10n
    let way: LiveEncoderWay

    var body: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
            ForEach(Array(way.steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: FanousScale.spacingSm) {
                    // As wide as the widest number, so every step's text starts on one line
                    ZStack(alignment: .leading) {
                        ForEach(way.steps.indices, id: \.self) { number($0).hidden() }
                        number(index)
                    }
                    Text(l10n(step)).fixedSize(horizontal: false, vertical: true)
                }
                .fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                .accessibilityElement(children: .combine)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live-encoder-steps")
    }

    private func number(_ index: Int) -> Text {
        Text(verbatim: DisplayFormat.count(index + 1, l10n.language) + ".").fontWeight(.semibold)
    }
}

/// Whether the encoder's picture arrives, and what to do next.
struct LiveEncoderStatusCard: View {
    @Environment(\.l10n) private var l10n
    let model: LiveStudioModel

    var body: some View {
        let isConnected = model.state?.isReceiving == true
        FanousCard {
            HStack(alignment: .top, spacing: FanousScale.spacingMd) {
                LiveIconTile(icon: "display")
                VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
                    Text(l10n(isConnected ? "studio.live.encoder.connected" : "studio.live.encoder.waiting"))
                        .fanousFont(.body).fontWeight(.semibold).foregroundStyle(Fanous.textPrimary)
                    Text(l10n(next(isConnected))).fanousFont(.label).foregroundStyle(Fanous.textSecondary)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
        }
        .accessibilityIdentifier("live-encoder-status")
    }

    private func next(_ isConnected: Bool) -> String {
        if model.isEncoderStarted, let ingest = model.ingest { return LiveEncoderWay(ingest).next }
        return isConnected ? "studio.live.encoder.connected.body" : "studio.live.encoder.waiting.body"
    }
}

/// An icon on a tinted square; solid for the page's main action.
struct LiveIconTile: View {
    @Environment(\.fanous) private var theme
    let icon: String
    var isSolid = false
    @ScaledMetric(relativeTo: .title2) private var side: CGFloat = 48

    var body: some View {
        let size = min(side, 72)
        Image(systemName: icon)
            .font(.system(size: size * 0.42, weight: .medium))
            .foregroundStyle(isSolid ? Fanous.onPrimary : Fanous.accent)
            .frame(width: size, height: size)
            .background(
                isSolid ? AnyShapeStyle(Fanous.primary) : AnyShapeStyle(Color(theme.colors.accent).opacity(0.14)),
                in: FanousShape.rounded(theme.radius.lg)
            )
            .accessibilityHidden(true)
    }
}
