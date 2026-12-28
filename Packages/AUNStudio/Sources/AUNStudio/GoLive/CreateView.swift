#if os(iOS)
    import AUNCoreBridge
    import AUNDesign
    import SwiftUI

    /// The Create tab on iPhone and iPad: a video to upload, a live stream from this device, or one from an encoder.
    struct CreateView: View {
        private enum Destination: Hashable { case upload }

        @Environment(\.l10n) private var l10n
        @Environment(\.liveCapture) private var liveCapture
        @Environment(\.openURL) private var openURL
        @Environment(StudioWindowState.self) private var window
        @Environment(\.horizontalSizeClass) private var width
        let session: StudioSession
        let activeUploads: Int
        @State private var live: LiveStudioModel?
        @State private var streams = LiveStreamsModel()
        @State private var chosen: StudioLiveStream?
        @State private var showsUploadPage = false

        var body: some View {
            let refusal = LiveProblem.standing(session.creator, channel: session.channel)
            ScrollView {
                VStack(spacing: FanousScale.spacingLg) {
                    if session.showsUpload {
                        NavigationLink(value: Destination.upload) {
                            CreateCard(
                                icon: "square.and.arrow.up", title: l10n("studio.create.upload"),
                                detail: l10n("studio.create.upload.body"), badge: activeUploads)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("create-upload")
                    }
                    if session.showsLive {
                        if let refusal { FanousCard { LiveProblemView(key: refusal) } }
                        if liveCapture != nil {
                            Button {
                                start(.device)
                            } label: {
                                CreateCard(
                                    icon: "dot.radiowaves.left.and.right", title: l10n("studio.live.go"),
                                    detail: l10n("studio.create.live.body"), isMain: true)
                            }
                            .buttonStyle(.plain)
                            .disabled(refusal != nil)
                            .accessibilityIdentifier("create-live")
                        }
                        Button {
                            start(.encoder)
                        } label: {
                            CreateCard(
                                icon: "display", title: l10n("studio.create.encoder"), detail: l10n("studio.create.encoder.body"))
                        }
                        .buttonStyle(.plain)
                        .disabled(refusal != nil)
                        .accessibilityIdentifier("create-encoder")
                        LiveStreamsCard(model: streams, retry: { Task { await load() } }, open: open)
                    }
                }
                .frame(maxWidth: width == .regular ? 680 : .infinity)
                .padding(FanousScale.spacingLg)
                .frame(maxWidth: .infinity)
            }
            .fanousPage()
            .navigationDestination(for: Destination.self) { _ in uploadPage }
            .navigationDestination(isPresented: $showsUploadPage) { uploadPage }
            .task(id: session.channel?.id) { await load() }
            .task(id: window.linkSerial) { openLinked() }
            .refreshable { await load() }
            .confirmationDialog(chosen?.title ?? "", isPresented: isChoosing, titleVisibility: .visible, presenting: chosen) {
                stream in
                if liveCapture != nil { Button(l10n("studio.live.source.device")) { start(.device, with: stream) } }
                Button(l10n("studio.create.encoder")) { start(.encoder, with: stream) }
                Button(l10n("common.cancel"), role: .cancel) {}
            }
            .fullScreenCover(item: $live, onDismiss: { Task { await load() } }) { model in
                GoLiveScreen(session: session, model: model)
            }
        }

        private var uploadPage: some View {
            UploadView(session: session)
                .navigationTitle(l10n("studio.upload.title"))
                .studioNavigationBar(large: width != .regular)
        }

        private var isChoosing: Binding<Bool> { Binding(get: { chosen != nil }, set: { if !$0 { chosen = nil } }) }

        private func load() async {
            guard session.showsLive, let channel = session.channel?.id else { return }
            await streams.load(session.services.liveStudio, channelID: channel)
        }

        /// The Upload page or the stream a notification is about; a stream on air stays.
        private func openLinked() {
            if window.opensUpload {
                window.opensUpload = false
                showsUploadPage = session.showsUpload
            }
            guard let linked = window.takeStream(for: session.channel?.id) else { return }
            if live?.isOnAir == true { openURL(linked.page) } else { open(linked.stream) }
        }

        private func open(_ stream: StudioLiveStream) {
            if stream.status == .scheduled { chosen = stream } else { start(.encoder, with: stream) }
        }

        private func start(_ source: LiveStudioModel.Source, with stream: StudioLiveStream? = nil) {
            guard let channel = session.channel else { return }
            let model = LiveStudioModel(
                channelID: channel.id, source: source, capture: source == .device ? liveCapture?() : nil,
                services: session.services, hasChatFeature: session.shows(.liveChat), accountID: session.account?.id,
                onError: { session.note($0) })
            live = model
            if let stream { Task { await model.open(stream) } }
        }
    }

    private struct CreateCard: View {
        @Environment(\.l10n) private var l10n
        @Environment(\.isEnabled) private var isEnabled
        let icon: String
        let title: String
        let detail: String
        var isMain = false
        var badge = 0

        var body: some View {
            FanousCard {
                HStack(spacing: FanousScale.spacingLg) {
                    LiveIconTile(icon: icon, isSolid: isMain)
                    VStack(alignment: .leading, spacing: FanousScale.spacingXxs) {
                        Text(title).fanousFont(.title).foregroundStyle(Fanous.textPrimary)
                        Text(detail).fanousFont(.label).foregroundStyle(Fanous.textSecondary)
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if badge > 0 {
                        Text(DisplayFormat.number(badge, l10n.language)).fanousFont(.caption).fontWeight(.semibold)
                            .foregroundStyle(Fanous.onPrimary)
                            .padding(.horizontal, FanousScale.spacingSm)
                            .frame(minWidth: 24, minHeight: 24)
                            .background(Fanous.primary, in: Capsule())
                    }
                }
            }
            .opacity(isEnabled ? 1 : 0.5)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
    }
#endif
