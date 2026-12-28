import Foundation

/// The channels the fixture viewer is subscribed to, kept for the app's run so an unsubscribe or a visit shows everywhere.
/// The channels are made up. `-AUNFixtureSubscriptions` picks another state: `none`, `noVideos`, `failed`, `failedEmpty`
/// (the row fails and there are no videos), `hidden` (none of them can be shown) or `loading`.
/// `-AUNFixtureSubscriptionCount 1` or `40` sets how many there are.
actor FixtureSubscriptions {
    static let shared = FixtureSubscriptions()

    enum State: String { case usual, none, noVideos, failed, failedEmpty, hidden, loading }

    static var state: State {
        UserDefaults.standard.string(forKey: "AUNFixtureSubscriptions").flatMap(State.init) ?? .usual
    }

    /// In the server's order: live, then with new videos, then by newest video.
    static let all: [SubscribedChannel] = {
        func channel(
            _ id: String, _ en: String, _ ar: String, picture: String? = nil, live: Bool = false, new: Bool = false,
            hours: Double?,
            subscribers: Int? = nil
        ) -> SubscribedChannel {
            .init(
                id: id, name: en, nameLocalized: .init(en: en, ar: ar),
                avatarURL: picture.flatMap(FixtureCatalogService.channelArtwork), handle: id, isLive: live, hasNew: new,
                latestVideoAt: hours.map { ServerDate(Date(timeIntervalSinceNow: -3600 * $0)) }, subscribersCount: subscribers)
        }
        return [
            channel(
                "fixture-channel", FixtureLibrary.channelName.en ?? "", FixtureLibrary.channelName.ar ?? "",
                picture: "fixture-avatar", live: true, new: true, hours: 2, subscribers: FixtureLibrary.subscribers),
            channel("evening-circle", "Evening Circle", "حلقة المساء", live: true, hours: 30, subscribers: 1_240),
            channel(
                "patience-daily", "Patience Every Day", "الصبر كل يوم", picture: "patience", new: true, hours: 3,
                subscribers: 8_300),
            channel(
                "ramadan-kitchen", "Ramadan Kitchen", "مطبخ رمضان", picture: "ramadan", new: true, hours: 9, subscribers: 212_000),
            channel("garden-notes", "Garden Notes", "يوميات الحديقة", new: true, hours: 26, subscribers: 87),
            channel("young-builders", "Young Builders Workshop", "ورشة البنّائين الصغار", hours: 50, subscribers: 3_410),
            channel("straightforwardness", "Straightforwardness", "الاستقامة", hours: 74, subscribers: 640),
            channel("travel-journal", "Travel Journal", "دفتر السفر", hours: 99, subscribers: 15_900),
            channel("family-table", "The Family Table", "مائدة العائلة", hours: 170, subscribers: 1),
            channel(
                "arabic-letters", "Arabic Letters for Everyone at Home", "الحروف العربية للجميع في البيت", hours: 260,
                subscribers: 1_350_000),
            channel("night-sky", "Night Sky", "سماء الليل", hours: 400, subscribers: 2_760),
            channel("book-corner", "Book Corner", "ركن الكتاب", hours: 720, subscribers: 410),
            channel("neighbourhood", "Neighbourhood News", "أخبار الحي", hours: 1_500, subscribers: 11),
            channel("new-page", "New Page", "صفحة جديدة", hours: nil),
        ]
            + topics.enumerated().map { index, topic in
                channel(
                    "topic-\(index + 1)", topic.0, topic.1, hours: 1_600 + Double(index) * 90, subscribers: 5_200 - index * 190)
            }
    }()

    /// More channels, for a long page.
    private static let topics: [(String, String)] = [
        ("Woodwork at Home", "النجارة في البيت"), ("Morning Walks", "مشي الصباح"), ("Calligraphy Desk", "طاولة الخط"),
        ("Beekeeping Basics", "أساسيات تربية النحل"), ("Simple Maths", "رياضيات مبسّطة"), ("Old Maps", "خرائط قديمة"),
        ("Bread and Olive Oil", "خبز وزيت"), ("Mountain Villages", "قرى الجبال"), ("Paper Crafts", "أشغال الورق"),
        ("Bicycle Repair", "إصلاح الدراجات"), ("Sea and Fishermen", "البحر والصيادون"), ("Desert Plants", "نباتات الصحراء"),
        ("Letters to My Children", "رسائل إلى أولادي"), ("Knitting Circle", "حلقة الحياكة"),
        ("Bridges and Towers", "جسور وأبراج"),
        ("Coffee Stories", "حكايات القهوة"), ("First Aid", "الإسعافات الأولية"), ("The Reading Room", "غرفة القراءة"),
        ("Weather Watch", "راصد الطقس"), ("Home Repairs", "إصلاحات المنزل"), ("Pottery Wheel", "دولاب الفخار"),
        ("Birds of the City", "طيور المدينة"), ("Family Budget", "ميزانية الأسرة"), ("Rivers and Lakes", "أنهار وبحيرات"),
        ("Photo Walk", "جولة بالكاميرا"), ("Weekend Projects", "مشاريع نهاية الأسبوع"),
    ]

    private var channels: [SubscribedChannel] = {
        guard FixtureSubscriptions.state != .none else { return [] }
        let count = UserDefaults.standard.integer(forKey: "AUNFixtureSubscriptionCount")
        return Array(FixtureSubscriptions.all.prefix(count > 0 ? count : 14))
    }()
    /// Where a channel was before it was unsubscribed from, for Undo.
    private var places: [String: Int] = [:]

    private var listed: [SubscribedChannel] { Self.state == .hidden ? [] : channels }

    /// Eight at a time, so the row reads its later pages here too.
    func row(page: Int) -> SubscribedChannelsRowPage {
        let start = min(listed.count, max(0, page - 1) * 8)
        let end = min(listed.count, start + 8)
        return .init(data: Array(listed[start..<end]), total: channels.count, hasMore: end < listed.count)
    }

    func page(_ query: SubscribedChannelsQuery, page: Int) -> SubscribedChannelsPage {
        let found = listed.filter { channel in
            let matches =
                query.text.isEmpty
                || [channel.name, channel.nameLocalized?.ar ?? ""].contains { $0.localizedStandardContains(query.text) }
            return matches && (query.filter != .new || channel.hasNew) && (query.filter != .live || channel.isLive)
        }
        let sorted =
            switch query.sort {
            case .activity: found
            case .name:
                found.sorted {
                    $0.displayName(query.language).localizedStandardCompare($1.displayName(query.language)) == .orderedAscending
                }
            case .recent: Array(found.reversed())
            case .oldest: found
            }
        let size = 24
        let start = min(sorted.count, max(0, page - 1) * size)
        return .init(
            data: Array(sorted[start..<min(sorted.count, start + size)]), total: sorted.count, page: page, pageSize: size,
            counts: .init(
                all: channels.count, new: channels.count { $0.hasNew }, live: channels.count { $0.isLive }))
    }

    func contains(_ id: String) -> Bool { channels.contains { $0.id == id } }

    func visit(_ id: String?) {
        for index in channels.indices where id == nil || channels[index].id == id { channels[index].hasNew = false }
    }

    func remove(_ id: String) {
        guard let index = channels.firstIndex(where: { $0.id == id }) else { return }
        places[id] = index
        channels.remove(at: index)
    }

    func add(_ id: String) {
        guard !contains(id), let channel = Self.all.first(where: { $0.id == id }) else { return }
        channels.insert(channel, at: min(places[id] ?? channels.count, channels.count))
    }
}

struct FixtureSubscriptionFeed: SubscriptionFeedServing {
    func feed(cursor: String?) async throws -> SubscriptionFeedPage {
        guard ![.none, .noVideos, .failedEmpty, .hidden].contains(FixtureSubscriptions.state) else {
            return .init(data: [], cursor: nil)
        }
        return .init(
            data: FixtureCatalogService.videos.map {
                .init(
                    id: $0.id, title: $0.title, titleLocalized: $0.titleLocalized, thumbnailUrl: $0.thumbnailURL,
                    channelName: $0.channelName, channelNameLocalized: $0.channelNameLocalized, duration: $0.durationSeconds,
                    views: $0.views, dateCreated: ServerDate($0.dateCreated),
                    collaborators: VideoCredits($0.collaborators), madeForKids: $0.madeForKids, channelId: $0.channelID,
                    channelAvatarUrl: $0.channelAvatarURL)
            },
            cursor: nil)
    }

    func row(page: Int) async throws -> SubscribedChannelsRowPage {
        switch FixtureSubscriptions.state {
        case .failed, .failedEmpty: throw CoreError.http(status: 503)
        case .loading: try await Task.sleep(for: .seconds(600))
        default: break
        }
        return await FixtureSubscriptions.shared.row(page: page)
    }

    func channels(_ query: SubscribedChannelsQuery, page: Int) async throws -> SubscribedChannelsPage {
        switch FixtureSubscriptions.state {
        case .failed, .failedEmpty: throw CoreError.http(status: 503)
        case .loading: try await Task.sleep(for: .seconds(600))
        default: break
        }
        return await FixtureSubscriptions.shared.page(query, page: page)
    }

    func markVisited(channelID: String) async throws { await FixtureSubscriptions.shared.visit(channelID) }
    func markAllVisited() async throws { await FixtureSubscriptions.shared.visit(nil) }
    func unsubscribe(channelID: String) async throws -> EndedSubscription {
        await FixtureSubscriptions.shared.remove(channelID)
        return EndedSubscription(channelID: channelID)
    }
    func resubscribe(_ ended: EndedSubscription) async throws { await FixtureSubscriptions.shared.add(ended.channelID) }
}
