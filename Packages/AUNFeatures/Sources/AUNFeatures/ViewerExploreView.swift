import AUNCoreBridge
import AUNDesign
import SwiftUI

struct ViewerExploreView: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.openViewerDestination) private var openDestination
    @State private var language = ""
    @State private var page: ViewerExplorePage?
    @State private var failed = false
    @State private var retry = 0
    @State private var trending: ViewerExplorePage.Rail?
    @State private var streams: [LiveStream] = []
    let live: any LiveServicing
    let openLive: (String) -> Void
    let service: any ViewerExploring
    let openVideo: (String) -> Void

    var body: some View {
        List {
            Picker(l10n("viewer.explore.language"), selection: $language) {
                Text(l10n("viewer.search.all")).tag("")
                Text(l10n("viewer.explore.en")).tag("en")
                Text(l10n("viewer.explore.ar")).tag("ar")
            }
            .fanousRows()
            if let page {
                ForEach(page.seasonal) { rail in
                    Section(rail.title.value(for: l10n.language, fallback: rail.id)) {
                        videoRail(rail.videos).fanousCardsRow()
                    }
                }
                if let trending, !trending.videos.isEmpty {
                    Section(l10n("viewer.explore." + trending.id)) {
                        videoRail(trending.videos).fanousCardsRow()
                    }
                }
                if !streams.isEmpty {
                    Section(l10n("live.title")) {
                        ForEach(streams) { stream in Button(stream.title) { openLive(stream.id) } }
                    }
                    .fanousRows()
                }
                if !page.categories.isEmpty {
                    Section(l10n("viewer.explore.categories")) {
                        ForEach(page.categories, id: \.value) { item in
                            ExploreTopicRow(topic: item, language: language, service: service, openVideo: openVideo)
                        }
                    }
                    .fanousRows()
                }
                if !page.newChannels.isEmpty {
                    Section(l10n("viewer.explore.channels")) {
                        ForEach(page.newChannels) { channel in
                            ExploreChannelRow(channel: channel, language: language, service: service, openVideo: openVideo)
                        }
                    }
                    .fanousRows()
                }
            } else if failed {
                Button(l10n("common.retry")) { retry += 1 }.fanousRows()
            } else {
                ProgressView().fanousRows()
            }
        }
        .fanousListPage()
        .navigationTitle(l10n("viewer.explore.title"))
        .task { streams = (try? await live.streams(.live, event: nil)) ?? [] }
        .task(id: language) {
            trending = nil
            let result = try? await service.trending(language: language.isEmpty ? nil : language)
            if !Task.isCancelled { trending = result }
        }
        .task(id: language + String(retry)) {
            page = nil
            failed = false
            do {
                let result = try await service.explore(language: language.isEmpty ? nil : language)
                try Task.checkCancellation()
                page = result
            } catch { if !Task.isCancelled { failed = true } }
        }
    }

    #if os(iOS)
        @Environment(\.horizontalSizeClass) private var sizeClass
    #endif

    private var visibleCards: Int {
        #if os(tvOS) || os(macOS)
            3
        #else
            sizeClass == .compact ? 1 : 2
        #endif
    }

    private func videoRail(_ videos: [ViewerExplorePage.Entry]) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 16) {
                ForEach(videos) { video in
                    Button {
                        openDestination(video.card, video: openVideo)
                    } label: {
                        VideoCardContent(video: video.card).tvCardInset()
                    }
                    #if os(tvOS)
                        .buttonStyle(.card)
                    #else
                        .buttonStyle(.plain)
                    #endif
                    .containerRelativeFrame(.horizontal, count: visibleCards, span: 1, spacing: 16)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        // `.never`: the Mac keeps drawing a `.hidden` scroller under the rail when a mouse is connected.
        .scrollIndicators(.never)
    }
}

/// A topic on Explore, and where a search found nothing: opens the topic's videos.
struct ExploreTopicRow: View {
    @Environment(\.l10n) private var l10n
    let topic: ViewerExplorePage.Category
    /// The content language picked on Explore; empty for all.
    var language = ""
    let service: any ViewerSearching
    let openVideo: (String) -> Void

    var body: some View {
        let title = topic.label.value(for: l10n.language, fallback: topic.value)
        NavigationLink {
            ExploreVideosView(
                title: title, service: service, query: .videos(category: topic.value, language: language),
                openVideo: openVideo)
        } label: {
            HStack {
                Text(title); Spacer(); Text(DisplayFormat.count(topic.count, l10n.language))
                #if os(tvOS)
                    TVRowChevron()
                #endif
            }
        }
        .accessibilityIdentifier("explore-topic-\(topic.value)")
    }
}

/// A channel on Explore, and where a search found nothing: opens the channel's page.
struct ExploreChannelRow: View {
    @Environment(\.l10n) private var l10n
    let channel: ViewerExplorePage.Channel
    var language = ""
    let service: any ViewerSearching
    let openVideo: (String) -> Void

    var body: some View {
        let title = channel.nameLocalized?.value(for: l10n.language, fallback: channel.name) ?? channel.name
        NavigationLink {
            if let collections = service as? any ViewerCollectionsServing {
                ViewerCollectionView(
                    id: channel.id, title: title, playlist: false, service: collections, openVideo: openVideo)
            } else {
                ExploreVideosView(
                    title: title, service: service, query: .videos(channel: channel.id, language: language),
                    openVideo: openVideo)
            }
        } label: {
            #if os(tvOS)
                HStack {
                    Text(title); Spacer(); TVRowChevron()
                }
            #else
                Text(title)
            #endif
        }
        .accessibilityIdentifier("explore-channel-\(channel.id)")
    }
}

extension ViewerSearchQuery {
    fileprivate static func videos(category: String? = nil, channel: String? = nil, language: String) -> Self {
        var query = Self(text: "")
        query.type = "video"
        query.category = category
        query.channelID = channel
        query.language = language.isEmpty ? nil : language
        return query
    }
}

struct ExploreVideosView: View {
    @Environment(\.l10n) private var l10n
    @State private var items: [ViewerSearchItem] = []
    @State private var cursor: String?
    @State private var revision = 0
    @State private var loading = true
    @State private var failed = false
    let title: String
    let service: any ViewerSearching
    let query: ViewerSearchQuery
    let openVideo: (String) -> Void

    var body: some View {
        List {
            #if os(tvOS)
                TVPageTitle(title)
            #endif
            if !items.isEmpty {
                Section {
                    ViewerPosterGrid {
                        ForEach(items, id: \.id) { item in
                            if let video = item.video {
                                ViewerPosterButton(video: video.card(id: item.id)) { openVideo(item.id) }
                            }
                        }
                    }
                    .fanousCardsRow()
                }
            }
            Group {
                if loading {
                    ProgressView()
                } else if failed {
                    Button(l10n("common.retry")) { revision += 1 }
                } else if cursor != nil {
                    Button(l10n("viewer.search.more")) { revision += 1 }
                } else if items.isEmpty {
                    Text(l10n("viewer.search.empty"))
                }
            }
            .fanousRows()
        }
        .fanousListPage()
        .barTitle(title)
        .task(id: revision) {
            loading = true
            failed = false
            var request = query
            request.cursor = cursor
            do {
                let result = try await service.search(request)
                try Task.checkCancellation()
                var ids = Set(items.map(\.id))
                items += result.results.filter { ids.insert($0.id).inserted }
                cursor = result.nextCursor
            } catch { if !Task.isCancelled { failed = true } }
            loading = false
        }
    }
}
