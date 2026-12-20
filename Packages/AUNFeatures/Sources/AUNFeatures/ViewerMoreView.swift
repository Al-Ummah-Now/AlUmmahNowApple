import AUNCoreBridge
import AUNDesign
import SwiftUI

struct ViewerMoreView: View {
    @Environment(\.l10n) private var l10n
    @State private var collections: [DuplicateLibraryCollection] = []
    let core: CoreBridge
    let signedIn: Bool
    let features: UserFeatures
    /// The native library, or one of its pages; without it the library rows open the web.
    var openLibrary: ((LibraryRoute?) -> Void)?
    let open: (ViewerDestination) -> Void

    var body: some View {
        List {
            Section {
                if signedIn, let service = core.subscriptions {
                    NavigationLink {
                        SubscriptionFeedView(service: service, catalog: core.catalog as? any ViewerCollectionsServing) {
                            open(.video($0))
                        }
                    } label: {
                        row("viewer.more.subscriptions", icon: "play.rectangle.on.rectangle")
                    }
                    .accessibilityIdentifier("viewer-subscriptions")
                }
                if features.isOn(.eventCalendar) {
                    NavigationLink {
                        ViewerCalendarList(service: core.events) { open(.live($0)) }
                    } label: {
                        row("events.title", icon: "calendar")
                    }
                    .accessibilityIdentifier("viewer-calendar")
                }
                if let service = core.catalog as? any ViewerSearching {
                    NavigationLink {
                        ViewerShortsView(
                            service: service, catalog: core.catalog, environment: core.environment,
                            openVideo: { open(.video($0)) })
                    } label: {
                        row("viewer.search.short", icon: "play.rectangle")
                    }
                }
            }
            if signedIn || !collections.isEmpty {
                Section {
                    if signedIn, let openLibrary {
                        libraryRows(openLibrary)
                    } else {
                        destinations(accountLinks)
                    }
                    if !collections.isEmpty, let service = core.duplicates {
                        NavigationLink {
                            ViewerDuplicateLibrary(service: service, collections: collections) {
                                collections = []
                                collections = (try? await core.loadDuplicateLibrary()) ?? []
                            }
                        } label: {
                            row("viewer.managePlaylists", icon: "list.bullet.rectangle")
                        }
                        .accessibilityIdentifier("viewer-manage-playlists")
                    }
                }
            }
            Section {
                // Settings → Islamic features: on this device, beside the account's settings (spec E21).
                if IslamicPreferences.shared.hasAnyFeature {
                    NavigationLink {
                        IslamicSettingsView()
                    } label: {
                        row("islamic.title", icon: "moon.stars", subtitle: "islamic.subtitle")
                    }
                    .accessibilityIdentifier("viewer-islamic")
                }
                destinations(settingsLinks)
                NavigationLink {
                    List { Section { destinations(informationLinks) } }
                        .navigationTitle(l10n("viewer.more.help"))
                        #if os(iOS) || os(macOS)
                            .fanousHeaderBar()
                        #endif
                } label: {
                    row("viewer.more.help", icon: "questionmark.circle")
                }
            }
        }
        #if os(macOS)
            .listStyle(.inset)
            .buttonStyle(.plain)
        #elseif os(iOS)
            .listStyle(.insetGrouped)
        #endif
        .navigationTitle(l10n("viewer.more.title"))
        .task { collections = (try? await core.loadDuplicateLibrary()) ?? [] }
    }

    private typealias Destination = (key: String, path: String, icon: String)

    private func row(_ key: String, icon: String, subtitle: String? = nil, external: Bool = false) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                #if os(tvOS)
                    .foregroundStyle(.secondary)
                #else
                    .foregroundStyle(Fanous.textSecondary)
                #endif
                .frame(width: 25)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                // On tvOS the system's colours, which turn dark on the white focused row; the theme's light text vanished.
                Text(l10n(key)).foregroundStyle(IslamicRowStyle.primary)
                if let subtitle {
                    Text(l10n(subtitle))
                        #if os(tvOS)
                            .font(.callout)
                        #else
                            .fanousFont(.caption)
                        #endif
                        .foregroundStyle(IslamicRowStyle.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            if external {
                Image(systemName: "arrow.up.forward")
                    .font(.caption)
                    .foregroundStyle(Fanous.textMuted)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 5)
        .contentShape(Rectangle())
    }

    /// The signed-in viewer's library in the app: the same rows as on the web, opening native pages.
    @ViewBuilder private func libraryRows(_ openLibrary: @escaping (LibraryRoute?) -> Void) -> some View {
        let rows: [(key: String, route: LibraryRoute?, icon: String, identifier: String)] = [
            ("viewer.more.library", nil, "person.crop.circle", "more-library"),
            ("viewer.more.history", .history, "clock.arrow.circlepath", "more-library-history"),
            ("viewer.more.later", .watchLater, "clock", "more-library-watch-later"),
            ("viewer.more.liked", .liked, "hand.thumbsup", "more-library-liked"),
        ]
        ForEach(rows, id: \.identifier) { item in
            Button {
                openLibrary(item.route)
            } label: {
                row(item.key, icon: item.icon)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(item.identifier)
        }
        destinations(accountLinks.filter { $0.path == "upload" })
    }

    private func destinations(_ links: [Destination]) -> some View {
        ForEach(links, id: \.path) { item in
            let url = core.environment.webBaseURL.appending(path: l10n.language.rawValue).appending(path: item.path)
            #if os(tvOS)
                NavigationLink {
                    VStack {
                        Text(l10n(item.key))
                        if let qr = TVReportPage.qrImage(for: url.absoluteString) {
                            Image(uiImage: qr).interpolation(.none).resizable().scaledToFit().frame(height: 400)
                        }
                        Text(verbatim: url.absoluteString)
                    }
                } label: {
                    row(item.key, icon: item.icon)
                }
            #else
                Link(destination: url) {
                    row(item.key, icon: item.icon, external: true)
                }
                .buttonStyle(.plain)
            #endif
        }
    }

    private var accountLinks: [Destination] {
        guard signedIn else { return [] }
        var links: [Destination] = [
            ("viewer.more.library", "library", "person.crop.circle"),
            ("viewer.more.history", "history", "clock.arrow.circlepath"),
            ("viewer.more.later", "library/watch-later", "clock"),
            ("viewer.more.liked", "library/liked", "hand.thumbsup"),
        ]
        if features.isOn(.upload) { links.append(("viewer.more.upload", "upload", "square.and.arrow.up")) }
        return links
    }

    private var settingsLinks: [Destination] {
        guard signedIn else { return [] }
        return [
            ("viewer.more.settings", "settings", "gearshape"),
            ("viewer.more.privacy", "settings/privacy", "lock"),
        ]
    }

    private var informationLinks: [Destination] {
        [
            ("viewer.more.about", "about", "info.circle"),
            ("viewer.more.guidelines", "community-guidelines", "person.2"),
            ("viewer.more.contact", "contact", "envelope"),
        ]
    }
}

extension CalendarEvent {
    func viewerMetadata(_ language: AppLanguage) -> String {
        let date = (scheduledStartAt ?? startedAt)
            .flatMap { try? Date($0, strategy: .iso8601) }
            .map { DisplayFormat.dateTime($0, language) }
        return DisplayFormat.meta([displayChannelName(language), date], language)
    }
}

private struct ViewerCalendarList: View {
    @Environment(\.l10n) private var l10n
    @State private var events: [CalendarEvent]?
    @State private var failed = false
    @State private var retry = 0
    let service: any EventsServicing
    let open: (String) -> Void

    var body: some View {
        ScrollView {
            if let events {
                ViewerPosterGrid {
                    ForEach(events) { event in
                        Button {
                            open(event.streamId)
                        } label: {
                            eventPoster(event)
                        }
                        #if os(tvOS)
                            .buttonStyle(.card)
                        #else
                            .buttonStyle(.plain)
                        #endif
                        .accessibilityIdentifier("event-card-\(event.streamId)")
                    }
                }.padding(.horizontal)
                if events.isEmpty { Text(l10n("events.empty")) }
            } else if failed {
                Button(l10n("common.retry")) { retry += 1 }
            } else {
                ProgressView()
            }
        }
        .navigationTitle(l10n("events.title"))
        #if os(iOS) || os(macOS)
            .fanousHeaderBar()
        #endif
        .task(id: retry) {
            failed = false
            do { events = try await service.upcomingEvents() } catch { failed = true }
        }
    }
    /// On tvOS the card button style draws the whole poster on a grey platter, so the title and time sit on the theme's
    /// raised surface, inset from the platter's edges, as they do on the other platforms' backgrounds.
    private func eventPoster(_ event: CalendarEvent) -> some View {
        #if os(tvOS)
            let spacing: CGFloat = 0
        #else
            let spacing: CGFloat = 8
        #endif
        return VStack(alignment: .leading, spacing: spacing) {
            Rectangle()
                .fill(Fanous.surfaceRaised)
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay {
                    VStack(spacing: 2) {
                        if let stamp = event.scheduledStartAt ?? event.startedAt,
                            let date = try? Date(stamp, strategy: .iso8601)
                        {
                            Text(DisplayFormat.date(date, .dateTime.month(.abbreviated), l10n.language))
                                .font(.headline)
                            Text(DisplayFormat.date(date, .dateTime.day(), l10n.language))
                                .font(.largeTitle.bold())
                                .monospacedDigit()
                        } else {
                            Image(systemName: "calendar").font(.largeTitle)
                        }
                    }
                    .foregroundStyle(Fanous.textPrimary)
                }
                .clipShape(FanousShape.rounded(12))
                #if !os(tvOS)
                    // The raised surface is the light page's own white: without an edge the tile vanished into it.
                    .overlay { FanousShape.rounded(12).strokeBorder(Fanous.outline, lineWidth: 1) }
                #endif
                .accessibilityHidden(true)
            eventCaption(event)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func eventCaption(_ event: CalendarEvent) -> some View {
        #if os(tvOS)
            eventText(event)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Fanous.surfaceRaised)
        #else
            eventText(event)
        #endif
    }

    private func eventText(_ event: CalendarEvent) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(event.title).font(.headline).foregroundStyle(Fanous.textPrimary).lineLimit(2)
            Text(event.viewerMetadata(l10n.language))
                .font(.caption)
                .foregroundStyle(Fanous.textMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

}

private struct SubscriptionFeedView: View {
    @Environment(\.l10n) private var l10n
    #if os(iOS)
        @Environment(\.horizontalSizeClass) private var widthClass
    #endif
    @State private var videos: [ViewerExplorePage.Entry] = []
    @State private var cursor: String?
    @State private var failed = false
    @State private var loading = true
    @State private var revision = 0
    @State private var channels: [ViewerCollectionEntry] = []
    @State private var channelRequest = 1
    @State private var nextChannelPage: Int?
    @State private var channelsFailed = false
    @State private var channelRevision = 0
    let service: any SubscriptionFeedServing
    let catalog: (any ViewerCollectionsServing)?
    let open: (String) -> Void

    var body: some View {
        VStack(spacing: 0) {
            channelRail
            ScrollView {
                ViewerPosterGrid {
                    ForEach(videos) { video in
                        ViewerPosterButton(video: video.card) { open(video.id) }
                    }
                }
                .padding(.horizontal, feedInset)
                if loading {
                    ProgressView()
                } else if failed {
                    Button(l10n("common.retry")) { revision += 1 }
                } else if cursor != nil {
                    Button(l10n("viewer.search.more")) { revision += 1 }
                } else if videos.isEmpty {
                    Text(l10n("viewer.more.noSubscriptions"))
                }
            }
        }
        .navigationTitle(l10n("viewer.more.subscriptions"))
        #if os(iOS) || os(macOS)
            .fanousHeaderBar()
        #endif
        .task(id: channelRevision) {
            channelsFailed = false
            do {
                let page = try await service.channels(page: channelRequest)
                try Task.checkCancellation()
                var ids = Set(channels.map(\.id))
                channels += page.data.filter { ids.insert($0.id).inserted }
                nextChannelPage = page.nextPage
            } catch {
                if !Task.isCancelled { channelsFailed = true }
            }
        }
        .task(id: revision) {
            loading = true
            failed = false
            do {
                let page = try await service.feed(cursor: cursor)
                try Task.checkCancellation()
                var ids = Set(videos.map(\.id))
                videos += page.data.filter { ids.insert($0.id).inserted }
                cursor = page.cursor
            } catch { if !Task.isCancelled { failed = true } }
            loading = false
        }
    }

    private var feedInset: CGFloat {
        #if os(iOS)
            if widthClass == .compact { return 24 }
        #endif
        return 16
    }

    @ViewBuilder private var channelRail: some View {
        if !channels.isEmpty || channelsFailed {
            ScrollView(.horizontal) {
                HStack(spacing: 12) {
                    ForEach(channels) { channel in
                        let title = channel.label(l10n.language)
                        if let catalog {
                            NavigationLink {
                                ViewerCollectionView(
                                    id: channel.id, title: title, playlist: false, service: catalog, openVideo: open)
                            } label: {
                                channelLabel(channel, title: title)
                            }
                            .buttonStyle(FanousButtonStyle(.secondary))
                            .accessibilityIdentifier("subscribed-channel-\(channel.id)")
                        } else {
                            channelLabel(channel, title: title)
                        }
                    }
                    if channelsFailed {
                        Button(l10n("common.retry")) { channelRevision += 1 }
                    } else if let nextChannelPage {
                        Button(l10n("viewer.search.more")) {
                            channelRequest = nextChannelPage
                            self.nextChannelPage = nil
                            channelRevision += 1
                        }
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 8)
            }
            .scrollIndicators(.hidden)
        }
    }

    private func channelLabel(_ channel: ViewerCollectionEntry, title: String) -> some View {
        Label {
            Text(title)
        } icon: {
            if let avatar = channel.avatarUrl {
                ThumbnailImage(url: avatar, corners: 0, aspectRatio: 1)
                    .frame(width: 28, height: 28)
                    .clipShape(Circle())
            } else {
                Image(systemName: "person.crop.circle")
            }
        }
    }

}
