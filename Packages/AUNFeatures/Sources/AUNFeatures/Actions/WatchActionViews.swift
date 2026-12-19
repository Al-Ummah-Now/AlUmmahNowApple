#if os(iOS) || os(macOS)
    import AUNAccount
    import AUNCoreBridge
    import AUNDesign
    import SwiftUI

    /// Under the title, as on the web's watch page: the channel with Subscribe and its bell, then Like and Save. A guest
    /// who taps one is asked to sign in first.
    struct WatchActionBar: View {
        @Environment(\.l10n) private var l10n
        @State private var model: WatchEngagementModel
        @State private var saving = false
        let video: Video
        let actions: ViewerActions

        init(video: Video, actions: ViewerActions) {
            self.video = video
            self.actions = actions
            _model = State(initialValue: WatchEngagementModel(videoID: video.id, channelID: video.channelID, actions: actions))
        }

        var body: some View {
            VStack(alignment: .leading, spacing: FanousScale.spacingMd) {
                if model.channelID != nil { channelRow }
                HStack(spacing: FanousScale.spacingSm) {
                    if !actions.isHidden(.like) { likeButton }
                    if !actions.isHidden(.save) { saveButton }
                    Spacer(minLength: 0)
                }
            }
            .task(id: actions.isSignedIn) { await model.load() }
            .sheet(isPresented: $saving) {
                SaveToPlaylistSheet(videoID: video.id, actions: actions)
            }
        }

        private var channelName: String {
            model.channel?.displayName(l10n.language) ?? video.displayChannelName(l10n.language) ?? ""
        }

        private var channelRow: some View {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: FanousScale.spacingMd) {
                    channelIdentity.fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: FanousScale.spacingSm)
                    subscriptionControls.fixedSize(horizontal: true, vertical: false)
                }
                .frame(minWidth: 320)

                VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                    channelIdentity
                    subscriptionControls
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain)
        }

        private var channelIdentity: some View {
            HStack(spacing: FanousScale.spacingMd) {
                AvatarView(name: channelName, url: model.channel?.avatarURL, size: 40, ring: false)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(channelName).fanousFont(.label).fontWeight(.semibold).foregroundStyle(Fanous.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("watch-channel-name")
                    if let count = model.subscriberCount {
                        Text(DisplayFormat.subscribers(count, l10n)).fanousFont(.caption)
                            .foregroundStyle(Fanous.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("watch-subscribers")
                    }
                }
            }
        }

        @ViewBuilder private var subscriptionControls: some View {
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
            .accessibilityIdentifier("watch-subscribe")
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
                    .accessibilityIdentifier("watch-bell-\(level.rawValue)")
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
            .accessibilityIdentifier("watch-bell")
        }

        static func bellIcon(_ level: BellLevel?) -> String {
            switch level {
            case .all: "bell.and.waves.left.and.right.fill"
            case .some(.none): "bell.slash"
            default: "bell"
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
            if let notice = actions.notice {
                HStack(spacing: FanousScale.spacingMd) {
                    Text(l10n(notice)).fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("action-notice")
                    Button(l10n("common.dismiss")) { actions.notice = nil }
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
