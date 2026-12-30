#if os(macOS)
    import AUNCoreBridge
    import AUNDesign
    import SwiftUI

    /// The Mac's Live page: the picture or the encoder's settings beside the form, and beside the chat on air.
    struct LiveMacView: View {
        @Environment(\.l10n) private var l10n
        @Environment(\.liveCapture) private var liveCapture
        @Environment(\.openURL) private var openURL
        @Environment(StudioWindowState.self) private var window
        let session: StudioSession
        let channelID: String
        @Binding var confirmsEnd: Bool
        @State private var streams = LiveStreamsModel()

        var body: some View {
            GeometryReader { area in
                ScrollView {
                    VStack(alignment: .leading, spacing: FanousScale.spacingLg) {
                        Button(l10n("studio.live.new")) { Task { await renew() } }
                            .buttonStyle(FanousButtonStyle(.primary, textRole: .body))
                            .disabled(session.live?.isOnAir == true || session.live?.isStarting == true)
                            .accessibilityIdentifier("live-new")
                        if let model = session.live {
                            LiveMacStage(
                                session: session, model: model, confirmsEnd: $confirmsEnd,
                                width: area.size.width - FanousScale.spacingXl * 2,
                                height: area.size.height - FanousScale.spacingXl * 2 - 44 - FanousScale.spacingLg,
                                renew: { Task { await renew() } })
                            if model.stage == .setup || model.stage == .encoder {
                                LiveStreamsCard(model: streams, retry: { Task { await load() } }) { stream in
                                    Task { await open(stream) }
                                }
                            }
                        }
                    }
                    .padding(FanousScale.spacingXl)
                }
                .scrollsToCollaborators()
            }
            .fanousPage()
            .task(id: window.linkSerial) {
                if let linked = window.takeStream(for: channelID) {
                    // The stream a notification is about, unless one is on air.
                    if session.live?.isOnAir == true { openURL(linked.page) } else { await open(linked.stream) }
                } else if session.live == nil || (session.live?.channelID != channelID && session.live?.isOnAir != true) {
                    await renew()
                }
                await load()
            }
            .onDisappear {
                let model = session.live
                Task { await model?.closeCamera() }
            }
        }

        private func load() async {
            await streams.load(session.services.liveStudio, channelID: channelID)
        }

        /// An empty form, with the source used last.
        private func renew() async {
            let old = session.live
            guard old?.isOnAir != true else { return }
            let model = LiveStudioModel(
                channelID: channelID, source: old?.source ?? .device, capture: liveCapture?(), services: session.services,
                hasChatFeature: session.shows(.liveChat), accountID: session.account?.id,
                onError: { session.note($0) })
            session.live = model
            await old?.close()
            await load()
        }

        private func open(_ stream: StudioLiveStream) async {
            await renew()
            await session.live?.open(stream)
        }
    }

    private struct LiveMacStage: View {
        @Environment(\.l10n) private var l10n
        @Environment(\.fanous) private var theme
        let session: StudioSession
        @Bindable var model: LiveStudioModel
        @Binding var confirmsEnd: Bool
        let width: CGFloat
        let height: CGFloat
        let renew: () -> Void
        @State private var showsMore = false

        private var refusal: String? {
            LiveProblem.standing(session.creator, channel: session.channel)
        }

        var body: some View {
            if let gate = session.creatorTerms.gate, model.stage == .setup {
                CreatorTermsGateView(session: session, gate: gate, bodyKey: "studio.live.terms.body")
            } else if model.stage == .ended {
                VStack(alignment: .leading, spacing: FanousScale.spacingLg) {
                    LiveEndedContent(session: session, model: model)
                    LiveEndedButtons(session: session, channelID: model.channelID, done: renew)
                }
                .frame(maxWidth: 520)
            } else {
                HStack(alignment: .top, spacing: FanousScale.spacingLg) {
                    leading.frame(width: max(0, (width - FanousScale.spacingLg) * 0.59))
                    trailing.frame(maxWidth: .infinity)
                }
            }
        }

        @ViewBuilder private var leading: some View {
            if model.source == .device {
                FanousCard {
                    VStack(alignment: .leading, spacing: FanousScale.spacingLg) {
                        picture
                        if model.isOnAir { onAir } else if model.isCameraOn { devices }
                    }
                }
            } else if model.isOnAir {
                FanousCard {
                    VStack(alignment: .leading, spacing: FanousScale.spacingLg) {
                        HStack(spacing: FanousScale.spacingSm) {
                            LiveTimePill(model: model)
                            Text(model.stream?.title ?? "").fanousFont(.title).foregroundStyle(Fanous.textPrimary)
                        }
                        LiveNote(text: l10n("studio.live.encoder.onAir"))
                        onAir
                    }
                }
            } else {
                VStack(spacing: FanousScale.spacingLg) {
                    LiveKeyCard(ingest: model.ingest, fetch: { Task { await model.prepareEncoder() } }, isBusy: model.isBusy)
                    if model.ingest != nil { LiveEncoderStatusCard(model: model) }
                }
            }
        }

        @ViewBuilder private var trailing: some View {
            if !model.isOnAir {
                FanousCard { form.padding(FanousScale.spacingXs) }
            } else if model.hasChat {
                LiveChatPanel(model: model)
                    .padding(FanousScale.spacingLg)
                    .frame(maxWidth: .infinity, minHeight: 360, idealHeight: max(360, height), maxHeight: max(360, height))
                    .fanousMaterial(.card) { .rounded($0.xl) }
            }
        }

        // MARK: Picture

        private var picture: some View {
            ZStack {
                Color(theme.colors.heroStart)
                if model.isCameraOn { model.capture?.preview }
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            .clipShape(FanousShape.rounded(theme.radius.lg))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(l10n("studio.live.picture"))
            .accessibilityAddTraits(.isImage)
            .accessibilityHidden(!model.isCameraOn)
            .overlay { if !model.isCameraOn || model.isCameraStarting { cameraOff } }
            .overlay(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                    HStack(spacing: FanousScale.spacingSm) {
                        if model.isOnAir {
                            LiveTimePill(model: model)
                            if let viewers = model.viewers { LiveViewersPill(viewers: viewers) }
                        } else if model.isCameraOn, !model.isCameraStarting {
                            LivePill { Text(l10n("studio.live.preview")) }
                        }
                    }
                    if model.isOnAir, model.connection != .good { LiveConnectionView(connection: model.connection) }
                }
                .padding(FanousScale.spacingMd)
            }
        }

        /// Nothing films or listens until this button is pressed.
        private var cameraOff: some View {
            VStack(spacing: FanousScale.spacingMd) {
                Text(l10n(model.isCameraStarting ? "studio.live.camera.starting" : "studio.live.camera.off"))
                    .fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                    .multilineTextAlignment(.center)
                if model.isCameraStarting {
                    ProgressView().controlSize(.small).tint(Fanous.textPrimary)
                } else {
                    Button(l10n("studio.live.camera.turnOn")) { Task { await model.openCamera() } }
                        .buttonStyle(FanousButtonStyle(.primary))
                        .accessibilityIdentifier("live-camera-on")
                }
            }
            .padding(FanousScale.spacingLg)
        }

        private var devices: some View {
            VStack(alignment: .leading, spacing: FanousScale.spacingLg) {
                HStack(alignment: .top, spacing: FanousScale.spacingMd) {
                    LiveMenuField(
                        title: l10n("studio.live.field.camera"), icon: "video",
                        value: model.broadcaster?.camera?.name ?? l10n("studio.live.camera.none")
                    ) { cameras }
                    .accessibilityIdentifier("live-camera")
                    LiveMicrophoneField(model: model)
                }
                if let controls = model.capture?.controls { LiveSoundLevel(controls: controls) }
            }
            .disabled(model.isStarting)
        }

        private var cameras: some View {
            ForEach(model.broadcaster?.cameras ?? []) { device in
                Button(device.name) { Task { await model.select(camera: device) } }
            }
        }

        // MARK: On air

        private var onAir: some View {
            VStack(alignment: .leading, spacing: FanousScale.spacingLg) {
                TimelineView(.periodic(from: .now, by: 1)) { context in LiveStats(items: stats(at: context.date)) }
                if let problem = model.shownProblem { LiveProblemView(key: problem) }
                HStack(spacing: FanousScale.spacingSm) {
                    if model.source == .device {
                        let muted = model.broadcaster?.isMuted == true
                        Button {
                            model.setMuted(!muted)
                        } label: {
                            Label(
                                l10n(muted ? "studio.live.unmute" : "studio.live.mute"), systemImage: muted ? "mic.slash" : "mic")
                        }
                        .buttonStyle(FanousButtonStyle(.secondary))
                        .accessibilityIdentifier("live-mute")
                        Menu {
                            cameras
                        } label: {
                            Label(l10n("studio.live.field.camera"), systemImage: "video")
                        }
                        .menuStyle(.button)
                        .buttonStyle(FanousButtonStyle(.secondary))
                        .fixedSize()
                        .accessibilityIdentifier("live-camera")
                    }
                    Spacer(minLength: 0)
                    Button(l10n("studio.live.end")) { confirmsEnd = true }
                        .buttonStyle(LiveDestructiveButtonStyle())
                        .disabled(model.isEnding)
                        .accessibilityIdentifier("live-end")
                }
            }
        }

        private func stats(at now: Date) -> [LiveStats.Item] {
            let language = l10n.language
            var items = [
                LiveStats.Item(
                    id: "time", value: DisplayFormat.duration(model.elapsed(at: now), language),
                    label: l10n("studio.live.stat.time"))
            ]
            if let viewers = model.viewers {
                items.append(
                    .init(id: "viewers", value: DisplayFormat.count(viewers, language), label: l10n("studio.live.stat.watching")))
            }
            items.append(
                .init(
                    id: "connection", value: l10n(LiveConnectionView.word(model.connection)),
                    label: l10n("studio.live.stat.connection")))
            return items
        }

        // MARK: Form

        private var form: some View {
            VStack(alignment: .leading, spacing: FanousScale.spacingLg) {
                if model.capture != nil {
                    ViewThatFits(in: .horizontal) {
                        sourcePicker.pickerStyle(.segmented)
                        sourcePicker.pickerStyle(.radioGroup)
                    }
                    .labelsHidden()
                    .controlSize(.large)
                    .disabled(model.isEncoderStarted)
                    .accessibilityIdentifier("live-source")
                }
                LiveTitleField(model: model)
                LiveAudienceField(model: model)
                LiveChatToggle(model: model)
                more
                if let problem = refusal ?? model.shownProblem {
                    LiveProblemView(key: problem, opensSettings: refusal == nil && model.needsSettings)
                }
                let needsCamera = model.source == .device && !model.isCameraOn
                if needsCamera, refusal == nil { LiveNote(text: l10n("studio.live.camera.needed")) }
                GoLiveButton(model: model)
                    .disabled(refusal != nil || needsCamera || (model.source == .encoder && model.ingest == nil))
            }
            .disabled(model.isStarting)
        }

        private var sourcePicker: some View {
            Picker(l10n("studio.live.source"), selection: source) {
                Text(l10n("studio.live.source.device")).tag(LiveStudioModel.Source.device)
                Text(l10n("studio.live.source.encoder")).tag(LiveStudioModel.Source.encoder)
            }
        }

        private var source: Binding<LiveStudioModel.Source> {
            Binding(get: { model.source }, set: { new in Task { await model.use(new) } })
        }

        private var offersStart: Bool { session.shows(.liveReminders) || session.shows(.liveEvents) }

        private var more: some View {
            DisclosureGroup(isExpanded: $showsMore) {
                VStack(alignment: .leading, spacing: FanousScale.spacingLg) {
                    VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
                        Text(l10n("studio.live.field.description")).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                            .accessibilityHidden(true)
                        TextField(
                            l10n("studio.live.field.description"), text: $model.draft.description, prompt: Text(verbatim: ""),
                            axis: .vertical
                        )
                        .textFieldStyle(.plain)
                        .lineLimit(3...6)
                        .fanousFieldFont(.body, severalLines: true).foregroundStyle(Fanous.part(\.formInputText))
                        .fanousFieldAlignment()
                        .fanousFieldBox()
                        .accessibilityIdentifier("live-description")
                    }
                    LiveTagsField(model: model)
                    if offersStart { start }
                    if model.hasChatFeature, model.draft.allowsChat { slowMode }
                }
                .padding(.top, FanousScale.spacingMd)
            } label: {
                VStack(alignment: .leading, spacing: 0) {
                    Text(l10n("studio.live.more")).fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                    if offersStart, model.hasChatFeature {
                        Text(l10n("studio.live.more.body")).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            .disclosureGroupStyle(ReadingDirectionDisclosure())
            // A tag that keeps the stream from starting is never out of sight.
            .onChange(of: model.tags.focusRequests) { _, _ in showsMore = true }
            .foregroundStyle(Fanous.textPrimary)
            // A group of its own, or its identifier would take the place of those of the fields in it.
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("live-more")
        }

        @ViewBuilder private var start: some View {
            Toggle(l10n("studio.live.field.start"), isOn: hasStart)
                .toggleStyle(.switch).tint(Color(theme.parts.formSwitchOn))
                .foregroundStyle(Fanous.textPrimary)
                .accessibilityIdentifier("live-start")
            if model.draft.scheduledStart != nil {
                DatePicker(
                    l10n("studio.live.field.start"),
                    selection: Binding(
                        get: { model.draft.scheduledStart ?? .now }, set: { model.draft.scheduledStart = $0 }),
                    in: Date.now...
                )
                .labelsHidden()
                .dateFields(l10n)
            }
        }

        private var hasStart: Binding<Bool> {
            Binding(
                get: { model.draft.scheduledStart != nil },
                set: { model.draft.scheduledStart = $0 ? Date.now.addingTimeInterval(3600) : nil })
        }

        private var slowMode: some View {
            LiveMenuField(
                title: l10n("studio.live.slowMode"), icon: "timer", value: Self.slowMode(model.draft.slowModeSeconds, l10n)
            ) {
                Picker(l10n("studio.live.slowMode"), selection: $model.draft.slowModeSeconds) {
                    ForEach(LiveDraft.slowModes, id: \.self) { Text(Self.slowMode($0, l10n)).tag($0) }
                }
                .pickerStyle(.inline)
            }
            .accessibilityIdentifier("live-slow-mode")
        }

        private static func slowMode(_ seconds: Int, _ l10n: L10n) -> String {
            if seconds == 0 { return l10n("studio.live.slowMode.off") }
            return DisplayFormat.counted(seconds, "studio.live.slowMode.every", l10n)
        }
    }

    /// How loud the microphone is, so a silent one is noticed before anyone listens.
    private struct LiveSoundLevel: View {
        @Environment(\.l10n) private var l10n
        @Environment(\.fanous) private var theme
        let controls: any LiveCaptureControls

        var body: some View {
            TimelineView(.periodic(from: .now, by: 0.1)) { _ in
                let level = controls.soundLevel()
                HStack(spacing: FanousScale.spacingMd) {
                    Image(systemName: "mic").foregroundStyle(Fanous.textSecondary)
                    GeometryReader { area in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Fanous.part(\.formInputBg))
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [Color(theme.colors.successText), Color(theme.colors.accent)],
                                        startPoint: .leading, endPoint: .trailing)
                                )
                                .frame(width: area.size.width * level)
                        }
                    }
                    .frame(height: 6)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(l10n("studio.live.soundLevel"))
                .accessibilityValue(DisplayFormat.percent(level, l10n.language))
                .accessibilityAddTraits([.isStaticText, .updatesFrequently])
            }
        }
    }
#endif
