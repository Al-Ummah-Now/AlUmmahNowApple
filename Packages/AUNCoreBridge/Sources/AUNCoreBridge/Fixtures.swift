import Foundation

/// Stable bilingual data for UI tests, snapshots and previews. No network access.
public struct FixtureCatalogService: CatalogServicing {
    /// Playable fixtures stream a short bundled clip instead of an address that never answers, so store screenshots
    /// (`-AUNFixturePlayable YES`) show the player instead of its error. Tests keep the unplayable default.
    private let playable: Bool

    public init(playable: Bool = false) { self.playable = playable }

    var isPlayable: Bool { playable }

    /// Videos that stream their own title card, in the app's language, instead of the plain clip.
    static let titleCardClips = ["fixture-7": "kahf"]

    /// A few seconds of a still frame (8 KB), bundled with AUNCoreBridge.
    public static var playableClip: URL? { Bundle.module.url(forResource: "fixture-video", withExtension: "mp4") }

    private func served(_ video: Video) -> Video {
        guard playable, let clip = Self.playableClip else { return video }
        var copy = video
        copy.playURL = clip
        return copy
    }

    /// A talk as an ordinary video whose page may have one of our ads (`-AUNOpenVideo fixture-ads`).
    public static let adsVideoID = "fixture-ads"

    /// The first video under an id as long as real ones (`-AUNOpenVideo`), for addresses that carry it. The rails
    /// still list that video under its own id, so a page opened by this id finds it again in Up next: open
    /// `fixture-7` where other videos show.
    public static let longID = "9a4f6c20-e8d1-47b3-b5f9-0d72e6a18c34"

    /// The fixture channel's published public videos (`FixtureLibrary`), most viewed first; the ones Studio holds as
    /// drafts, scheduled or still processing never show here. Title cards follow the app's language.
    /// `-AUNFixtureUnwatched YES` leaves every second one without a view yet, for the review frames of the cards.
    public static var videos: [Video] {
        var videos = videos(arabic: FixtureLibrary.prefersArabic())
        if UserDefaults.standard.bool(forKey: "AUNFixtureUnwatched") {
            for index in videos.indices where index % 2 == 1 { videos[index].views = 0 }
        }
        if FixtureCollaborations.isOn { videos = videos.map(FixtureCollaborations.credit) }
        return FixtureLongPages.repeated(videos) { video, round in
            var video = video
            video.id += "-\(round)"
            return video
        }
    }

    /// The same videos with title cards in Arabic or English.
    public static func videos(arabic: Bool) -> [Video] {
        let now = Date()
        return FixtureLibrary.watchable.sorted { $0.views > $1.views }.map { item in
            Video(
                id: item.viewerID, title: item.titleEN, titleLocalized: item.title, description: item.summary.en,
                descriptionLocalized: item.summary, thumbnailURL: FixtureLibrary.thumbnail(item.thumb, arabic: arabic),
                playURL: URL(string: "https://fixtures.invalid/\(item.index)/playlist.m3u8"), channelID: "fixture-channel",
                channelName: FixtureLibrary.channelName.en, channelNameLocalized: FixtureLibrary.channelName,
                channelAvatarURL: channelArtwork("fixture-avatar"), views: item.views, durationSeconds: item.seconds,
                category: "quran_tafsir",
                dateCreated: FixtureLibrary.uploaded(item, now: now), availableResolutions: ["240p", "360p"])
        }
    }

    /// Trending: most viewed first. Recently added: newest first.
    public func homeRails(limit: Int) async throws -> [HomeRail] {
        let videos = Self.videos.filter { !Self.leavesShortsOutOfHome || Self.shortNames[$0.id] == nil }
        let recent = videos.sorted { ($0.dateCreated ?? .distantPast) > ($1.dateCreated ?? .distantPast) }
        return [
            HomeRail(kind: .trending, videos: videos.prefix(limit).map(served)),
            HomeRail(kind: .recent, videos: recent.prefix(limit).map(served)),
        ]
    }

    public func video(id: String) async throws -> Video {
        if let short = extraShort(id: id) { return short }
        if let name = Self.shortNames[id], var video = Self.videos.first(where: { $0.id == id }) {
            video.isShort = true
            video.thumbnailURL = Self.channelArtwork(name)
            video.likesCount = video.views * 13 / 1000
            video.commentsCount = 2
            if playable {
                // In a playlist, a still two minutes long: the real clip ends, and the playlist moves on, in 12 seconds.
                let still = UserDefaults.standard.bool(forKey: "AUNFixturePlaylistShort") && name == "ramadan"
                video.playURL = Bundle.module.url(
                    forResource: name, withExtension: "mp4", subdirectory: still ? "videos" : "shorts")
            }
            return video
        }
        if id == "fixture-not-ready" {
            var video = Self.videos[0]
            video.id = id
            video.playURL = nil
            video.uploadStatus = "processing"
            return video
        }
        // The library's long videos are recitations, tafsir and a khutbah, which never have an ad.
        if id == Self.adsVideoID, var video = Self.videos.first(where: { $0.id == "fixture-4" }) {
            video.id = id
            video.adsAllowed = true
            return served(video)
        }
        if id == Self.longID {
            var video = Self.videos[0]
            video.id = id
            return served(video)
        }
        guard var video = Self.videos.first(where: { $0.id == id }) else { throw CoreError.notFound }
        if playable, let name = Self.titleCardClips[id] {
            let file = FixtureLibrary.prefersArabic() ? name : "\(name)-en"
            video.playURL = Bundle.module.url(forResource: file, withExtension: "mp4", subdirectory: "videos")
            return video
        }
        return served(video)
    }

    public func subtitles(videoID: String) async throws -> [SubtitleTrack] {
        [
            SubtitleTrack(id: "en", language: "en", label: "English", url: Self.subtitleURL, isDefault: true),
            SubtitleTrack(id: "ar", language: "ar", label: "العربية", url: Self.arabicSubtitleURL),
        ]
    }

    public func chapters(videoID: String) async throws -> [Chapter] { FixtureLibrary.chapters(viewerID: videoID) }

    /// `-AUNFixtureArabicCaption <text>` picks the Arabic track's one cue; `\n` in it starts a new line, as a launch argument ends at one.
    public func subtitleText(url: URL) async throws -> String {
        guard url == Self.arabicSubtitleURL else {
            return "WEBVTT\n\n00:00:00.000 --> 01:00:00.000\nFixture cue\nSource: Quran Foundation\n"
        }
        let line = UserDefaults.standard.string(forKey: "AUNFixtureArabicCaption") ?? "السلام عليكم ورحمة الله وبركاته."
        return "WEBVTT\n\n00:00:00.000 --> 01:00:00.000\n\(line.replacingOccurrences(of: "\\n", with: "\n"))\n"
    }

    private static let subtitleURL = URL(string: "https://fixtures.invalid/subtitles.vtt")!
    private static let arabicSubtitleURL = URL(string: "https://fixtures.invalid/subtitles-ar.vtt")!
}

extension FixtureCatalogService: ViewerSearching {
    static let shortNames = ["fixture-5": "ramadan", "fixture-4": "patience"]

    public func search(_ query: ViewerSearchQuery) async throws -> ViewerSearchPage {
        var items = Self.videos.map { video in
            let payload = ViewerSearchItem.Content(
                title: video.title, titleLocalized: video.titleLocalized,
                name: nil, nameLocalized: nil, isShort: Self.shortNames[video.id] != nil, handle: nil, content: nil,
                thumbnailUrl: Self.shortNames[video.id].flatMap(Self.channelArtwork) ?? video.thumbnailURL,
                channelName: video.channelName,
                channelNameLocalized: video.channelNameLocalized,
                duration: video.durationSeconds, views: video.views, dateCreated: ServerDate(video.dateCreated),
                collaborators: VideoCredits(video.collaborators), madeForKids: video.madeForKids, channelId: video.channelID,
                channelAvatarUrl: video.channelAvatarURL)
            return ViewerSearchItem(type: "video", id: video.id, video: payload, channel: nil, playlist: nil, post: nil)
        }
        let channel = ViewerSearchItem.Content(
            title: nil, titleLocalized: nil, name: FixtureLibrary.channelName.en,
            nameLocalized: FixtureLibrary.channelName, isShort: nil, handle: nil, content: nil,
            avatarUrl: Self.channelArtwork("fixture-avatar"))
        items.append(.init(type: "channel", id: "fixture-channel", video: nil, channel: channel, playlist: nil, post: nil))
        let playlist = ViewerSearchItem.Content(
            title: nil, titleLocalized: .init(en: "Selected videos", ar: "مرئيات مختارة"),
            name: "Selected videos", nameLocalized: nil, isShort: nil, handle: nil, content: nil,
            thumbnailUrl: Self.videos.first?.thumbnailURL)
        items.append(.init(type: "playlist", id: "fixture-playlist", video: nil, channel: nil, playlist: playlist, post: nil))
        return ViewerSearchPage(
            results: items.filter { item in
                if let type = query.type, type != item.type { return false }
                if let format = query.format, (item.video?.isShort == true) != (format == "short") { return false }
                let payload = item.video ?? item.channel ?? item.playlist
                let localized = payload?.titleLocalized ?? payload?.nameLocalized
                return query.text.isEmpty
                    || [payload?.title, payload?.name, localized?.en, localized?.ar].compactMap { $0 }
                        .contains { $0.localizedCaseInsensitiveContains(query.text) }
            }, nextCursor: nil)
    }

    public func suggestions(for text: String) async throws -> [ViewerSuggestion] {
        try await search(ViewerSearchQuery(text: text)).results.prefix(8).map {
            let payload = $0.video ?? $0.channel ?? $0.playlist
            return ViewerSuggestion(
                text: payload?.title ?? payload?.name ?? "",
                titleLocalized: payload?.titleLocalized ?? payload?.nameLocalized, type: $0.type, id: $0.id)
        }
    }
}
