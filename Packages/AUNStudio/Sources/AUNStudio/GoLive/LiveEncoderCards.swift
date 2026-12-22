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
    @State private var copied: Field?

    private enum Field { case server, key }
    private static let cover = String(repeating: "•", count: 16)

    var body: some View {
        FanousCard {
            VStack(alignment: .leading, spacing: FanousScale.spacingMd) {
                Text(l10n("studio.live.encoder.help")).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let ingest {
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
        .onChange(of: ingest) { _, _ in (showsKey, copied) = (false, nil) }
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
                    .liveField()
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
        Button(l10n(copied == field ? "studio.live.encoder.copied" : "studio.live.encoder.copy")) {
            Self.copy(text)
            copied = field
            AccessibilityNotification.Announcement(l10n("studio.live.encoder.copied")).post()
        }
        .buttonStyle(FanousButtonStyle(.secondary))
        .accessibilityLabel(l10n(field == .server ? "studio.live.encoder.copyServer" : "studio.live.encoder.copyKey"))
        .accessibilityIdentifier(field == .server ? "live-server-copy" : "live-key-copy")
        .task(id: copied == field) {
            guard copied == field, (try? await Task.sleep(for: .seconds(2))) != nil else { return }
            if copied == field { copied = nil }
        }
    }

    private static func copy(_ text: String) {
        #if os(iOS)
            UIPasteboard.general.setItems([[UIPasteboard.typeAutomatic: text]], options: [.localOnly: true])
        #elseif os(macOS)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        #endif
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
        if model.isEncoderStarted { return "studio.live.encoder.started.body" }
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
