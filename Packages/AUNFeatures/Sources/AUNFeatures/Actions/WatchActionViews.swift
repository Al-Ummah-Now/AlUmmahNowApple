#if os(iOS) || os(macOS)
    import AUNAccount
    import AUNCoreBridge
    import AUNDesign
    import SwiftUI

    /// Under the title, as on the web's watch page: the channel row with Subscribe and its bell, then Like, Save and
    /// Comments. A guest who taps one is asked to sign in first.
    struct WatchActionBar: View {
        @Environment(\.l10n) private var l10n
        @State private var model: WatchEngagementModel
        @State private var saving = false
        @State private var showingComments = false
        let video: Video
        let actions: ViewerActions
        let collections: (any ViewerCollectionsServing)?
        let openVideo: (String) -> Void

        init(
            video: Video, actions: ViewerActions, collections: (any ViewerCollectionsServing)?,
            openVideo: @escaping (String) -> Void
        ) {
            self.video = video
            self.actions = actions
            self.collections = collections
            self.openVideo = openVideo
            _model = State(initialValue: WatchEngagementModel(videoID: video.id, channelID: video.channelID, actions: actions))
        }

        #if os(iOS)
            @Environment(\.horizontalSizeClass) private var sizeClass
            @Environment(\.dynamicTypeSize) private var dynamicTypeSize
        #endif

        /// A wide iPad puts Like, Save and Comments on the channel's row, as the web's watch page does from its wide
        /// layout; an iPhone and the Mac's side column stack them under it.
        private var isWide: Bool {
            #if os(iOS)
                sizeClass == .regular && !dynamicTypeSize.isAccessibilitySize
            #else
                false
            #endif
        }

        var body: some View {
            let credits = video.credits(l10n.language)
            if credits.isEmpty {
                page
            } else {
                CreditedChannelsHost(
                    channels: credits, item: .video(video.id), namesOnly: video.madeForKids, service: collections,
                    canFollow: !actions.isHidden(.subscribe)
                ) { page }
                .id(video.id)
            }
        }

        private var page: some View {
            Group {
                if isWide {
                    // On one row only where the channel keeps its own row's width: beside the iPad's sidebar the
                    // column is too narrow, and the name, the count and Subscribe broke and truncated.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: FanousScale.spacingMd) {
                            channelRow.environment(\.keepsCreditNamesWhole, true)
                            buttons.fixedSize(horizontal: true, vertical: false)
                        }
                        stacked
                    }
                } else {
                    stacked
                }
            }
            .task(id: actions.identityKey) { await model.load() }
            .sheet(isPresented: $saving) {
                SaveToPlaylistSheet(videoID: video.id, actions: actions)
            }
            .sheet(isPresented: $showingComments) {
                CommentsSheet(videoID: video.id, actions: actions) {}
            }
        }

        /// The channel's row, then Like, Save and Comments under it.
        private var stacked: some View {
            VStack(alignment: .leading, spacing: FanousScale.spacingMd) {
                channelRow
                HStack(spacing: FanousScale.spacingSm) {
                    buttons
                    Spacer(minLength: 0)
                }
            }
        }

        /// The channel row, as on the web, with these actions' Subscribe and bell in place of its own.
        private var channelRow: some View {
            WatchChannelRow(
                video: video, collections: collections, openVideo: openVideo, subscribers: model.subscriberCount,
                canFollow: !actions.isHidden(.subscribe)
            ) {
                if model.channelID != nil { SubscribeControls(model: model, actions: actions, idPrefix: "watch") }
            }
        }

        private var likeButton: some View {
            Button {
                Task { await model.toggleLike() }
            } label: {
                Label {
                    // One line: in the Mac watch window's side column the count broke as «39.1 / K».
                    Text(DisplayFormat.count(model.like.likesCount, l10n.language))
                        .lineLimit(1).fixedSize()
                } icon: {
                    Image(systemName: model.like.isLiked ? "hand.thumbsup.fill" : "hand.thumbsup")
                }
            }
            .buttonStyle(FanousButtonStyle(.secondary))
            .accessibilityLabel(l10n("viewer.actions.like"))
            .accessibilityValue(DisplayFormat.number(model.like.likesCount, l10n.language, grouping: false))
            .accessibilityAddTraits(model.like.isLiked ? .isSelected : [])
            .accessibilityIdentifier("watch-like")
        }

        private var saveButton: some View {
            Button {
                Task {
                    guard await actions.ensureSignedIn() else { return }
                    saving = true
                }
            } label: {
                // One line, as the like count: in the Mac's side column «Save» broke as «Sav / e».
                Label {
                    Text(l10n("viewer.actions.save")).lineLimit(1).fixedSize()
                } icon: {
                    Image(systemName: "text.badge.plus")
                }
            }
            .buttonStyle(FanousButtonStyle(.secondary))
            .accessibilityIdentifier("watch-save")
        }

        /// Comments are on for the video, and a private video's only for a signed-in viewer (who may be its owner).
        @ViewBuilder private var buttons: some View {
            // One row with Comments labelled, then with Comments as its icon (the Mac's side column), and only where
            // even that is too wide, Comments under Like and Save.
            ViewThatFits(in: .horizontal) {
                buttonRow(labelled: true)
                buttonRow(labelled: false)
                VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                    HStack(spacing: FanousScale.spacingSm) { likeAndSave }
                    if showsComments { commentsButton }
                }
            }
        }

        private func buttonRow(labelled: Bool) -> some View {
            HStack(spacing: FanousScale.spacingSm) {
                likeAndSave
                if showsComments { commentsButton(labelled: labelled) }
            }
            .fixedSize(horizontal: true, vertical: false)
        }

        @ViewBuilder private var likeAndSave: some View {
            if !actions.isHidden(.like) { likeButton.fixedSize(horizontal: true, vertical: false) }
            if !actions.isHidden(.save) { saveButton.fixedSize(horizontal: true, vertical: false) }
        }

        private var showsComments: Bool { !actions.isHidden(.comments) && (!video.isPrivate || actions.isSignedIn) }

        /// The comments open in a sheet, as the web's comment pill in this row jumps to them: guests read, and writing
        /// asks for a sign-in there. The button drops to its icon where the row is narrow (the Mac's side column). Each
        /// form is a whole button at its own size: measured inside one button's padding, the label never fit, and the
        /// icon sat alone in the labelled button's width.
        private var commentsButton: some View {
            ViewThatFits(in: .horizontal) {
                commentsButton(labelled: true)
                commentsButton(labelled: false)
            }
        }

        private func commentsButton(labelled: Bool) -> some View {
            Button {
                showingComments = true
            } label: {
                if labelled {
                    Label(l10n("viewer.comments.title"), systemImage: "bubble.left.and.bubble.right").lineLimit(1)
                } else {
                    Image(systemName: "bubble.left.and.bubble.right")
                }
            }
            .buttonStyle(FanousButtonStyle(.secondary))
            .fixedSize()
            .accessibilityLabel(l10n("viewer.comments.title"))
            .accessibilityIdentifier("watch-comments")
        }
    }

    /// Subscribe / Subscribed and, once subscribed, the bell menu: on the watch page and a channel page.
    struct SubscribeControls: View {
        @Environment(\.l10n) private var l10n
        let model: WatchEngagementModel
        let actions: ViewerActions
        let idPrefix: String

        var body: some View {
            if !actions.isHidden(.subscribe) {
                HStack(spacing: FanousScale.spacingMd) {
                    if model.isSubscribed, !actions.isHidden(.bell) { bellMenu }
                    subscribeButton
                }
            }
        }

        private var subscribeButton: some View {
            Button {
                Task { await model.toggleSubscription() }
            } label: {
                Text(l10n(model.isSubscribed ? "viewer.actions.subscribed" : "viewer.actions.subscribe"))
                    .lineLimit(1)
            }
            .buttonStyle(FanousButtonStyle(model.isSubscribed ? .secondary : .primary))
            .accessibilityAddTraits(model.isSubscribed ? .isSelected : [])
            .accessibilityIdentifier("\(idPrefix)-subscribe")
        }

        private var bellMenu: some View {
            Menu {
                ForEach(BellLevel.allCases, id: \.self) { level in
                    Button {
                        Task { await model.setBell(level) }
                    } label: {
                        if model.bell == level {
                            Label(l10n("viewer.bell.\(level.rawValue)"), systemImage: "checkmark")
                        } else {
                            Text(l10n("viewer.bell.\(level.rawValue)"))
                        }
                    }
                    .accessibilityIdentifier("\(idPrefix)-bell-\(level.rawValue)")
                }
            } label: {
                Image(systemName: Self.bellIcon(model.bell))
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(Fanous.textPrimary)
                    .frame(width: 44, height: 44)
                    .fanousMaterial(.control, .circle)
                    .contentShape(Circle())
                    .accessibilityLabel(l10n("viewer.bell.title"))
                    .accessibilityValue(l10n("viewer.bell.\((model.bell ?? .highlights).rawValue)"))
            }
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
            .accessibilityIdentifier("\(idPrefix)-bell")
        }

        static func bellIcon(_ level: BellLevel?) -> String {
            switch level {
            case .all: "bell.and.waves.left.and.right.fill"
            case .some(BellLevel.none): "bell.slash"
            default: "bell"
            }
        }
    }

    /// What is being reported in the app.
    struct ReportSubject: Identifiable, Hashable {
        let target: ReportTarget
        let id: String
    }

    /// "Report video" and "Report channel" in a page's actions menu: the in-app report when signed in, the web's report
    /// page for a guest (App Store 1.2: reporting never needs an account).
    struct ReportMenuItems: View {
        @Environment(\.l10n) private var l10n
        let videoID: String
        let channelID: String?
        let webBaseURL: URL
        let actions: ViewerActions?
        @Binding var reporting: ReportSubject?

        var body: some View {
            item(
                .video, id: videoID, key: "safety.report.video", identifier: "report-video",
                url: ViewerReportURL.video(id: videoID, language: l10n.language.rawValue, webBaseURL: webBaseURL))
            if let channelID, !channelID.isEmpty {
                item(
                    .channel, id: channelID, key: "safety.report.channel", identifier: "report-channel",
                    url: ViewerReportURL.channel(id: channelID, language: l10n.language.rawValue, webBaseURL: webBaseURL))
            }
        }

        @ViewBuilder
        private func item(_ target: ReportTarget, id: String, key: String, identifier: String, url: URL) -> some View {
            if let actions, actions.isSignedIn, !actions.isHidden(.report) {
                Button {
                    reporting = ReportSubject(target: target, id: id)
                } label: {
                    Label(l10n(key), systemImage: "flag")
                }
                .accessibilityIdentifier(identifier)
            } else {
                Link(destination: url) { Label(l10n(key), systemImage: "flag") }
                    .accessibilityIdentifier(identifier)
            }
        }
    }

    /// The reason a viewer action was refused, at the bottom of the page until dismissed.
    struct ViewerActionToast: View {
        @Environment(\.l10n) private var l10n
        let actions: ViewerActions

        var body: some View {
            if let notice = actions.notice ?? ViewerBlockStore.shared.notice {
                HStack(spacing: FanousScale.spacingMd) {
                    Text(l10n(notice)).fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("action-notice")
                    Button(l10n("common.dismiss")) {
                        actions.notice = nil
                        ViewerBlockStore.shared.notice = nil
                    }
                    .buttonStyle(FanousButtonStyle(.secondary))
                    .accessibilityIdentifier("action-notice-dismiss")
                }
                .padding(FanousScale.spacingMd)
                .fanousMaterial(.raised) { .rounded($0.md) }
                .padding(FanousScale.spacingLg)
                .frame(maxWidth: 560)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }
#endif
