import Foundation

/// Stable bilingual data for UI tests, snapshots and previews. No network access.
public struct FixtureCatalogService: CatalogServicing {
    /// Playable fixtures stream a short bundled clip instead of an address that never answers, so store screenshots
    /// (`-AUNFixturePlayable YES`) show the player instead of its error. Tests keep the unplayable default.
    private let playable: Bool

    public init(playable: Bool = false) { self.playable = playable }

    /// A few seconds of a still frame (8 KB), bundled with AUNCoreBridge.
    public static var playableClip: URL? { Bundle.module.url(forResource: "fixture-video", withExtension: "mp4") }

    private func served(_ video: Video) -> Video {
        guard playable, let clip = Self.playableClip else { return video }
        var copy = video
        copy.playURL = clip
        return copy
    }

    /// The first video under an id as long as real ones (`-AUNOpenVideo`).
    public static let longID = "9a4f6c20-e8d1-47b3-b5f9-0d72e6a18c34"

    public static let videos: [Video] = (1...8).map { index in
        // Arabic fixture titles are written the way an Arabic creator types them, with ٠–٩.
        let arabicIndex = index.formatted(.number.locale(AppLanguage.ar.locale))  // swiftlint:disable:this display_format
        return Video(
            id: "fixture-\(index)",
            title: "Introduction to Tafsir, part \(index)",
            titleLocalized: LocalizedText(
                en: "Introduction to Tafsir, part \(index)", ar: "مقدمة في التفسير، الجزء \(arabicIndex)"),
            description: "An introduction to the sources of tafsir.",
            descriptionLocalized: LocalizedText(
                en: "An introduction to the sources of tafsir.", ar: "مقدمة في مصادر التفسير."),
            playURL: URL(string: "https://fixtures.invalid/\(index)/playlist.m3u8"),
            channelID: "fixture-channel",
            channelName: "Al Ummah Now",
            channelNameLocalized: LocalizedText(en: "Al Ummah Now", ar: "الأمة الآن"),
            views: 1200 * index,
            durationSeconds: Double(75 * index),
            category: "quran_tafsir",
            availableResolutions: ["240p", "360p"]
        )
    }

    public func homeRails(limit: Int) async throws -> [HomeRail] {
        [
            HomeRail(kind: .trending, videos: Self.videos.prefix(limit).map(served)),
            HomeRail(kind: .recent, videos: Self.videos.reversed().prefix(limit).map(served)),
        ]
    }

    public func video(id: String) async throws -> Video {
        if id == "fixture-not-ready" {
            var video = Self.videos[0]
            video.id = id
            video.playURL = nil
            video.uploadStatus = "processing"
            return video
        }
        if id == Self.longID {
            var video = Self.videos[0]
            video.id = id
            return served(video)
        }
        guard let video = Self.videos.first(where: { $0.id == id }) else { throw CoreError.notFound }
        return served(video)
    }

    public func subtitles(videoID: String) async throws -> [SubtitleTrack] {
        [
            SubtitleTrack(id: "en", language: "en", label: "English", url: Self.subtitleURL, isDefault: true),
            SubtitleTrack(id: "ar", language: "ar", label: "العربية", url: Self.subtitleURL),
        ]
    }

    public func chapters(videoID: String) async throws -> [Chapter] {
        [
            Chapter(
                id: "c1", startTime: 0, endTime: 30, title: "Introduction",
                titleLocalized: LocalizedText(en: "Introduction", ar: "المقدمة")),
            Chapter(id: "c2", startTime: 30, title: "Sources", titleLocalized: LocalizedText(en: "Sources", ar: "المصادر")),
        ]
    }

    public func subtitleText(url: URL) async throws -> String {
        "WEBVTT\n\n00:00:00.000 --> 00:02:00.000\nFixture cue\nSource: Quran Foundation\n"
    }

    private static let subtitleURL = URL(string: "https://fixtures.invalid/subtitles.vtt")!
}
