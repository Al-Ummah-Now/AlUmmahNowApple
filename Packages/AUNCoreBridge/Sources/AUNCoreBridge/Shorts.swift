import Foundation

/// The newest Shorts, in the order the row on Home, the page of all Shorts and the player share.
public struct ShortsPage: Sendable {
    public let items: [Video]
    /// Pass as `after` for the following page; nil at the end.
    public let next: String?
    /// When the first of the pictures' signed addresses stops working.
    public let expiresAt: Date?

    public init(items: [Video], next: String?, expiresAt: Date? = nil) {
        self.items = items
        self.next = next
        self.expiresAt = expiresAt
    }
}

public protocol ShortsServing: Sendable {
    /// The public Shorts after `after`, newest first; from the newest without it. At most 20 in one page.
    func shorts(after: String?, limit: Int) async throws -> ShortsPage
}

/// One Short of `GET /api/v1/shorts`. Only its id is certain: servers before 2026-12-31 send no views, localized names or
/// channel picture.
struct ShortEntry: ServerRow {
    let video: Video
    let expiresAt: Date?

    private enum CodingKeys: String, CodingKey {
        case id, title, titleLocalized, views, channelId, channelName, channelNameLocalized, channelAvatarUrl
        case madeForKids, durationSeconds, poster, expiresAt
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        var video = Video(
            id: try c.decode(String.self, forKey: .id),
            title: try c.decodeIfPresent(String.self, forKey: .title) ?? "",
            titleLocalized: try? c.decodeIfPresent(LocalizedText.self, forKey: .titleLocalized),
            thumbnailURL: try? c.decodeIfPresent(URL.self, forKey: .poster),
            channelID: try? c.decodeIfPresent(String.self, forKey: .channelId),
            channelName: try? c.decodeIfPresent(String.self, forKey: .channelName),
            channelNameLocalized: try? c.decodeIfPresent(LocalizedText.self, forKey: .channelNameLocalized),
            channelAvatarURL: try? c.decodeIfPresent(URL.self, forKey: .channelAvatarUrl),
            views: (try? c.decodeIfPresent(Int.self, forKey: .views)) ?? 0,
            durationSeconds: try? c.decodeIfPresent(Double.self, forKey: .durationSeconds))
        video.isShort = true
        video.madeForKids = (try? c.decodeIfPresent(Bool.self, forKey: .madeForKids)) ?? false
        self.video = video
        expiresAt = (try? c.decodeIfPresent(ServerDate.self, forKey: .expiresAt))?.value
    }
}

extension FixtureCatalogService: ShortsServing {
    /// `-AUNFixtureShorts <n>`: the first `n` of these are published (past 12 they come again
    /// under other ids), and Home's rows leave Shorts out, as the
    /// server's do; `fail` answers with an error; `blocked`: two, then twelve pages of blocked channels alone, then the
    /// rest. Without it there are two, too few for the row on Home.
    private static var published: String { UserDefaults.standard.string(forKey: "AUNFixtureShorts") ?? "2" }
    static var leavesShortsOutOfHome: Bool { UserDefaults.standard.string(forKey: "AUNFixtureShorts") != nil }

    /// Title (en, ar), views and picture. The third's picture is wide, the fifth has no views yet.
    private static let extraShorts: [(en: String, ar: String, views: Int, art: String)] = [
        ("Verses 1–31 of Surat Al-Kahf", "الآيات ١–٣١ من سورة الكهف", 820, "kahf1"),
        ("How to study a verse together with your family", "كيف نتدارس آية معًا مع أفراد الأسرة", 3_600, "short-1"),
        ("Kind words cost nothing", "الكلمة الطيبة صدقة", 0, "short-2"),
        ("One hadith, one minute", "حديث في دقيقة", 6_000, "short-3"),
        ("Gratitude in daily life", "الشكر في الحياة اليومية", 7_200, "short-4"),
        ("A dua for the morning, slowly", "دعاء الصباح على مهل", 510, "short-1"),
        ("Three ways to make use of your time", "ثلاث طرق لاغتنام الوقت", 1_900, "short-2"),
        ("A visit that keeps family ties", "زيارة تصل الرحم", 95, "short-3"),
        ("Greet the people you pass", "ألقِ السلام على من تمر به", 2_300, "short-4"),
        ("Before you sleep", "قبل أن تنام", 4_400, "short-1"),
    ]

    static var allShorts: [Video] {
        let library = videos
        let named = ["fixture-5", "fixture-4"].compactMap { id in
            library.first { $0.id == id }.map { video in
                var video = video
                video.thumbnailURL = shortNames[id].flatMap(channelArtwork)
                return video
            }
        }
        let count = max(extraShorts.count, (Int(published) ?? 0) - named.count)
        let extra = (0..<count).map { index in
            let short = extraShorts[index % extraShorts.count]
            return Video(
                id: "fixture-short-\(index + 3)", title: short.en, titleLocalized: LocalizedText(en: short.en, ar: short.ar),
                thumbnailURL: short.art == "kahf1"
                    ? FixtureLibrary.thumbnail(short.art)
                    : Bundle.module.url(forResource: short.art, withExtension: "jpg", subdirectory: "shorts"),
                channelID: "fixture-channel", channelName: FixtureLibrary.channelName.en,
                channelNameLocalized: FixtureLibrary.channelName, channelAvatarURL: channelArtwork("fixture-avatar"),
                views: short.views, durationSeconds: 58, dateCreated: Date().addingTimeInterval(Double(-80 - index) * 86_400))
        }
        return (named + extra).map { video in
            var video = video
            video.isShort = true
            return video
        }
    }

    public func shorts(after: String?, limit: Int) async throws -> ShortsPage {
        if Self.published == "blocked" { return Self.pastTheBlocked(after: after) }
        guard let count = Int(Self.published) else { throw CoreError.http(status: 503) }
        let all = Array(Self.allShorts.prefix(count))
        let start = after.flatMap { id in all.firstIndex { $0.id == id } }.map { $0 + 1 } ?? 0
        let page = Array(all.dropFirst(start).prefix(limit))
        return ShortsPage(items: page, next: start + page.count < all.count ? page.last?.id : nil)
    }

    /// The server leaves a blocked channel's Shorts out of its pages, which can leave a page empty.
    private static func pastTheBlocked(after: String?) -> ShortsPage {
        let all = allShorts
        let quiet = after.flatMap { $0.hasPrefix("blocked-") ? Int($0.dropFirst("blocked-".count)) : nil } ?? 0
        if quiet == 12 { return ShortsPage(items: Array(all.dropFirst(2)), next: nil) }
        guard quiet == 0, after != all[1].id else { return ShortsPage(items: [], next: "blocked-\(quiet + 1)") }
        return ShortsPage(items: Array(all.prefix(2).drop { after == all[0].id && $0.id == after }), next: all[1].id)
    }

    /// A Short that only this list has, as its own page answers.
    func extraShort(id: String) -> Video? {
        guard id.hasPrefix("fixture-short-"), var video = Self.allShorts.first(where: { $0.id == id }) else { return nil }
        video.likesCount = video.views * 13 / 1000
        video.playURL =
            isPlayable
            ? Bundle.module.url(forResource: "patience", withExtension: "mp4", subdirectory: "shorts")
            : URL(string: "https://fixtures.invalid/\(id)/playlist.m3u8")
        return video
    }
}
