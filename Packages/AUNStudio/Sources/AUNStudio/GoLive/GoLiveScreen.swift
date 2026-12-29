#if os(iOS)
    import AUNCoreBridge
    import AUNDesign
    import SwiftUI
    import UIKit

    /// Going live on iPhone and iPad, over the whole screen: nothing else of Studio can be opened over a running stream.
    struct GoLiveScreen: View {
        @Environment(\.l10n) private var l10n
        @Environment(\.fanous) private var theme
        @Environment(\.dismiss) private var dismiss
        @Environment(\.horizontalSizeClass) private var width
        let session: StudioSession
        let model: LiveStudioModel
        @State private var confirmsEnd = false
        @State private var showsChat = false

        private var isPad: Bool { width == .regular }

        var body: some View {
            // One view around the pages: put on the pages themselves, the task and the closing below would run again each
            // time one page takes the place of another, and closing takes the stream away.
            ZStack { content }
                .tint(Fanous.link)
                .confirmsLiveEnd($confirmsEnd) { Task { await model.end() } }
                .task(id: session.creatorTerms.gate == nil) {
                    if session.creatorTerms.gate == nil { await model.openCamera() }
                }
                // The screen stays on: a locked phone stops the camera.
                .onChange(of: model.isOnAir, initial: true) { _, onAir in
                    UIApplication.shared.isIdleTimerDisabled = onAir
                    if !onAir { (showsChat, confirmsEnd) = (false, false) }
                }
                .onDisappear {
                    UIApplication.shared.isIdleTimerDisabled = false
                    Task { await model.close() }
                }
                .interactiveDismissDisabled()
        }

        @ViewBuilder private var content: some View {
            if session.creatorTerms.gate != nil, model.stage == .setup {
                page(l10n("studio.live.new")) { termsGate }
            } else {
                switch model.stage {
                // One page for both, so the picture never blinks when the stream starts.
                case .setup where model.source == .device, .onAir where model.source == .device:
                    if isPad { pad } else { phone }
                case .setup, .encoder: encoder
                case .onAir: encoderOnAir
                case .ended: ended
                }
            }
        }

        @ViewBuilder private var termsGate: some View {
            if let gate = session.creatorTerms.gate {
                CreatorTermsGateView(session: session, gate: gate, bodyKey: "studio.live.terms.body")
            }
        }

        // MARK: This device's camera

        private var phone: some View {
            ZStack {
                picture.ignoresSafeArea()
                if model.isOnAir { phoneOnAir } else { phoneSetup }
            }
        }

        private var pad: some View {
            GeometryReader { area in
                // Exactly the picture's size: in a taller frame the bars over it would hang off its edges.
                let width = max(0, area.size.width - 2 * FanousScale.spacingXl)
                let height = min(width * 9 / 16, max(280, area.size.height * 0.55))
                ScrollView {
                    VStack(spacing: FanousScale.spacingXl) {
                        framedPicture
                            .frame(width: height * 16 / 9, height: height)
                            .overlay(alignment: .top) {
                                Group {
                                    if model.isOnAir { padOnAirBar } else { setupBar }
                                }
                                .padding(FanousScale.spacingLg)
                            }
                        if model.isOnAir { padChat } else { padForm }
                    }
                    .padding(FanousScale.spacingXl)
                    // On air the chat takes what is left of the screen; the form is as tall as it needs to be.
                    .frame(height: model.isOnAir ? max(560, area.size.height) : nil)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .fanousPage()
        }

        private var phoneSetup: some View {
            GeometryReader { area in
                VStack(spacing: 0) {
                    setupBar.padding(.horizontal, FanousScale.spacingLg)
                    ScrollView {
                        form
                            .padding(FanousScale.spacingXl)
                            .background {
                                // Taller than the form: its lower corners and edge stay under the end of the screen.
                                FanousSurfaceKind(kind: .card, shape: .rounded(28)).padding(.bottom, -60)
                            }
                            .padding(.top, FanousScale.spacingLg)
                            .frame(minHeight: max(0, area.size.height - 44), alignment: .bottom)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .scrollDismissesKeyboard(.interactively)
                }
            }
        }

        private var padForm: some View {
            FanousCard {
                VStack(alignment: .leading, spacing: FanousScale.spacingLg) {
                    Text(l10n("studio.live.new")).fanousFont(.title).foregroundStyle(Fanous.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    form
                }
                .padding(FanousScale.spacingSm)
            }
        }

        private var setupBar: some View {
            HStack(alignment: .top) {
                LiveRoundButton(icon: "xmark", label: l10n("studio.live.close"), showsLabel: false) { dismiss() }
                    .accessibilityIdentifier("live-close")
                Spacer(minLength: FanousScale.spacingSm)
                LivePill { Text(l10n("studio.live.preview")).multilineTextAlignment(.center) }
                    .frame(minHeight: 44)
                Spacer(minLength: FanousScale.spacingSm)
                LiveRoundButton(icon: "arrow.triangle.2.circlepath", label: l10n("studio.live.flip.label"), showsLabel: false) {
                    Task { await model.switchCamera() }
                }
                .opacity(model.broadcaster?.canSwitchCamera == true ? 1 : 0)
                .disabled(model.broadcaster?.canSwitchCamera != true)
                .accessibilityHidden(model.broadcaster?.canSwitchCamera != true)
                .accessibilityIdentifier("live-flip")
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }

        private var form: some View {
            VStack(alignment: .leading, spacing: FanousScale.spacingLg) {
                LiveTitleField(model: model)
                if isPad {
                    LiveAudienceField(model: model)
                    LiveMicrophoneField(model: model)
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: FanousScale.spacingMd) { choices }.frame(minWidth: 300)
                        VStack(alignment: .leading, spacing: FanousScale.spacingLg) { choices }
                    }
                }
                LiveTagsField(model: model)
                LiveChatToggle(model: model)
                if let problem = model.shownProblem { LiveProblemView(key: problem, opensSettings: model.needsSettings) }
                LiveNote(text: l10n("studio.live.keepOpen"))
                GoLiveButton(model: model)
            }
            .disabled(model.isStarting)
        }

        @ViewBuilder private var choices: some View {
            LiveAudienceField(model: model)
            LiveMicrophoneField(model: model)
        }

        /// The camera's picture; the page's own ground while there is none.
        private var picture: some View {
            ZStack {
                FanousSurface(fills: theme.player.scrim, shape: .rect)
                    .background(Color(theme.colors.heroStart))
                model.capture?.preview
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(l10n("studio.live.picture"))
            .accessibilityAddTraits(.isImage)
        }

        private var framedPicture: some View {
            Color.clear
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay { picture }
                .clipShape(FanousShape.rounded(theme.radius.xl))
        }

        // MARK: On air

        private var phoneOnAir: some View {
            VStack(alignment: .leading, spacing: FanousScale.spacingMd) {
                HStack(spacing: FanousScale.spacingSm) {
                    LiveTimePill(model: model)
                    if let viewers = model.viewers { LiveViewersPill(viewers: viewers) }
                    Spacer(minLength: 0)
                    endButton
                }
                LiveConnectionView(connection: model.connection)
                problem
                Spacer(minLength: 0)
                if model.hasChat, !showsChat { LiveChatBubbles(messages: model.messages) }
                controls.frame(maxWidth: .infinity).padding(.top, FanousScale.spacingLg)
            }
            .padding(FanousScale.spacingLg)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .sheet(isPresented: $showsChat) {
                LiveChatPanel(model: model).padding(FanousScale.spacingXl).fanousPage()
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
        }

        private var padOnAirBar: some View {
            VStack(alignment: .leading, spacing: FanousScale.spacingMd) {
                HStack(alignment: .top, spacing: FanousScale.spacingSm) {
                    LiveTimePill(model: model)
                    if let viewers = model.viewers { LiveViewersPill(viewers: viewers) }
                    LiveConnectionView(connection: model.connection)
                    Spacer(minLength: 0)
                    endButton
                }
                problem
                Spacer(minLength: 0)
                controls.frame(maxWidth: .infinity)
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }

        @ViewBuilder private var padChat: some View {
            if model.hasChat, !showsChat {
                // The whole height that is left, so the field to write in is always in the same place.
                LiveChatPanel(model: model)
                    .padding(FanousScale.spacingLg)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .fanousMaterial(.card) { .rounded($0.xl) }
            } else {
                Spacer(minLength: 0)
            }
        }

        private var endButton: some View {
            Button(l10n("studio.live.end")) { confirmsEnd = true }
                .buttonStyle(LiveDestructiveButtonStyle(isCapsule: true))
                .disabled(model.isEnding)
                .accessibilityIdentifier("live-end")
        }

        @ViewBuilder private var problem: some View {
            if let key = model.shownProblem {
                LiveProblemView(key: key).padding(FanousScale.spacingMd).fanousMaterial(.card) { .rounded($0.lg) }
            }
        }

        private var controls: some View {
            HStack(alignment: .top, spacing: FanousScale.spacingXl) {
                let muted = model.broadcaster?.isMuted == true
                LiveRoundButton(
                    icon: muted ? "mic.slash" : "mic", label: l10n(muted ? "studio.live.unmute" : "studio.live.mute"), isOn: muted
                ) { model.setMuted(!muted) }
                .accessibilityIdentifier("live-mute")
                if model.broadcaster?.canSwitchCamera == true {
                    LiveRoundButton(icon: "arrow.triangle.2.circlepath", label: l10n("studio.live.flip")) {
                        Task { await model.switchCamera() }
                    }
                    .accessibilityIdentifier("live-flip")
                }
                if model.hasLight {
                    LiveRoundButton(icon: model.isLit ? "bolt.fill" : "bolt", label: l10n("studio.live.light"), isOn: model.isLit)
                    {
                        Task { await model.toggleLight() }
                    }
                    .accessibilityIdentifier("live-light")
                }
                if model.hasChat {
                    LiveRoundButton(icon: "bubble", label: l10n("studio.live.chat.button")) { showsChat.toggle() }
                        .accessibilityIdentifier("live-chat-button")
                }
            }
        }

        // MARK: Another encoder

        private func page(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
            ScrollView {
                VStack(alignment: .leading, spacing: FanousScale.spacingLg) {
                    HStack(spacing: FanousScale.spacingMd) {
                        LiveRoundButton(icon: "xmark", label: l10n("studio.live.close"), showsLabel: false) { dismiss() }
                            .accessibilityIdentifier("live-close")
                        Text(title).fanousFont(.title).foregroundStyle(Fanous.textPrimary).accessibilityAddTraits(.isHeader)
                    }
                    content()
                }
                .frame(maxWidth: 680, alignment: .leading)
                .padding(FanousScale.spacingLg)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .fanousPage()
        }

        private var encoder: some View {
            page(l10n("studio.create.encoder")) {
                if model.ingest == nil {
                    FanousCard {
                        VStack(alignment: .leading, spacing: FanousScale.spacingLg) {
                            LiveTitleField(model: model)
                            LiveAudienceField(model: model)
                            LiveTagsField(model: model)
                            LiveChatToggle(model: model)
                        }
                    }
                }
                LiveKeyCard(
                    ingest: model.ingest, fetch: { Task { await model.prepareEncoder() } }, isBusy: model.isBusy)
                if let problem = model.shownProblem { FanousCard { LiveProblemView(key: problem) } }
                if model.ingest != nil { LiveEncoderStatusCard(model: model) }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if model.ingest != nil {
                    GoLiveButton(model: model).frame(maxWidth: 680).padding(FanousScale.spacingLg)
                        .frame(maxWidth: .infinity)
                        .background(Fanous.background)
                }
            }
        }

        private var encoderOnAir: some View {
            VStack(alignment: .leading, spacing: FanousScale.spacingLg) {
                HStack(spacing: FanousScale.spacingSm) {
                    LiveRoundButton(icon: "xmark", label: l10n("studio.live.close"), showsLabel: false) { dismiss() }
                        .accessibilityIdentifier("live-close")
                    LiveTimePill(model: model)
                    if let viewers = model.viewers { LiveViewersPill(viewers: viewers) }
                    Spacer(minLength: 0)
                    endButton
                }
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                Text(model.stream?.title ?? "").fanousFont(.title).foregroundStyle(Fanous.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                LiveNote(text: l10n("studio.live.encoder.onAir"))
                problem
                if model.hasChat {
                    LiveChatPanel(model: model)
                        .padding(FanousScale.spacingLg)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .fanousMaterial(.card) { .rounded($0.xl) }
                } else {
                    Spacer(minLength: 0)
                }
            }
            .frame(maxWidth: 680, alignment: .leading)
            .padding(FanousScale.spacingLg)
            .frame(maxWidth: .infinity)
            .fanousPage()
        }

        // MARK: After

        private var ended: some View {
            ScrollView {
                LiveEndedContent(session: session, model: model).frame(maxWidth: 680).padding(FanousScale.spacingLg)
                    .padding(.top, FanousScale.spacingXl)
                    .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollsToCollaborators()
            .safeAreaInset(edge: .bottom, spacing: 0) {
                LiveEndedButtons(session: session, channelID: model.channelID) { dismiss() }
                    .frame(maxWidth: 680).padding(FanousScale.spacingLg)
                    .frame(maxWidth: .infinity)
                    .background(Fanous.background)
            }
            .fanousPage()
        }
    }
#endif
