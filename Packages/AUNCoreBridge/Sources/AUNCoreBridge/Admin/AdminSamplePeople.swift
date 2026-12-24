import Foundation

extension AdminSampleBoard.Words {
    private var viewer: AdminChoice { AdminChoice(id: "member", name: say("Viewer", "مشاهد")) }
    private var creator: AdminChoice { AdminChoice(id: "creator", name: say("Creator", "صانع محتوى")) }
    var tiers: [AdminChoice] { [viewer, creator, AdminChoice(id: "unlimited", name: say("Unlimited", "بلا حدود"))] }

    private struct Person {
        let id: String
        let name: String
        let handle: String
        let days: Double
        let tier: AdminChoice
        var isBanned = false
        var warnings = 0
        var videos = 0
        let comments: Int
    }

    /// A person as their own page has them; `changed` is what was done to them in this run.
    private func whole(_ person: Person, _ changed: [String: SampleAdminPeople.Changed]) -> AdminPerson {
        let now = changed[person.id]
        let tier = tiers.first { $0.id == now?.tier } ?? person.tier
        return AdminPerson(
            id: person.id, name: person.name, handle: person.handle, email: "\(person.handle)@example.org",
            joined: ago(60 * 24 * person.days), tier: tier.name, tierID: tier.id, isBanned: now?.isOff ?? person.isBanned,
            warnings: person.warnings + (now?.warnings ?? 0),
            whole: AdminPerson.Whole(
                banReason: person.isBanned && now == nil ? say("Prize scams in comments", "احتيال بالجوائز في التعليقات") : nil,
                videos: person.videos, comments: person.comments,
                channels: channels(changed).filter { $0.owner?.id == person.id }))
    }

    func people(_ changed: [String: SampleAdminPeople.Changed] = [:]) -> [AdminPerson] {
        [
            Person(
                id: "p-1", name: say("Mariam Siddiq", "مريم صدّيق"), handle: "mariam", days: 212, tier: viewer, comments: 38),
            Person(
                id: "p-2", name: say("Yusuf Haddad", "يوسف حداد"), handle: "yusuf.h", days: 540, tier: creator, warnings: 1,
                videos: 124, comments: 310),
            Person(
                id: "p-3", name: say("Quick Prizes", "جوائز سريعة"), handle: "prizes4u", days: 3, tier: viewer,
                isBanned: true, warnings: 2, comments: 57),
            Person(
                id: "p-4", name: say("Bilal Osman", "بلال عثمان"), handle: "bilal", days: 88, tier: creator, videos: 31,
                comments: 12),
            Person(id: "p-5", name: say("Sana Rahman", "سناء رحمن"), handle: "sana", days: 19, tier: viewer, comments: 4),
        ].map { whole($0, changed) }
    }

    private struct Channel {
        let id: String
        let name: String
        let handle: String
        let owner: AdminChannel.Owner
        let days: Double
        let subscribers: Int
        let views: Int
        let videos: Int
        var isVerified = false
        var isSuspended = false
        var openReports = 0
    }

    private func whole(_ channel: Channel, _ changed: [String: SampleAdminPeople.Changed]) -> AdminChannel {
        let now = changed[channel.id]
        return AdminChannel(
            id: channel.id, name: channel.name, handle: channel.handle, subscribers: channel.subscribers, views: channel.views,
            isVerified: now?.isVerified ?? channel.isVerified, isSuspended: now?.isOff ?? channel.isSuspended,
            openReports: channel.openReports, created: ago(60 * 24 * channel.days), videos: channel.videos, owner: channel.owner,
            suspensionReason: channel.isSuspended && now?.isOff == nil
                ? say("Copies of other channels", "نسخ من قنوات أخرى") : nil)
    }

    func channels(_ changed: [String: SampleAdminPeople.Changed] = [:]) -> [AdminChannel] {
        let yusuf = AdminChannel.Owner(id: "p-2", name: say("Yusuf Haddad", "يوسف حداد"))
        let bilal = AdminChannel.Owner(id: "p-4", name: say("Bilal Osman", "بلال عثمان"))
        let sana = AdminChannel.Owner(id: "p-5", name: say("Sana Rahman", "سناء رحمن"))
        return [
            Channel(
                id: "ch-1", name: oldCity, handle: "oldcity", owner: yusuf, days: 500, subscribers: 48_210, views: 2_940_300,
                videos: 96, isVerified: true, openReports: 1),
            Channel(
                id: "ch-2", name: kitchen, handle: "familykitchen", owner: yusuf, days: 260, subscribers: 12_840,
                views: 611_700, videos: 28),
            Channel(
                id: "ch-3", name: garden, handle: "morninggarden", owner: bilal, days: 80, subscribers: 3120, views: 88_400,
                videos: 31),
            Channel(
                id: "ch-4", name: say("Cooking for beginners", "الطبخ للمبتدئين"), handle: "cook.now", owner: sana, days: 9,
                subscribers: 41, views: 1260, videos: 5, isSuspended: true, openReports: 2),
        ].map { whole($0, changed) }
    }
}

/// The sample people and channels as a service, for UI tests and pictures.
public actor SampleAdminPeople: AdminPeopleServicing {
    struct Changed: Sendable {
        /// Banned or suspended.
        var isOff: Bool?
        var isVerified: Bool?
        var tier: String?
        var warnings = 0
    }

    private let failure: CoreError?
    private var changed: [String: Changed] = [:]

    public init(failure: CoreError? = nil) { self.failure = failure }

    private func words(_ language: AppLanguage) throws -> AdminSampleBoard.Words {
        if let failure { throw failure }
        return AdminSampleBoard.Words(arabic: language == .ar, now: .now)
    }

    private func found<Item: Sendable>(_ items: [Item], _ text: String, _ names: (Item) -> [String?]) -> AdminFound<Item> {
        let found = items.filter { item in
            text.isEmpty || names(item).contains { $0?.localizedCaseInsensitiveContains(text) == true }
        }
        return AdminFound(items: found, total: found.count)
    }

    public func people(_ text: String, _ language: AppLanguage) async throws -> AdminFound<AdminPerson> {
        found(try words(language).people(changed), text) { [$0.name, $0.handle, $0.email] }
    }

    public func channels(_ text: String, _ language: AppLanguage) async throws -> AdminFound<AdminChannel> {
        found(try words(language).channels(changed), text) { [$0.name, $0.handle] }
    }

    public func person(_ id: String, _ language: AppLanguage) async throws -> AdminPerson {
        guard let person = try words(language).people(changed).first(where: { $0.id == id }) else { throw CoreError.notFound }
        return person
    }

    public func channel(_ id: String, _ language: AppLanguage) async throws -> AdminChannel {
        guard let channel = try words(language).channels(changed).first(where: { $0.id == id }) else { throw CoreError.notFound }
        return channel
    }

    public func tiers(_ language: AppLanguage) async throws -> [AdminChoice] { try words(language).tiers }

    public func change(
        _ action: AdminAccountAction, _ id: String, choice: String?, text: String?, email: AppLanguage
    ) async throws -> AdminDecisionOutcome {
        if let failure { throw failure }
        var now = changed[id] ?? Changed()
        switch action {
        case .warn: now.warnings += 1
        case .tier: now.tier = choice
        case .ban, .suspend: now.isOff = true
        case .unban, .restore: now.isOff = false
        case .verify: now.isVerified = true
        case .unverify: now.isVerified = false
        }
        changed[id] = now
        return .done
    }
}
