#if os(iOS) || os(macOS)
    import AUNCoreBridge
    import AUNDesign
    import SwiftUI
    #if os(macOS)
        import AppKit
    #endif

    /// A list row that is ticked or not: Watch later, a playlist, a report's reason.
    struct CheckRow: View {
        let title: String
        var subtitle: String?
        let isOn: Bool
        let action: () -> Void

        var body: some View {
            Button(action: action) {
                HStack(spacing: FanousScale.spacingMd) {
                    Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(isOn ? Fanous.accent : Fanous.textSecondary)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                        if let subtitle {
                            Text(subtitle).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isOn ? .isSelected : [])
        }
    }

    #if os(iOS)
        struct ActionSheetFrame<Content: View>: View {
            @Environment(\.l10n) private var l10n
            @Environment(\.dismiss) private var dismiss
            let title: String
            let doneIdentifier: String
            var fullHeight = false
            /// A form is left with the Cancel of its own bar.
            var hasDone = true
            @ViewBuilder let content: () -> Content
            @State private var hasDraft = false
            @State private var asksToDiscard = false

            var body: some View {
                NavigationStack {
                    content()
                        .hearsDraft($hasDraft)
                        .interactiveDismissDisabled(hasDraft)
                        .discardQuestion(isAsked: $asksToDiscard) { dismiss() }
                        .scrollContentBackground(.hidden)
                        .fanousPage()
                        .navigationTitle(title)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .principal) {
                                Text(title)
                                    .fanousFont(.label)
                                    .fontWeight(.semibold)
                                    .foregroundStyle(Fanous.textPrimary)
                                    .accessibilityAddTraits(.isHeader)
                            }
                            if hasDone {
                                ToolbarItem(placement: .confirmationAction) {
                                    Button(l10n("common.done")) {
                                        if hasDraft { asksToDiscard = true } else { dismiss() }
                                    }
                                    .foregroundStyle(Fanous.textPrimary)
                                    .accessibilityIdentifier(doneIdentifier)
                                }
                            }
                        }
                }
                .environment(\.layoutDirection, l10n.language.isRTL ? .rightToLeft : .leftToRight)
                .presentationDetents(fullHeight ? [.large] : [.medium, .large])
                .modifier(PageSizedOnPad(enabled: fullHeight))
                .presentationBackground { FanousSurfaceKind(kind: .page, shape: .rect) }
            }
        }

        /// On the iPad a sheet is a form-sized card whatever its detents: the Report form ran past its bottom edge, its
        /// Send button cut in half in Arabic. A full-height sheet takes the page size there (iOS 18).
        private struct PageSizedOnPad: ViewModifier {
            let enabled: Bool

            func body(content: Content) -> some View {
                if enabled, #available(iOS 18, *) {
                    content.presentationSizing(.page)
                } else {
                    content
                }
            }
        }
    #else
        /// A sheet of its own on the Mac (comments, a post's comments, held chat messages): the page material, a
        /// Done button that Escape also presses, and the app's reading direction.
        struct ActionSheetFrame<Content: View>: View {
            @Environment(\.l10n) private var l10n
            @Environment(\.dismiss) private var dismiss
            let title: String
            let doneIdentifier: String
            var fullHeight = false
            @ViewBuilder let content: () -> Content
            @State private var hasDraft = false
            @State private var asksToDiscard = false

            var body: some View {
                content()
                    .hearsDraft($hasDraft)
                    .discardQuestion(isAsked: $asksToDiscard) { dismiss() }
                    .scrollContentBackground(.hidden)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .fanousPage()
                    .macSheetTitle(title)
                    .macSheetDone(l10n("common.done"), id: doneIdentifier) {
                        if hasDraft { asksToDiscard = true } else { dismiss() }
                    }
                    .environment(\.layoutDirection, l10n.language.isRTL ? .rightToLeft : .leftToRight)
                    .frame(minWidth: 440, minHeight: fullHeight ? 560 : 420)
            }
        }

        struct MacActionSheet<Content: View, Footer: View>: View {
            @Environment(\.l10n) private var l10n
            let title: String
            @ViewBuilder let content: () -> Content
            @ViewBuilder let footer: () -> Footer
            @State private var windowHeight: CGFloat = 440
            @State private var contentHeight: CGFloat = 160

            var body: some View {
                VStack(alignment: .leading, spacing: 0) {
                    MacSheetTitle(title)
                    ScrollView {
                        content()
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .onGeometryChange(for: CGFloat.self) {
                                $0.size.height
                            } action: { height in
                                if height > 0 { contentHeight = ceil(height) }
                            }
                    }
                    .frame(height: min(contentHeight, max(160, windowHeight - 136)))
                    .scrollBounceBehavior(.basedOnSize)
                    MacSheetButtons {
                        Spacer(minLength: 0)
                        footer()
                    }
                }
                .frame(width: 460)
                .fanousPage()
                .background(
                    MainWindowHeight { height in
                        if windowHeight != height { windowHeight = height }
                    }
                )
                .environment(\.layoutDirection, l10n.language.isRTL ? .rightToLeft : .leftToRight)
            }
        }

        /// The window under every sheet: over a small sheet, a page as tall as that sheet cut its last field in two.
        private struct MainWindowHeight: NSViewRepresentable {
            let update: (CGFloat) -> Void

            func makeNSView(context: Context) -> Reader {
                let view = Reader()
                NotificationCenter.default.addObserver(
                    view, selector: #selector(Reader.windowResized(_:)), name: NSWindow.didResizeNotification, object: nil)
                return view
            }
            func updateNSView(_ view: Reader, context: Context) {
                view.update = update
                view.reportHeight()
            }

            final class Reader: NSView {
                var update: ((CGFloat) -> Void)?
                override func viewDidMoveToWindow() {
                    super.viewDidMoveToWindow()
                    reportHeight()
                }

                private var main: NSWindow? {
                    var below = window?.sheetParent
                    while let next = below?.sheetParent { below = next }
                    return below
                }

                @objc func windowResized(_ notification: Notification) {
                    if let main, notification.object as? NSWindow === main { reportHeight() }
                }

                func reportHeight() {
                    DispatchQueue.main.async { [weak self] in
                        guard let self, let main else { return }
                        update?(main.contentLayoutRect.height)
                    }
                }
            }
        }
    #endif

    /// "Save to…": Watch later, the viewer's playlists, and a new playlist that the video goes into.
    struct SaveToPlaylistSheet: View {
        @Environment(\.l10n) private var l10n
        @Environment(\.dismiss) private var dismiss
        @State private var model: SavePlaylistsModel
        @State private var creating = false
        @State private var title = ""
        @State private var visibility = PlaylistVisibility.private
        #if os(macOS)
            @State private var asksToDiscard = false
        #endif
        let actions: ViewerActions

        /// A new playlist's title, not created yet.
        private var hasDraft: Bool { creating && !model.isCreating && !ViewerText.trimmed(title).isEmpty }

        init(videoID: String, actions: ViewerActions) {
            self.actions = actions
            _model = State(initialValue: SavePlaylistsModel(videoID: videoID, actions: actions))
        }

        var body: some View {
            Group {
                #if os(macOS)
                    MacActionSheet(title: l10n("viewer.save.title")) {
                        saveContent
                    } footer: {
                        MacSheetDone(l10n("common.done"), id: "save-done") {
                            if hasDraft { asksToDiscard = true } else { dismiss() }
                        }
                    }
                    .discardQuestion(isAsked: $asksToDiscard) { dismiss() }
                #else
                    ActionSheetFrame(title: l10n("viewer.save.title"), doneIdentifier: "save-done") {
                        saveContent
                    }
                #endif
            }
            .onChange(of: !actions.isSignedIn || actions.isHidden(.save), initial: true) { _, shouldDismiss in
                if shouldDismiss { dismiss() }
            }
            .task { await model.load() }
        }

        private var saveContent: some View {
            Group {
                switch model.phase {
                case .loading: ThemeLoader().frame(minHeight: 100)
                case .failed: ErrorStateView { Task { await model.load() } }
                case .loaded:
                    #if os(macOS)
                        VStack(alignment: .leading, spacing: 0) {
                            destinations
                            Divider()
                            VStack(alignment: .leading, spacing: FanousScale.spacingMd) { playlistCreation }
                                .padding(.vertical, creating ? FanousScale.spacingMd : 0)
                        }
                        .padding(.horizontal, FanousScale.spacingLg)
                    #else
                        List {
                            Section { destinations }
                                .listRowBackground(Rectangle().fill(Fanous.surfaceRaised))
                            Section { playlistCreation }
                                .listRowBackground(Rectangle().fill(Fanous.surfaceRaised))
                        }
                    #endif
                }
            }
            .overlay(alignment: .bottom) { ViewerActionToast(actions: actions) }
            .holdsDraft(hasDraft)
        }

        @ViewBuilder private var destinations: some View {
            CheckRow(title: l10n("duplicates.watchLater"), isOn: model.inWatchLater) {
                Task { await model.toggleWatchLater() }
            }
            .disabled(model.isUpdatingWatchLater)
            .accessibilityIdentifier("save-watch-later")
            ForEach(model.playlists) { playlist in
                #if os(macOS)
                    Divider()
                #endif
                CheckRow(
                    title: playlist.displayTitle(l10n.language),
                    subtitle: l10n("viewer.playlist.visibility.\(playlist.visibility.rawValue)"),
                    isOn: model.contains(playlist)
                ) {
                    Task { await model.toggle(playlist) }
                }
                .disabled(model.isUpdating(playlist))
                .accessibilityIdentifier("save-playlist-\(playlist.id)")
            }
        }

        @ViewBuilder private var playlistCreation: some View {
            if creating {
                PlaylistForm(title: $title, visibility: $visibility, idPrefix: "save-new")
                Button {
                    Task {
                        if await model.create(title: title, visibility: visibility) {
                            (creating, title) = (false, "")
                        }
                    }
                } label: {
                    Text(l10n("viewer.playlist.create")).frame(maxWidth: .infinity)
                }
                .buttonStyle(FanousButtonStyle(.primary))
                .disabled(model.isCreating || ViewerText.trimmed(title).isEmpty)
                .accessibilityIdentifier("save-create")
            } else {
                Button {
                    creating = true
                } label: {
                    Label(l10n("viewer.playlist.new"), systemImage: "plus")
                        .foregroundStyle(Fanous.link)
                        .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("save-new-playlist")
            }
        }
    }

    /// A playlist's title (150 characters at most) and who may see it.
    struct PlaylistForm: View {
        @Environment(\.l10n) private var l10n
        @Binding var title: String
        @Binding var visibility: PlaylistVisibility
        let idPrefix: String

        var body: some View {
            TextField(
                l10n("viewer.playlist.titlePlaceholder"), text: $title,
                prompt: fanousPrompt(l10n("viewer.playlist.titlePlaceholder"))
            )
            .fanousFieldAlignment()
            .fanousFieldFont(.body)
            .foregroundStyle(Fanous.textPrimary)
            .macFieldBox()
            #if os(macOS)
                // A Form drew the placeholder again as a label in the box, at the wrong end in Arabic.
                .labelsHidden()
            #endif
            .onChange(of: title) { _, new in
                if ViewerText.length(new) > ViewerText.playlistTitleLimit {
                    title = String(new.unicodeScalars.prefix(ViewerText.playlistTitleLimit))
                }
            }
            .accessibilityLabel(l10n("viewer.playlist.titleLabel"))
            .accessibilityIdentifier("\(idPrefix)-title")
            Picker(l10n("viewer.playlist.visibility"), selection: $visibility) {
                ForEach(PlaylistVisibility.allCases, id: \.self) { option in
                    Text(l10n("viewer.playlist.visibility.\(option.rawValue)")).tag(option)
                }
            }
            .foregroundStyle(Fanous.textPrimary)
            .accessibilityIdentifier("\(idPrefix)-visibility")
        }
    }

    #if os(iOS)
        /// Send ends the report while it is written; a sent one only has Done.
        private struct ReportBar<Send: View>: ViewModifier {
            let isShown: Bool
            let hasDraft: Bool
            let isSending: Bool
            @ViewBuilder let send: () -> Send

            func body(content: Content) -> some View {
                if isShown {
                    content.sheetActions(cancelIdentifier: "report-done", hasDraft: hasDraft, isSending: isSending, action: send)
                } else {
                    content
                }
            }
        }
    #endif

    /// The in-app report, with the web's reasons and optional details; a second report says it was already sent.
    struct ReportSheet: View {
        @Environment(\.l10n) private var l10n
        @Environment(\.dismiss) private var dismiss
        @State private var model: ReportModel
        #if os(macOS)
            @State private var asksToDiscard = false
        #endif
        let actions: ViewerActions

        init(subject: ReportSubject, actions: ViewerActions) {
            self.actions = actions
            _model = State(initialValue: ReportModel(target: subject.target, id: subject.id, actions: actions))
        }

        private var titleKey: String {
            switch model.target {
            case .channel: "safety.report.channel"
            case .comment: "viewer.report.comment"
            case .post: "viewer.report.post"
            case .livestream: "safety.report.stream"
            case .liveChat: "safety.report.message"
            case .video: "safety.report.video"
            }
        }

        var body: some View {
            Group {
                #if os(macOS)
                    MacActionSheet(title: l10n(titleKey)) {
                        reportContent
                    } footer: {
                        Button(l10n(editing ? "common.cancel" : "common.done")) {
                            if model.phase == .editing && !model.details.isEmpty {
                                asksToDiscard = true
                            } else {
                                dismiss()
                            }
                        }
                        .buttonStyle(FanousButtonStyle(.secondary))
                        .keyboardShortcut(.cancelAction)
                        .accessibilityIdentifier("report-done")
                        if editing {
                            sendButton.buttonStyle(MacSheetActionStyle()).keyboardShortcut(.defaultAction)
                        }
                    }
                    .discardQuestion(isAsked: $asksToDiscard) { dismiss() }
                #else
                    ActionSheetFrame(title: l10n(titleKey), doneIdentifier: "report-done", fullHeight: true, hasDone: !editing) {
                        reportContent
                    }
                #endif
            }
            .onChange(of: !actions.isSignedIn || actions.isHidden(.report), initial: true) { _, shouldDismiss in
                if shouldDismiss { dismiss() }
            }
        }

        private var editing: Bool { model.phase == .editing || model.phase == .sending }

        private var reportContent: some View {
            Group {
                switch model.phase {
                case .sent: result("viewer.report.sent", identifier: "report-sent")
                case .alreadyReported: result("viewer.report.already", identifier: "report-already")
                case .editing, .sending: form
                }
            }
            .overlay(alignment: .bottom) { ViewerActionToast(actions: actions) }
            #if os(iOS)
                .modifier(
                    ReportBar(isShown: editing, hasDraft: !model.details.isEmpty, isSending: model.phase == .sending) {
                        sendButton
                    })
            #endif
        }

        private func result(_ key: String, identifier: String) -> some View {
            VStack(spacing: FanousScale.spacingMd) {
                Image(systemName: "checkmark.seal").font(.largeTitle).foregroundStyle(Fanous.accent)
                    .accessibilityHidden(true)
                Text(l10n(key)).fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(identifier)
            }
            .padding(FanousScale.spacingXl)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }

        private var form: some View {
            #if os(macOS)
                VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
                    reasonsHeading
                    reasons
                    Divider()
                    details
                    explanation
                }
                .padding(.horizontal, FanousScale.spacingLg)
                .padding(.vertical, FanousScale.spacingMd)
            #else
                List {
                    Section {
                        reasons
                    } header: {
                        reasonsHeading
                    }
                    .listRowBackground(Rectangle().fill(Fanous.surfaceRaised))
                    Section {
                        details
                        explanation
                    }
                    .listRowBackground(Rectangle().fill(Fanous.surfaceRaised))
                }
            #endif
        }

        private var reasonsHeading: some View {
            Text(l10n("viewer.report.why")).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
        }

        private var reasons: some View {
            ForEach(ReportReason.allCases, id: \.self) { reason in
                CheckRow(title: l10n("viewer.report.reason.\(reason.rawValue)"), isOn: model.reason == reason) {
                    model.reason = reason
                }
                #if os(iOS)
                    .listRowInsets(
                        EdgeInsets(top: 0, leading: FanousScale.spacingMd, bottom: 0, trailing: FanousScale.spacingMd))
                #endif
                .accessibilityIdentifier("report-reason-\(reason.rawValue)")
            }
        }

        private var details: some View {
            TextField(
                l10n("viewer.report.detailsPlaceholder"), text: $model.details,
                prompt: fanousPrompt(l10n("viewer.report.detailsPlaceholder")), axis: .vertical
            )
            .fanousFieldAlignment()
            .lineLimit(3...8)
            .fanousFieldFont(.body, severalLines: true)
            .foregroundStyle(Fanous.textPrimary)
            .macFieldBox()
            .accessibilityLabel(l10n("viewer.report.details"))
            .accessibilityIdentifier("report-details")
        }

        private var explanation: some View {
            Text(l10n("viewer.report.footer")).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, FanousScale.spacingXs)
                #if os(iOS)
                    // The note ends the form: no rule above it.
                    .listRowSeparator(.hidden)
                #endif
        }

        private var sendButton: some View {
            Button {
                Task { await model.send() }
            } label: {
                Text(l10n("viewer.report.send"))
            }
            .disabled(!model.canSend)
            .accessibilityIdentifier("report-send")
        }
    }
#endif
