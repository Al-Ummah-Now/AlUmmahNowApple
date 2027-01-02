import Foundation

/// Calls the current api-videos endpoints. Replaced by `aun-api` when the core ships.
public struct NativeCatalogService: CatalogServicing, ViewerExploring, RankedHomeServing, ViewerCollectionsServing,
    ViewerShortEngagementServing, ShortsServing
{
    private let baseURL: URL
    private let session: URLSession
    private let auth: any AuthSessionProviding
    private let decoder: JSONDecoder
    private let detailCache = DetailCache()
    private static let maxConcurrentDetails = 6

    public init(baseURL: URL, session: URLSession = .shared, auth: any AuthSessionProviding = GuestAuthSession()) {
        self.baseURL = baseURL
        self.session = session
        self.auth = auth
        decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text) { return date }
            return try Date.ISO8601FormatStyle().parse(text)
        }
    }

    private struct DataEnvelope<T: Decodable>: Decodable { let data: T }
    private struct VideosBody: Decodable { let data: [Video] }
    private struct TracksBody: Decodable { let tracks: [SubtitleTrack] }
    private struct ChaptersEnvelope: Decodable {
        struct Inner: Decodable { let chapters: [Chapter] }
        /// Nil when the video has no chapters.
        let chapters: Inner?
    }

    /// `asViewer`: as the signed-in viewer, for what a private channel shows its own team only.
    private func get(_ path: String, query: [URLQueryItem] = [], asViewer: Bool = false) async throws -> Data {
        guard let url = SafeInput.resolveSameOrigin(base: baseURL, path: path, query: query) else {
            throw CoreError.notFound
        }
        return try await fetch(url, bearerToken: asViewer ? try? await auth.accessToken() : nil)
    }

    private func fetch(_ url: URL, bearerToken: String? = nil) async throws -> Data {
        guard SafeInput.isSafeNetworkURL(url) else { throw CoreError.forbidden }
        var request = URLRequest(url: url)
        request.setAUNClient()
        if let bearerToken, !bearerToken.isEmpty {
            request.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            AUNLog.network.error("GET \(SafeInput.sanitizeLogLine(url.path), privacy: .public) failed: \(status)")
            throw status == 404 ? CoreError.notFound : CoreError.http(status: status)
        }
        return data
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try decoder.decode(type, from: data)
        } catch {
            AUNLog.network.error("Decoding \(String(describing: type), privacy: .public) failed: \(error)")
            UnreadableAnswers.note(type, error)
            throw CoreError.decoding
        }
    }

    public func trending(language: String?) async throws -> ViewerExplorePage.Rail {
        struct Response: Decodable {
            struct Metadata: Decodable { let label: String? }
            let data: [ViewerExplorePage.Entry]
            let rail: Metadata?
        }
        var parameters = [URLQueryItem(name: "period", value: "week"), URLQueryItem(name: "limit", value: "12")]
        if let language { parameters.append(URLQueryItem(name: "language", value: language)) }
        let data = try? await get("/api/trending", query: parameters)
        if let data, let page = try? decode(Response.self, from: data), !page.data.isEmpty {
            let newest = page.rail?.label == "new_this_week"
            return .init(id: newest ? "new" : "week", title: .init(), videos: page.data)
        }
        try Task.checkCancellation()
        var query = ViewerSearchQuery(text: "")
        query.type = "video"
        query.sort = "popular"
        query.date = "month"
        query.language = language
        let results = try await search(query)
        return .init(
            id: "popular", title: .init(),
            videos: results.results.prefix(12).compactMap { item in
                guard let video = item.video, let title = video.title else { return nil }
                return .init(
                    id: item.id, title: title, titleLocalized: video.titleLocalized, thumbnailUrl: video.thumbnailUrl,
                    channelName: video.channelName, channelNameLocalized: video.channelNameLocalized,
                    duration: video.duration, views: video.views, publishedAt: video.publishedAt,
                    dateCreated: video.dateCreated, collaborators: video.collaborators, madeForKids: video.madeForKids,
                    channelId: video.channelId, channelAvatarUrl: video.channelAvatarUrl)
            })
    }

    public func explore(language: String?) async throws -> ViewerExplorePage {
        let parameters = language.map { [URLQueryItem(name: "language", value: $0)] } ?? []
        let data = try await get("/api/explore", query: parameters)
        return try decode(ViewerExplorePage.self, from: data)
    }

    public func search(_ query: ViewerSearchQuery) async throws -> ViewerSearchPage {
        let data = try await get("/api/search", query: query.parameters)
        return try decode(ViewerSearchPage.self, from: data)
    }

    public func suggestions(for text: String) async throws -> [ViewerSuggestion] {
        let term = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return [] }
        let data = try await get(
            "/api/search/suggestions",
            query: [
                URLQueryItem(name: "q", value: String(term.prefix(100))),
                URLQueryItem(name: "types", value: "video,channel,playlist,category"),
                URLQueryItem(name: "limit", value: "8"),
            ])
        if let items = try? decoder.decode([ViewerSuggestion].self, from: data) { return items }
        return try decode(DataEnvelope<[ViewerSuggestion]>.self, from: data).data
    }

    public func likedVideoIDs() async throws -> Set<String> {
        struct Envelope: Decodable {
            struct Page: Decodable {
                struct Entry: Decodable { let id: String }
                let items: [Entry]
                let nextCursor: String?
            }
            let result: Page
        }
        guard let token = try await auth.accessToken(), !token.isEmpty else { return [] }
        let transport = APITransport(baseURL: baseURL, session: session)
        var ids: Set<String> = []
        var visited: Set<String> = []
        var cursor: String?
        repeat {
            var query = [URLQueryItem(name: "limit", value: "50")]
            if let cursor { query.append(.init(name: "cursor", value: cursor)) }
            let response: Envelope = try await transport.get("api/library/liked", query: query, bearerToken: token)
            ids.formUnion(response.result.items.map(\.id))
            cursor = response.result.nextCursor.flatMap { $0.isEmpty || !visited.insert($0).inserted ? nil : $0 }
            try Task.checkCancellation()
        } while cursor != nil
        return ids
    }

    public func setVideoLike(id: String, liked: Bool) async throws -> Int? {
        struct Result: Decodable { let success: Bool }
        guard SafeInput.isSafePathSegment(id) else { throw CoreError.notFound }
        guard let token = try await auth.accessToken(), !token.isEmpty else { throw CoreError.signInRequired }
        let transport = APITransport(baseURL: baseURL, session: session)
        let bytes = try await transport.send(
            method: liked ? "POST" : "DELETE", path: "api/videos/\(id)/likes", bearerToken: token)
        guard try decode(Result.self, from: bytes).success else { throw CoreError.decoding }
        let updated = try? decode(Video.self, from: try await get("/api/videos/\(id)"))
        if let updated { await detailCache.store(updated) }
        return updated?.likesCount
    }

    public func videoComments(id: String, cursor: String?) async throws -> ViewerCommentPage {
        struct Envelope: Decodable { let result: ViewerCommentPage }
        guard SafeInput.isSafePathSegment(id) else { throw CoreError.notFound }
        var query = [URLQueryItem(name: "limit", value: "24")]
        if let cursor { query.append(.init(name: "cursor", value: cursor)) }
        let envelope: Envelope = try await APITransport(baseURL: baseURL, session: session).get(
            "api/videos/\(id)/comments", query: query, bearerToken: try await auth.accessToken())
        return envelope.result
    }

    public func channelPage(id: String, shelf: ViewerChannelShelf, cursor: String?) async throws -> ViewerChannelPage {
        guard SafeInput.isSafePathSegment(id) else { throw CoreError.notFound }
        var query = [URLQueryItem(name: "limit", value: "24")]
        if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        return try await decode(
            ViewerChannelPage.self, from: get("/api/channels/\(id)/\(shelf.rawValue)", query: query, asViewer: true))
    }

    public func ownsChannel(profile: ViewerChannelProfile) async throws -> Bool {
        guard let owner = profile.userId else { return false }
        return try await auth.currentUserID() == owner
    }

    private struct SubscriptionResponse: Decodable {
        let success: Bool
        let result: ViewerChannelSubscription?
    }

    public func channelSubscription(id: String) async throws -> ViewerChannelSubscription {
        try await subscription(id: id, method: "GET")
    }

    public func setChannelSubscription(id: String, subscribed: Bool) async throws -> ViewerChannelSubscription {
        try await subscription(id: id, method: subscribed ? "POST" : "DELETE")
    }

    private func subscription(id: String, method: String) async throws -> ViewerChannelSubscription {
        guard SafeInput.isSafePathSegment(id) else { throw CoreError.notFound }
        let token = try await auth.accessToken()
        if method != "GET", token?.isEmpty != false { throw CoreError.signInRequired }
        let path = "api/channels/\(id)/subscriptions" + (method == "GET" ? "/status" : "")
        let data = try await APITransport(baseURL: baseURL, session: session)
            .send(method: method, path: path, bearerToken: token)
        let response = try decode(SubscriptionResponse.self, from: data)
        guard response.success, let result = response.result else { throw CoreError.decoding }
        return result
    }

    public func channelProfile(id: String) async throws -> ViewerChannelProfile {
        guard SafeInput.isSafePathSegment(id) else { throw CoreError.notFound }
        return try await decode(ViewerChannelProfile.self, from: get("/api/channels/\(id)", asViewer: true))
    }

    /// Read as the viewer and never from the cache: the item's own page says which of them they subscribe to.
    public func collaborators(of item: CreditedItem) async throws -> [VideoCollaborator] {
        struct Credited: Decodable { let collaborators: VideoCredits? }
        let (path, id) =
            switch item {
            case .video(let id): ("/api/videos/", id)
            case .stream(let id): ("/api/live-streams/", id)
            }
        guard SafeInput.isSafePathSegment(id) else { throw CoreError.notFound }
        let bytes = try await get(path + id, asViewer: true)
        return try decode(Wrapped<Credited>.self, from: bytes).value.collaborators?.channels ?? []
    }

    public func viewerPlaylist(id: String) async throws -> ViewerPlaylistDetails {
        guard SafeInput.isSafePathSegment(id) else { throw CoreError.notFound }
        let bytes = try await get("/api/playlists/\(id)", query: [URLQueryItem(name: "includeVideos", value: "true")])
        return try decode(ViewerPlaylistDetails.self, from: bytes)
    }

    public func channelSections(id: String) async throws -> [ViewerChannelSection] {
        struct Page: Decodable {
            struct Result: Decodable { let sections: [ViewerChannelSection] }
            let result: Result
        }
        guard SafeInput.isSafePathSegment(id) else { throw CoreError.notFound }
        return try await decode(Page.self, from: get("/api/channels/\(id)/sections/populated", asViewer: true)).result.sections
    }

    public func rankedHome(language: AppLanguage, limit: Int) async throws -> [HomeRail] {
        struct Page: Decodable {
            struct Row: ServerRow {
                struct Info: Decodable { let label: String }
                let key: String
                let info: Info
                let category: String?
                let categoryLabel: LocalizedText?
                let data: [Video]
            }
            let rails: [Row]
        }
        let bytes = try await get(
            "/api/discovery/home",
            query: [
                URLQueryItem(name: "language", value: language.rawValue),
                URLQueryItem(name: "limit", value: String(limit)),
            ])
        let page = try decode(DataEnvelope<Page>.self, from: bytes).data
        let kinds: [String: HomeRailKind] = [
            "featured": .recommended, "trending": .trending, "new": .recent, "popular": .popular, "categories": .recommended,
        ]
        let labels = [
            "trending_today", "trending_this_week", "trending_this_month", "popular", "new_today",
            "new_this_week", "new_this_month", "latest", "featured", "top",
        ]
        return page.rails.compactMap { row in
            guard let kind = kinds[row.key], labels.contains(row.info.label), !row.data.isEmpty else { return nil }
            var rail = HomeRail(kind: kind, videos: row.data)
            rail.rankingID = [row.key, row.category].compactMap { $0 }.joined(separator: "/")
            rail.rankingLabel = row.info.label
            rail.categoryLabel = row.categoryLabel
            return rail
        }
    }

    /// Read as the viewer: the server then leaves out what an account blocked or marked "Not interested".
    public func shorts(after: String?, limit: Int) async throws -> ShortsPage {
        struct Page: Decodable {
            let items: [ShortEntry]
            let next: String?
        }
        var query = [URLQueryItem(name: "limit", value: String(limit))]
        if let after { query.append(URLQueryItem(name: "after", value: after)) }
        let page = try await decode(Page.self, from: get("/api/v1/shorts", query: query, asViewer: true))
        return ShortsPage(
            items: page.items.map(\.video), next: page.next.flatMap { $0.isEmpty ? nil : $0 },
            expiresAt: page.items.compactMap(\.expiresAt).min())
    }

    public func homeRails(limit: Int) async throws -> [HomeRail] {
        let fetched = await withTaskGroup(of: (HomeRailKind, [Video]?).self) { group in
            for kind in HomeRailKind.allCases {
                group.addTask {
                    let data = try? await get(
                        "/api/videos/sections/\(kind.rawValue)", query: [URLQueryItem(name: "limit", value: String(limit))])
                    guard let data else { return (kind, nil) }
                    return (kind, try? decode(VideosBody.self, from: data).data)
                }
            }
            var results: [HomeRailKind: [Video]?] = [:]
            for await (kind, videos) in group { results[kind] = videos }
            return results
        }
        guard fetched.values.contains(where: { $0 != nil }) else { throw CoreError.http(status: 0) }
        // Section payloads omit localized titles, channel names and upload status, so each unique video is
        // completed from its detail record. Videos that are not playable yet are removed from the rails.
        let ids = Array(Set(fetched.values.flatMap { ($0 ?? []).map(\.id) }))
        let details = await details(ids: ids)
        return HomeRailKind.allCases.compactMap { kind in
            guard let videos = fetched[kind] ?? nil else { return nil }
            let completed = videos.compactMap { details[$0.id] }.filter(\.isPlayable)
            return completed.isEmpty ? nil : HomeRail(kind: kind, videos: completed)
        }
    }

    private func details(ids: [String]) async -> [String: Video] {
        await withTaskGroup(of: Video?.self) { group in
            var result: [String: Video] = [:]
            var pending = ids[...]
            func addNext() {
                guard let id = pending.popFirst() else { return }
                group.addTask { try? await video(id: id) }
            }
            for _ in 0..<Self.maxConcurrentDetails { addNext() }
            for await video in group {
                if let video { result[video.id] = video }
                addNext()
            }
            return result
        }
    }

    public func video(id: String) async throws -> Video {
        guard SafeInput.isSafePathSegment(id) else { throw CoreError.notFound }
        if let cached = await detailCache.value(for: id) { return cached }
        let video = try decode(Video.self, from: try await get("/api/videos/\(id)"))
        await detailCache.store(video)
        return video
    }

    public func subtitles(videoID: String) async throws -> [SubtitleTrack] {
        guard SafeInput.isSafePathSegment(videoID) else { throw CoreError.notFound }
        let data = try await get("/api/videos/\(videoID)/subtitles")
        return try decode(DataEnvelope<TracksBody>.self, from: data).data.tracks
    }

    public func chapters(videoID: String) async throws -> [Chapter] {
        guard SafeInput.isSafePathSegment(videoID) else { throw CoreError.notFound }
        let data = try await get("/api/videos/\(videoID)/chapters")
        return try decode(ChaptersEnvelope.self, from: data).chapters?.chapters ?? []
    }

    public func subtitleText(url: URL) async throws -> String {
        guard SafeInput.isSafeNetworkURL(url) else { throw CoreError.forbidden }
        guard let text = String(data: try await fetch(url), encoding: .utf8) else { throw CoreError.decoding }
        return text
    }
}

/// Short-lived, because detail records carry signed URLs and live counters.
actor DetailCache {
    private var entries: [String: (video: Video, stored: Date)] = [:]
    private let lifetime: TimeInterval = 300
    /// Ads are turned off for a video within about a minute, so its answer is not kept longer.
    private let lifetimeWithAds: TimeInterval = 60

    func value(for id: String, at now: Date = Date()) -> Video? {
        guard let entry = entries[id],
            now.timeIntervalSince(entry.stored) < (entry.video.adsAllowed ? lifetimeWithAds : lifetime)
        else { return nil }
        return entry.video
    }

    func store(_ video: Video, at now: Date = Date()) { entries[video.id] = (video, now) }
}
