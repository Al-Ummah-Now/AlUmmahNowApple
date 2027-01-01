#if os(iOS) || os(macOS)
    import AUNAccount
    import AUNCoreBridge
    import AUNDesign
    import SwiftUI

    /// A channel's community posts, the Posts tab of its page: each with its likes, poll, comments and the menu with
    /// Report and Block.
    struct ChannelPostsView: View {
        @Environment(\.l10n) private var l10n
        @Environment(\.openViewerDestination) private var openDestination
        @State private var model: ChannelPageModel
        @State private var reporting: ReportSubject?
        @State private var blockingAuthor: CommunityPost?
        @State private var commenting: CommunityPost?
        @State private var composing = false
        @State private var editedPost: CommunityPost?
        @State private var deletingPost: CommunityPost?
        @State private var draft = ""
        @State private var sending = false
        @State private var pause = SendPause()
        @State private var tooOften = false
        /// Another number reads the posts again (pull to refresh).
        private let refresh: Int
        private let isOnePost: Bool
        /// One post's page has its comments under it, and its Comments button goes there.
        private let showComments: () -> Void
        private let actions: ViewerActions
        private let openVideo: (String) -> Void

        init(
            channelID: String, actions: ViewerActions, refresh: Int = 0, postID: String? = nil,
            showComments: @escaping () -> Void = {},
            openVideo: @escaping (String) -> Void
        ) {
            self.refresh = refresh
            self.actions = actions
            self.openVideo = openVideo
            isOnePost = postID != nil
            self.showComments = showComments
            _model = State(
                initialValue: ChannelPageModel(channelID: channelID, actions: actions, tab: .posts, postID: postID))
        }

        private var blockStore: ViewerBlockStore { .shared }

        var body: some View {
            posts
                .task(id: [actions.identityKey ?? "", "\(refresh)"]) { await model.loadPosts() }
                .sheet(isPresented: $composing) {
                    VStack(alignment: .leading, spacing: FanousScale.spacingMd) {
                        #if os(iOS)
                            Text(l10n(editedPost == nil ? "viewer.post.new" : "viewer.comments.edit")).fanousFont(.title)
                                .foregroundStyle(Fanous.textPrimary)
                        #endif
                        HStack(alignment: .top, spacing: FanousScale.spacingSm) {
                            ActingAvatar(actions: actions)
                            TextEditor(text: $draft)
                                #if os(macOS)
                                    // The sheet grew with every line, until its buttons were below the screen.
                                    .frame(minHeight: 120, maxHeight: 300)
                                #else
                                    .frame(minHeight: 120)
                                #endif
                                .fanousFieldFont(.body, severalLines: true)
                                .foregroundStyle(Fanous.textPrimary)
                                .scrollContentBackground(.hidden)
                                #if os(macOS)
                                    .scrollBarOnlyWhenNeeded()
                                    .fanousFieldBox()
                                #else
                                    .padding(FanousScale.spacingSm)
                                    .fanousMaterial(.control) { .rounded($0.md) }
                                #endif
                                .accessibilityLabel(l10n(editedPost == nil ? "viewer.post.new" : "viewer.comments.edit"))
                                .accessibilityIdentifier("post-draft")
                        }
                        if tooOften { TooOftenText() }
                    }
                    .padding()
                    .overlay(alignment: .bottom) { ViewerActionToast(actions: actions) }
                    .fanousPage()
                    #if os(macOS)
                        .macSheetTitle(l10n(editedPost == nil ? "viewer.post.new" : "viewer.comments.edit"))
                    #endif
                    .sheetActions(
                        cancelIdentifier: "post-cancel", hasDraft: draft != (editedPost?.content ?? ""), isSending: sending
                    ) {
                        Button(l10n("viewer.post.publish")) { Task { await savePost() } }
                            .disabled(
                                sending || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draft.count > 5000
                            )
                            .accessibilityIdentifier("post-publish")
                    }
                    #if os(iOS)
                        .presentationBackground { FanousSurfaceKind(kind: .page, shape: .rect) }
                    #endif
                }
                .confirmationDialog(
                    l10n("viewer.post.deleteTitle"),
                    isPresented: Binding(get: { deletingPost != nil }, set: { if !$0 { deletingPost = nil } }),
                    presenting: deletingPost
                ) { post in
                    Button(l10n("viewer.comments.delete"), role: .destructive) {
                        Task {
                            do {
                                try await actions.community.deletePost(post)
                                await model.loadPosts()
                            } catch { await actions.failed(error, .community) }
                        }
                    }
                }
                .sheet(item: $reporting) { subject in ReportSheet(subject: subject, actions: actions) }
                .sheet(item: $commenting) { post in
                    PostCommentsSheet(post: post, actions: actions) { model.commentsChanged(post, count: $0) }
                }
                .sheet(item: $blockingAuthor) { post in
                    ViewerBlockConfirmSheet(
                        title: l10n("safety.block.channelTitle", post.displayChannelName(l10n.language)),
                        message: l10n(ViewerBlockStore.shared.text("safety.block.channelMessage"))
                    ) {
                        blockStore.blockChannel(id: post.channelID, name: post.displayChannelName(l10n.language))
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("channel-posts")
        }

        private func compose(_ post: CommunityPost?) {
            editedPost = post
            draft = post?.content ?? ""
            tooOften = false
            composing = true
        }

        private func savePost() async {
            guard !sending, actions.canManagePosts(in: model.channelID) else { return }
            tooOften = pause.isOn
            guard !tooOften else { return }
            sending = true
            defer { sending = false }
            do {
                if let editedPost {
                    try await actions.community.editPost(editedPost, content: draft)
                } else {
                    try await actions.community.createPost(channelID: model.channelID, content: draft)
                }
                composing = false
                await model.loadPosts()
            } catch {
                tooOften = pause.begins(after: error)
                if !tooOften { await actions.failed(error, .community) }
            }
        }

        @ViewBuilder private var posts: some View {
            switch model.postsPhase {
            case .loading: ThemeLoader().frame(maxWidth: .infinity, minHeight: 200)
            case .failed: ErrorStateView { Task { await model.loadPosts() } }
            case .loaded:
                if !isOnePost && actions.canManagePosts(in: model.channelID) && !actions.isHidden(.community) {
                    Button(l10n("viewer.post.new")) { compose(nil) }.buttonStyle(FanousButtonStyle(.secondary))
                        .accessibilityIdentifier("post-new")
                }
                let shown = model.posts.filter { !blockStore.isPersonBlocked(id: $0.userID) }
                if isOnePost, shown.isEmpty || actions.isHidden(.community) {
                    PostNotFoundView()
                } else if shown.isEmpty || actions.isHidden(.community) {
                    EmptyStateView(title: l10n("viewer.channel.noPosts")).accessibilityIdentifier("channel-posts-empty")
                } else {
                    LazyVStack(spacing: FanousScale.spacingLg) {
                        ForEach(shown) { post in
                            PostCard(
                                post: post, ownPhoto: actions.currentChannelID == post.channelID ? actions.authorPhoto : nil,
                                edit: actions.canManagePosts(in: post.channelID) ? { compose(post) } : nil,
                                delete: actions.canManagePosts(in: post.channelID) ? { deletingPost = post } : nil,
                                isVoting: model.voting == post.id,
                                like: { Task { await model.toggleLike(post) } },
                                vote: { options in Task { await model.vote(post, options: options) } },
                                comment: { if isOnePost { showComments() } else { commenting = post } },
                                report: {
                                    Task {
                                        guard await actions.ensureSignedIn() else { return }
                                        reporting = ReportSubject(target: .post, id: post.id)
                                    }
                                },
                                block: { blockingAuthor = post },
                                openVideo: openVideo,
                                openChannel: isOnePost ? openDestination.map { open in { open(.channel(post.channelID)) } } : nil
                            )
                            if isOnePost {
                                PostCommentsBlock(post: post, actions: actions) { model.commentsChanged(post, count: $0) }
                                    .id(ChannelPostPage.comments)
                            }
                        }
                        if model.postsHasMore {
                            Button(l10n("viewer.comments.more")) { Task { await model.loadMorePosts() } }
                                .buttonStyle(FanousButtonStyle(.secondary))
                                .accessibilityIdentifier("channel-posts-more")
                        }
                    }
                }
            }
        }
    }

    /// One community post: who and when, the text, its images, the video it links, its poll, and Like, Comments and the
    /// menu with Report and Block.
    struct PostCard: View {
        @Environment(\.l10n) private var l10n
        @State private var chosen: Set<String> = []
        let post: CommunityPost
        let ownPhoto: URL?
        let edit: (() -> Void)?
        let delete: (() -> Void)?
        let isVoting: Bool
        let like: () -> Void
        let vote: ([String]) -> Void
        let comment: () -> Void
        let report: () -> Void
        let block: () -> Void
        let openVideo: (String) -> Void
        /// Its channel, from a page that is not the channel's.
        var openChannel: (() -> Void)?

        private var name: String { post.displayChannelName(l10n.language) }

        var body: some View {
            VStack(alignment: .leading, spacing: FanousScale.spacingMd) {
                HStack(spacing: FanousScale.spacingSm) {
                    if let openChannel {
                        Button(action: openChannel) { author.frame(minHeight: 44).contentShape(Rectangle()) }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("post-channel-\(post.id)")
                    } else {
                        author
                    }
                    Spacer(minLength: 0)
                    if post.pinned {
                        Label(l10n("viewer.comments.pinned"), systemImage: "pin").fanousFont(.caption)
                            .foregroundStyle(Fanous.textSecondary)
                            .accessibilityIdentifier("post-pinned-\(post.id)")
                    }
                    menu
                }
                if !post.content.isEmpty {
                    Text(post.text).fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("post-text-\(post.id)")
                }
                ForEach(Array(post.images.prefix(4).enumerated()), id: \.offset) { _, image in
                    ThumbnailImage(url: image.url)
                        .aspectRatio(
                            image.width.flatMap { w in image.height.map { w / max($0, 1) } } ?? 16 / 9, contentMode: .fit
                        )
                        .accessibilityHidden(true)
                }
                if let videoID = post.videoID {
                    Button {
                        openVideo(videoID)
                    } label: {
                        Label(l10n("viewer.post.watchVideo"), systemImage: "play.rectangle")
                    }
                    .buttonStyle(FanousButtonStyle(.secondary))
                    .accessibilityIdentifier("post-video-\(post.id)")
                }
                if let poll = post.poll { pollView(poll) }
                HStack(spacing: FanousScale.spacingLg) {
                    Button(action: like) {
                        Label {
                            Text(DisplayFormat.count(post.likes, l10n.language))
                        } icon: {
                            Image(systemName: post.viewerHasLiked ? "hand.thumbsup.fill" : "hand.thumbsup")
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .accessibilityLabel(l10n("viewer.actions.like"))
                    .accessibilityValue(DisplayFormat.count(post.likes, l10n.language))
                    .accessibilityAddTraits(post.viewerHasLiked ? .isSelected : [])
                    .accessibilityIdentifier("post-like-\(post.id)")
                    Button(action: comment) {
                        Label(DisplayFormat.comments(post.comments, l10n), systemImage: "bubble.left")
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("post-comments-\(post.id)")
                    Spacer(minLength: 0)
                }
                .fanousFont(.caption)
                .foregroundStyle(Fanous.textSecondary)
                .buttonStyle(.plain)
            }
            .padding(FanousScale.spacingLg)
            .fanousMaterial(.card) { .rounded($0.lg) }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("post-\(post.id)")
        }

        private var author: some View {
            HStack(spacing: FanousScale.spacingSm) {
                AvatarView(name: name, url: ownPhoto ?? post.channelAvatar, size: 32, ring: false).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(name).fanousFont(.caption).fontWeight(.semibold).foregroundStyle(Fanous.textPrimary)
                        .lineLimit(1)
                    if let date = post.createdAt {
                        Text(DisplayFormat.published(date, to: Date(), l10n.language)).fanousFont(.caption)
                            .foregroundStyle(Fanous.textSecondary)
                    }
                }
            }
        }

        private var menu: some View {
            Menu {
                if let edit { Button(l10n("viewer.comments.edit"), action: edit) }
                if let delete { Button(l10n("viewer.comments.delete"), role: .destructive, action: delete) }
                Button(action: report) { Label(l10n("viewer.report.post"), systemImage: "flag") }
                    .accessibilityIdentifier("post-report-\(post.id)")
                Button(action: block) { Label(l10n("safety.block.channel"), systemImage: "hand.raised.slash") }
                    .accessibilityIdentifier("post-block-\(post.id)")
            } label: {
                Image(systemName: "ellipsis")
                    .foregroundStyle(Fanous.textSecondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .accessibilityLabel(l10n("safety.moreActionsFor", name))
            }
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
            .accessibilityIdentifier("post-menu-\(post.id)")
        }

        @ViewBuilder private func pollView(_ poll: CommunityPost.Poll) -> some View {
            let voted = !post.viewerPollVote.isEmpty
            VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                if !poll.question.isEmpty {
                    Text(poll.question).fanousFont(.label).fontWeight(.semibold).foregroundStyle(Fanous.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(poll.options) { option in
                    if voted {
                        result(option, mine: post.viewerPollVote.contains(option.id))
                    } else {
                        CheckRow(title: option.text ?? "", isOn: chosen.contains(option.id)) {
                            if poll.multipleChoice {
                                if chosen.contains(option.id) { chosen.remove(option.id) } else { chosen.insert(option.id) }
                            } else {
                                vote([option.id])
                            }
                        }
                        .disabled(isVoting)
                        .accessibilityIdentifier("poll-option-\(option.id)")
                    }
                }
                if poll.multipleChoice, !voted {
                    Button(l10n("viewer.post.vote")) { vote(Array(chosen)) }
                        .buttonStyle(FanousButtonStyle(.primary))
                        .disabled(chosen.isEmpty || isVoting)
                        .accessibilityIdentifier("poll-vote-\(post.id)")
                }
                Text(DisplayFormat.votes(poll.totalVotes, l10n)).fanousFont(.caption)
                    .foregroundStyle(Fanous.textSecondary)
                    .accessibilityIdentifier("poll-total-\(post.id)")
            }
            .padding(FanousScale.spacingMd)
            .fanousMaterial(.control) { .rounded($0.md) }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("poll-\(post.id)")
        }

        private func result(_ option: CommunityPost.PollOption, mine: Bool) -> some View {
            let share = max(0, min(100, option.percentage)) / 100
            return HStack(spacing: FanousScale.spacingSm) {
                if mine {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Fanous.accent)
                        .accessibilityLabel(l10n("viewer.post.yourVote"))
                }
                Text(option.text ?? "").fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                Spacer(minLength: FanousScale.spacingSm)
                Text(DisplayFormat.percent(share, l10n.language)).fanousFont(.caption).monospacedDigit()
                    .foregroundStyle(Fanous.textSecondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(alignment: .leading) {
                GeometryReader { geometry in
                    Rectangle().fill(Fanous.accent.opacity(mine ? 0.28 : 0.14))
                        .frame(width: geometry.size.width * share)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("poll-result-\(option.id)")
        }
    }

    /// A post's comments in a sheet, with the same composer, replies and menus as a video's.
    struct PostCommentsSheet: View {
        @Environment(\.l10n) private var l10n
        @State private var model: CommentsModel
        @State private var forms = CommentForms()
        let changed: (Int) -> Void

        init(post: CommunityPost, actions: ViewerActions, changed: @escaping (Int) -> Void) {
            _model = State(initialValue: CommentsModel(service: actions.community.comments(of: post), actions: actions))
            self.changed = changed
        }

        var body: some View {
            ActionSheetFrame(title: l10n("viewer.comments.title"), doneIdentifier: "post-comments-done", fullHeight: true) {
                ScrollView {
                    CommentsSection(model: model, forms: forms).padding()
                }
                .overlay(alignment: .bottom) { ViewerActionToast(actions: model.actions) }
            }
            .commentForms(forms, model: model)
            .onChange(of: model.count) { _, count in changed(count) }
        }
    }
#endif
