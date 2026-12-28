import AUNCoreBridge
import AUNDesign
import AUNPlayer
import SwiftUI

struct ViewerShortsView: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.viewerSubscriptionSession) private var session
    @State private var likedIDs: Set<String> = []
    @State private var reactionCounts: [String: Int] = [:]
    @State private var reactionReady = false
    @State private var items: [ViewerSearchItem] = []
    @State private var index = 0
    @State private var cursor: String?
    @State private var request = 0
    @State private var failed = false
    @State private var loading = true
    let service: any ViewerSearching
    let catalog: any CatalogServicing
    let environment: AppEnvironment
    let openVideo: (String) -> Void

    private var engagement: (any ViewerShortEngagementServing)? { catalog as? any ViewerShortEngagementServing }
    private var hasNext: Bool { index + 1 < items.count || (!loading && cursor?.isEmpty == false) }

    var body: some View {
        VStack {
            if items.indices.contains(index) {
                let item = items[index]
                ShortPlayer(
                    id: item.id, catalog: catalog, engagement: engagement, environment: environment,
                    liked: likedIDs.contains(item.id), likesCount: reactionCounts[item.id], reactionReady: reactionReady,
                    onReaction: { liked, count in
                        if liked { likedIDs.insert(item.id) } else { likedIDs.remove(item.id) }
                        reactionCounts[item.id] = count
                    }, openVideo: openVideo
                )
                .id(item.id)
                #if os(iOS)
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 45).onEnded { value in
                            guard abs(value.translation.height) > abs(value.translation.width) else { return }
                            if value.translation.height < 0 { next() } else { previous() }
                        }
                    )
                    .accessibilityAdjustableAction { direction in
                        if direction == .increment { next() } else if direction == .decrement { previous() }
                    }
                #endif
                #if !os(iOS)
                    HStack(spacing: FanousScale.spacingMd) {
                        Button(action: previous) {
                            Label(l10n("viewer.short.previous"), systemImage: "arrow.up").labelStyle(.iconOnly)
                        }
                        .accessibilityIdentifier("viewer-short-previous")
                        .disabled(index == 0)
                        Button(action: next) {
                            Label(l10n("viewer.short.next"), systemImage: "arrow.down").labelStyle(.iconOnly)
                        }
                        .accessibilityIdentifier("viewer-short-next")
                        .disabled(!hasNext)
                    }
                    .buttonStyle(FanousButtonStyle(.secondary, size: .tenFoot))
                #endif
            }
            if loading {
                ProgressView()
            } else if failed {
                Button(l10n("common.retry")) { request += 1 }
            } else if items.isEmpty {
                Text(l10n("viewer.search.empty"))
            }
        }
        .padding()
        // The whole screen, also while the first video loads.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .fanousPage()
        .navigationTitle(l10n("viewer.search.short"))
        #if os(iOS) || os(macOS)
            .fanousHeaderBar()
        #endif
        #if os(macOS)
            .focusable()
            .focusEffectDisabled()
            .onKeyPress(.upArrow) {
                previous(); return .handled
            }
            .onKeyPress(.downArrow) {
                next(); return .handled
            }
        #endif
        .task(id: session.generation) {
            reactionReady = false
            do {
                likedIDs = try await engagement?.likedVideoIDs() ?? []
                try Task.checkCancellation()
                reactionReady = true
            } catch {
                if !Task.isCancelled { reactionReady = true }
            }
        }
        .task(id: request) {
            loading = true
            failed = false
            var query = ViewerSearchQuery(text: "")
            query.type = "video"
            query.format = "short"
            query.sort = "date"
            query.cursor = cursor
            do {
                let page = try await service.search(query)
                try Task.checkCancellation()
                let previousCount = items.count
                var ids = Set(items.map(\.id))
                items += page.results.filter { $0.type == "video" && ids.insert($0.id).inserted }
                if previousCount < items.count { index = previousCount }
                cursor = page.nextCursor == cursor ? nil : page.nextCursor
            } catch { if !Task.isCancelled { failed = true } }
            loading = false
        }
    }

    private func previous() {
        if index > 0 { index -= 1 }
    }

    private func next() {
        guard hasNext else { return }
        if index + 1 < items.count { index += 1 } else { request += 1 }
    }
}

private struct ShortPlayer: View {
    @Environment(\.l10n) private var l10n
    @State private var model: WatchViewModel
    @State private var profile: ViewerChannelProfile?
    @State private var comments = false
    @State private var sharing = false

    let catalog: any CatalogServicing
    let engagement: (any ViewerShortEngagementServing)?
    let environment: AppEnvironment
    let liked: Bool
    let likesCount: Int?
    let reactionReady: Bool
    let onReaction: (Bool, Int) -> Void
    let openVideo: (String) -> Void

    init(
        id: String, catalog: any CatalogServicing, engagement: (any ViewerShortEngagementServing)?,
        environment: AppEnvironment, liked: Bool, likesCount: Int?, reactionReady: Bool,
        onReaction: @escaping (Bool, Int) -> Void, openVideo: @escaping (String) -> Void
    ) {
        _model = State(initialValue: WatchViewModel(videoID: id, catalog: catalog))
        self.catalog = catalog
        self.engagement = engagement
        self.environment = environment
        self.liked = liked
        self.likesCount = likesCount
        self.reactionReady = reactionReady
        self.onReaction = onReaction
        self.openVideo = openVideo
    }

    var body: some View {
        Group {
            switch model.state {
            case .loading:
                ProgressView()
            case .failed:
                ErrorStateView { Task { await load() } }
            case .loaded(let content):
                if content.video.isPlayable && !model.isHeldBack {
                    short(content.video)
                } else {
                    Text(l10n("viewer.playlist.unavailable"))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task { await load() }
        .onDisappear { model.player.stop() }
    }

    /// The channel's picture is no smaller than the icons above it, which are far larger on Apple TV.
    private var channelPicture: CGFloat {
        #if os(tvOS)
            72
        #else
            40
        #endif
    }

    private func credits(_ video: Video) -> [CreditedChannel] { video.credits(l10n.language) }

    @ViewBuilder private func credit(_ video: Video) -> some View {
        let service = catalog as? any ViewerCollectionsServing
        #if os(tvOS)
            TVCreditRow(
                channels: credits(video), item: .video(video.id), namesOnly: video.madeForKids, service: service
            )
            .id(video.id)
        #else
            CreditedChannelsRow(
                channels: credits(video), item: .video(video.id), namesOnly: video.madeForKids, service: service
            )
            .id(video.id)
        #endif
    }

    @ViewBuilder private func channelLine(_ video: Video) -> some View {
        if !credits(video).isEmpty {
            credit(video)
        } else if let channel = video.displayChannelName(l10n.language) {
            Text(channel).foregroundStyle(Fanous.textMuted)
        }
    }

    private func short(_ video: Video) -> some View {
        HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                PlayerSurface(controller: model.player)
                    .aspectRatio(9.0 / 16.0, contentMode: .fit)
                    .clipShape(FanousShape.rounded(12))
                    #if os(macOS)
                        .accessibilityElement(children: .contain)
                        .accessibilityLabel(l10n("viewer.search.short"))
                    #endif
                    .accessibilityIdentifier("viewer-short-player")
                Text(video.displayTitle(l10n.language)).font(.headline)
                    .lineLimit(2)
                channelLine(video)
                VideoStatsText(video: video).font(.subheadline).foregroundStyle(Fanous.textMuted).lineLimit(1)
            }
            VStack(spacing: 12) {
                if let engagement {
                    ShortLikeButton(
                        id: video.id, engagement: engagement, liked: liked, count: likesCount ?? video.likesCount,
                        ready: reactionReady, onReaction: onReaction)
                    Button {
                        comments = true
                    } label: {
                        railLabel(
                            "text.bubble", title: l10n("viewer.short.comments"),
                            value: DisplayFormat.compact(Double(video.commentsCount), l10n.language))
                    }
                    .accessibilityIdentifier("viewer-short-comments")
                    .sheet(isPresented: $comments) {
                        ShortCommentsView(id: video.id, service: engagement)
                    }
                }
                if let url = shareURL(video) {
                    #if os(tvOS)
                        Button {
                            sharing = true
                        } label: {
                            railLabel("square.and.arrow.up", title: l10n("common.share"))
                        }
                        .fullScreenCover(isPresented: $sharing) {
                            VStack(spacing: 24) {
                                if let qr = TVReportPage.qrImage(for: url.absoluteString) {
                                    Image(uiImage: qr).interpolation(.none).resizable()
                                        .scaledToFit().frame(width: 360, height: 360)
                                }
                                Text(verbatim: url.absoluteString)
                                Button(l10n("common.done")) { sharing = false }
                            }
                        }
                    #else
                        ShareLink(item: url) { railLabel("square.and.arrow.up", title: l10n("common.share")) }
                    #endif
                }
                // A Short of several channels has them under its title, with the list that holds each one's Subscribe
                if credits(video).isEmpty, let id = video.channelID,
                    let collections = catalog as? any ViewerCollectionsServing, let profile
                {
                    NavigationLink {
                        ViewerCollectionView(
                            id: id, title: video.displayChannelName(l10n.language) ?? l10n("viewer.search.channel"),
                            playlist: false, service: collections, openVideo: openVideo)
                    } label: {
                        Group {
                            if let avatar = profile.avatarUrl {
                                ThumbnailImage(url: avatar, corners: 0, aspectRatio: 1).clipShape(Circle())
                            } else {
                                Image(systemName: "person.crop.circle.fill").resizable().scaledToFit()
                            }
                        }
                        .frame(width: channelPicture, height: channelPicture)
                        .accessibilityLabel(video.displayChannelName(l10n.language) ?? l10n("viewer.search.channel"))
                    }
                    .accessibilityIdentifier("viewer-short-channel")
                    ViewerChannelSubscribeButton(id: id, profile: profile, service: collections, showsCount: false)
                        .font(.caption)
                }
            }
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 4)
    }

    private func load() async {
        await model.load(language: l10n.language, includeRecommendations: false, resume: false)
        if case .loaded(let content) = model.state, let id = content.video.channelID,
            let collections = catalog as? any ViewerCollectionsServing
        {
            profile = try? await collections.channelProfile(id: id)
        }
    }

    private func shareURL(_ video: Video) -> URL? {
        let fallback = environment.webBaseURL.appending(path: l10n.language.rawValue)
            .appending(path: "shorts").appending(component: video.id)
        return ShortLinks.shareURL(
            for: .short(video.id), siteOrigin: environment.apiBaseURL, fallback: fallback,
            language: l10n.language, isPrivate: video.isPrivate)
    }
}

private struct ShortLikeButton: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.viewerSubscriptionSession) private var session
    @State private var busy = false
    @State private var error: String?
    let id: String
    let engagement: any ViewerShortEngagementServing
    let liked: Bool
    let count: Int
    let ready: Bool
    let onReaction: (Bool, Int) -> Void

    var body: some View {
        Button {
            Task { await react() }
        } label: {
            railLabel(
                liked ? "hand.thumbsup.fill" : "hand.thumbsup",
                title: l10n(liked ? "viewer.short.unlike" : "viewer.short.like"),
                value: DisplayFormat.compact(Double(count), l10n.language))
        }
        .disabled(!ready || busy)
        .accessibilityAddTraits(liked ? .isSelected : [])
        .fanousAlert(
            error.map { l10n($0) } ?? "",
            isPresented: Binding(
                get: { error != nil }, set: { if !$0 { error = nil } })
        ) {
            Button(l10n("common.done")) { error = nil }
        }
    }

    @MainActor private func react() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let updated = try await engagement.setVideoLike(id: id, liked: !liked)
            onReaction(!liked, updated ?? max(0, count + (liked ? -1 : 1)))
        } catch CoreError.signInRequired {
            if let requestSignIn = session.requestSignIn { requestSignIn() } else { error = "viewer.short.likeSignIn" }
        } catch {
            self.error = "viewer.short.likeFailed"
        }
    }
}

private func railLabel(_ icon: String, title: String, value: String? = nil) -> some View {
    VStack(spacing: 4) {
        Image(systemName: icon).font(.title2)
        if let value { Text(value).font(.caption.monospacedDigit()) }
    }
    .frame(minWidth: 44, minHeight: 44)
    .accessibilityLabel(title)
    .accessibilityValue(value ?? "")
}
