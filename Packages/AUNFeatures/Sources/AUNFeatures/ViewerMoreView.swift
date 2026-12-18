import AUNCoreBridge
import AUNDesign
import SwiftUI

struct ViewerMoreView: View {
    @Environment(\.l10n) private var l10n
    @State private var collections: [DuplicateLibraryCollection] = []
    let core: CoreBridge
    let signedIn: Bool
    let features: UserFeatures
    let open: (ViewerDestination) -> Void

    var body: some View {
        List {
            Section {
                if signedIn, let service = core.subscriptions {
                    NavigationLink {
                        SubscriptionFeedView(service: service) { open(.video($0)) }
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
                        ExploreVideosView(title: l10n("viewer.search.short"), service: service, query: shorts) {
                            open(.video($0))
                        }
                    } label: {
                        row("viewer.search.short", icon: "play.rectangle")
                    }
                }
            }
            if signedIn || !collections.isEmpty {
                Section {
                    destinations(accountLinks)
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
                destinations(settingsLinks)
                NavigationLink {
                    List { Section { destinations(informationLinks) } }
                        .navigationTitle(l10n("viewer.more.help"))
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

    private var shorts: ViewerSearchQuery {
        var query = ViewerSearchQuery(text: "")
        query.type = "video"
        query.format = "short"
        query.sort = "date"
        return query
    }

    private typealias Destination = (key: String, path: String, icon: String)

    private func row(_ key: String, icon: String, external: Bool = false) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(Fanous.textSecondary)
                .frame(width: 25)
                .accessibilityHidden(true)
            Text(l10n(key)).foregroundStyle(Fanous.textPrimary)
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
                            FanousCard {
                                HStack(spacing: 16) {
                                    VStack {
                                        if let stamp = event.scheduledStartAt ?? event.startedAt,
                                            let date = try? Date(stamp, strategy: .iso8601)
                                        {
                                            Text(DisplayFormat.date(date, .dateTime.month(.abbreviated), l10n.language))
                                            Text(DisplayFormat.date(date, .dateTime.day(), l10n.language)).font(.title.bold())
                                        } else {
                                            Image(systemName: "calendar")
                                        }
                                    }
                                    .padding(10)
                                    .background(Fanous.surfaceRaised, in: RoundedRectangle(cornerRadius: 10))
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text(event.title).font(.headline)
                                        Text(event.viewerMetadata(l10n.language)).font(.caption).foregroundStyle(Fanous.textMuted)
                                    }
                                }
                            }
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
        .task(id: retry) {
            failed = false
            do { events = try await service.upcomingEvents() } catch { failed = true }
        }
    }
}

private struct SubscriptionFeedView: View {
    @Environment(\.l10n) private var l10n
    @State private var videos: [ViewerExplorePage.Entry] = []
    @State private var cursor: String?
    @State private var failed = false
    @State private var loading = true
    @State private var revision = 0
    let service: any SubscriptionFeedServing
    let open: (String) -> Void

    var body: some View {
        ScrollView {
            ViewerPosterGrid {
                ForEach(videos) { video in
                    ViewerPosterButton(video: video.card) { open(video.id) }
                }
            }
            .padding(.horizontal)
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
        .navigationTitle(l10n("viewer.more.subscriptions"))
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
}
