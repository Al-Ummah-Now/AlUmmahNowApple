import Foundation

/// The fixtures' collaborations, off unless a launch asks for them, as the server's switch is: `-AUNFixtureCollaborations
/// YES` credits channels on the fixture videos, `-AUNFixtureCollaborations kids` on videos made for kids. Studio reads
/// `-AUNFixtureCollaborationsLoad empty|failing` for the states of its lists.
public enum FixtureCollaborations {
    private static var setting: String? { UserDefaults.standard.string(forKey: "AUNFixtureCollaborations") }
    public static var isOn: Bool { setting.map { !["NO", "0", "false"].contains($0) } ?? false }
    static var isForKids: Bool { setting == "kids" }

    private static func picture(_ name: String) -> URL? {
        Bundle.module.url(forResource: name, withExtension: "png", subdirectory: "thumbs")
    }

    static let studyCircle = VideoCollaborator(
        id: "fixture-study-circle", name: "Quran Study Circle",
        nameLocalized: LocalizedText(en: "Quran Study Circle", ar: "حلقة تدارس القرآن"), handle: "quranstudycircle",
        avatarURL: picture("profile-moon"), isVerified: true, subscriberCount: 12_900)
    static let families = VideoCollaborator(
        id: "fixture-hadith-families", name: "Hadith for Families",
        nameLocalized: LocalizedText(en: "Hadith for Families", ar: "الحديث للأسرة"), handle: "hadithforfamilies",
        subscriberCount: 3_400)
    static let centre = VideoCollaborator(
        id: "fixture-classical-centre", name: "The Centre for Classical Islamic Studies and Quranic Sciences",
        nameLocalized: LocalizedText(
            en: "The Centre for Classical Islamic Studies and Quranic Sciences",
            ar: "مركز الدراسات الإسلامية الكلاسيكية وعلوم القرآن الكريم"), handle: "classicalcentre",
        avatarURL: picture("channel-logo"), subscriberCount: 215_000)
    static let all = [studyCircle, families, centre]

    /// Three, one and two channels, so that every form of the line is on a page.
    static func channels(on videoID: String) -> [VideoCollaborator] {
        guard isOn else { return [] }
        switch videoID {
        case "fixture-1", "fixture-5": return all
        case "fixture-2", "fixture-4": return [studyCircle]
        case "fixture-3": return [families, centre]
        default: return []
        }
    }

    /// As a list credits them: no counts and no subscriptions.
    static func listed(on videoID: String) -> [VideoCollaborator] {
        channels(on: videoID).map {
            var channel = $0
            channel.subscriberCount = nil
            return channel
        }
    }

    static func credit(_ video: Video) -> Video {
        var video = video
        video.collaborators = listed(on: video.id)
        video.madeForKids = isForKids && !video.collaborators.isEmpty
        return video
    }

    /// Which of the fixture channels the viewer subscribes to, kept while the app runs.
    final class Subscriptions: @unchecked Sendable {
        static let shared = Subscriptions()
        private var ids: Set<String> = [studyCircle.id]
        private let lock = NSLock()

        func contains(_ id: String) -> Bool { lock.withLock { ids.contains(id) } }
        func set(_ id: String, _ subscribed: Bool) {
            lock.withLock { if subscribed { ids.insert(id) } else { ids.remove(id) } }
        }
    }

    static func subscription(_ id: String) -> ViewerChannelSubscription {
        let base = all.first { $0.id == id }?.subscriberCount ?? FixtureLibrary.subscribers
        let subscribed = Subscriptions.shared.contains(id)
        let started = id == studyCircle.id
        return .init(isSubscribed: subscribed, subscriberCount: base + (subscribed == started ? 0 : subscribed ? 1 : -1))
    }

    /// The first of the notices, in both apps' bells.
    static func notices(_ now: Date) -> [NotificationEntry] {
        guard isOn else { return [] }
        let owner = [
            "ownerChannel": studyCircle.name, "ownerChannel_ar": studyCircle.nameLocalized?.ar ?? "",
            "channel": FixtureLibrary.channelName.en ?? "", "channel_ar": FixtureLibrary.channelName.ar ?? "",
        ]
        return [
            NotificationEntry(
                id: "fixture-collaboration", category: "collaborations", notificationType: "system",
                notificationKey: "collaborationInvited", title: "",
                params: owner.merging([
                    "videoTitle": "How to study a verse together", "videoTitle_ar": "كيف نتدارس آية معًا",
                ]) { $1 },
                actionUrl: "/studio/collaborations/fixture-invited-1", createdAt: now.addingTimeInterval(-120))
        ]
    }

    static func comments(parentID: String, language: AppLanguage, now: Date) -> [ViewerComment] {
        func text(_ en: String, _ ar: String) -> String { language == .ar ? ar : en }
        func author(_ channel: VideoCollaborator) -> CommentAuthor {
            CommentAuthor(
                userID: "u-\(channel.id)", channelID: channel.id, displayName: channel.name,
                displayNameLocalized: channel.nameLocalized, avatarURL: channel.avatarURL)
        }
        return [
            ViewerComment(
                id: "c-owner", parentID: parentID,
                author: CommentAuthor(
                    userID: "u-owner", channelID: "fixture-channel", displayName: FixtureLibrary.channelName.en ?? "",
                    displayNameLocalized: FixtureLibrary.channelName,
                    avatarURL: Bundle.module.url(forResource: "fixture-avatar", withExtension: "jpg", subdirectory: "channels")),
                text: text(
                    "We read the full surah next week. Bring your questions.",
                    "نقرأ السورة كاملة الأسبوع القادم. أحضروا أسئلتكم."),
                createdAt: now.addingTimeInterval(-3 * 3600), likesCount: 24, authorRole: .creator),
            ViewerComment(
                id: "c-circle", parentID: parentID, author: author(studyCircle),
                text: text("Happy to be part of this one.", "سعدنا بالمشاركة في هذا المرئي."),
                createdAt: now.addingTimeInterval(-5 * 3600), likesCount: 12, authorRole: .collaborator),
            ViewerComment(
                id: "c-centre", parentID: parentID, author: author(centre),
                text: text("The sources we mention are in the description.", "المصادر التي ذكرناها موجودة في الوصف."),
                createdAt: now.addingTimeInterval(-26 * 3600), likesCount: 8, authorRole: .collaborator),
        ]
    }
}

/// Studio's collaborations in memory, with the server's rules: a save goes with the revision it was read at, a channel
/// that can't be invited comes back in `refused`, and an answered invitation is closed.
public actor FixtureCollaborationStore {
    public enum Load: String, Sendable { case normal, empty, failing }

    private let load: Load
    private var lists: [CreditedItem: CollaboratorList] = [:]
    private var invited: [Collaboration]
    private var settings: CollaborationSettings
    private var serial = 0
    private let now: Date

    public init(load: Load? = nil, arabic: Bool = FixtureLibrary.prefersArabic(), now: Date = Date()) {
        let asked = UserDefaults.standard.string(forKey: "AUNFixtureCollaborationsLoad").flatMap(Load.init(rawValue:))
        let load = load ?? asked ?? .normal
        self.load = load
        self.now = now
        invited = load == .empty ? [] : Self.invited(now: now, arabic: arabic)
        settings = CollaborationSettings(refusedChannels: load == .empty ? [] : [Self.channel("fixture-turned-away")])
    }

    static let channels: [CollaborationChannel] =
        FixtureCollaborations.all.map {
            CollaborationChannel(
                id: $0.id, name: $0.name, nameLocalized: $0.nameLocalized, handle: $0.handle, avatarURL: $0.avatarURL)
        } + [
            CollaborationChannel(
                id: "fixture-seerah", name: "Seerah Studio",
                nameLocalized: LocalizedText(en: "Seerah Studio", ar: "استوديو السيرة"), handle: "seerah"),
            CollaborationChannel(
                id: "fixture-community", name: "Community Q&A",
                nameLocalized: LocalizedText(en: "Community Q&A", ar: "أسئلة المجتمع"), handle: "community.qa"),
            CollaborationChannel(
                id: "fixture-turned-away", name: "Daily Reminders",
                nameLocalized: LocalizedText(en: "Daily Reminders", ar: "تذكيرات يومية"), handle: "dailyreminders"),
        ]

    static func channel(_ id: String) -> CollaborationChannel {
        channels.first { $0.id == id } ?? CollaborationChannel(id: id, name: id)
    }

    private static let day: TimeInterval = 86_400

    private func entry(_ id: String, _ state: CollaborationState, analytics: Bool = false) -> CollaboratorList.Entry {
        serial += 1
        let row = "fixture-collab-\(serial)"
        return .init(
            id: row, channel: Self.channel(id), state: state, analytics: analytics,
            expiresAt: state == .waiting ? now.addingTimeInterval(9.5 * Self.day) : nil,
            link: state == .waiting ? URL(string: "https://videos-qa.example/studio/collaborations/\(row)") : nil)
    }

    private func check() throws { if load == .failing { throw CoreError.http(status: 500) } }

    func list(_ item: CreditedItem) throws -> CollaboratorList {
        try check()
        if let list = lists[item] { return list }
        var list = CollaboratorList(revision: "r0")
        if load == .normal, item == .video("fixture-content-1") {
            list.collaborators = [
                entry("fixture-study-circle", .accepted, analytics: true), entry("fixture-hadith-families", .waiting),
                entry("fixture-classical-centre", .declined),
            ]
        }
        lists[item] = list
        return list
    }

    func save(_ changes: [CollaboratorChange], revision: String, _ item: CreditedItem) throws -> CollaboratorList {
        var list = try list(item)
        guard revision == list.revision else { throw refused(Refusal.collaborationChangedElsewhere) }
        guard changes.count <= list.limit else { throw refused(Refusal.collaborationLimit) }
        let before = list.collaborators
        var refusals: [CollaboratorList.Refused] = []
        var open: [CollaboratorList.Entry] = []
        for change in changes {
            if var kept = before.first(where: { $0.channel.id == change.channelId && $0.state.isOpen }) {
                kept.analytics = change.analytics ?? kept.analytics
                open.append(kept)
            } else if change.channelId == "fixture-community" {
                refusals.append(.init(channelId: change.channelId))
            } else {
                open.append(entry(change.channelId, .waiting, analytics: change.analytics ?? false))
            }
        }
        let named = Set(open.map(\.channel.id))
        list.collaborators = open + before.filter { !$0.state.isOpen && !named.contains($0.channel.id) }
        serial += 1
        list.revision = "r\(serial)"
        lists[item] = list
        list.refused = refusals
        return list
    }

    private func refused(_ code: String) -> CoreError { .refused(Refusal(code: code)) }

    func search(_ text: String) -> [CollaborationChannel] {
        let text = text.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "@ "))
        return Self.channels.filter { channel in
            [channel.name, channel.nameLocalized?.ar, channel.handle].compactMap { $0?.lowercased() }.contains {
                $0.contains(text)
            }
        }
    }

    private static func invited(now: Date, arabic: Bool) -> [Collaboration] {
        let mine = CollaborationChannel(
            id: "fixture-channel", name: FixtureLibrary.channelName.en ?? "", nameLocalized: FixtureLibrary.channelName)
        func item(_ index: Int, _ kind: Collaboration.Item.Kind = .video, premiere: Date? = nil) -> Collaboration.Item {
            let source = FixtureLibrary.items[index]
            return .init(
                kind: kind, id: "fixture-theirs-\(index)", title: source.titleEN, titleLocalized: source.title,
                thumbnailUrl: FixtureLibrary.thumbnail(source.thumb, arabic: arabic), scheduledFor: premiere)
        }
        return [
            Collaboration(
                id: "fixture-invited-1", state: .waiting, channel: mine, ownerChannel: channel("fixture-study-circle"),
                item: item(2), expiresAt: now.addingTimeInterval(9.5 * day)),
            Collaboration(
                id: "fixture-invited-2", state: .waiting, channel: mine, ownerChannel: channel("fixture-classical-centre"),
                item: item(5, premiere: now.addingTimeInterval(3 * day)), expiresAt: now.addingTimeInterval(0.5 * day)),
            Collaboration(
                id: "fixture-invited-3", state: .waiting, channel: mine, ownerChannel: channel("fixture-hadith-families"),
                item: nil, expiresAt: now.addingTimeInterval(4.5 * day)),
            Collaboration(
                id: "fixture-joined-1", state: .accepted, channel: mine, ownerChannel: channel("fixture-seerah"),
                item: item(6), analytics: true),
            Collaboration(
                id: "fixture-joined-2", state: .accepted, channel: mine, ownerChannel: channel("fixture-study-circle"),
                item: item(3, .stream)),
        ]
    }

    func page(_ view: CollaborationView) throws -> CollaborationPage {
        try check()
        let waiting = invited.filter { $0.state == .waiting }
        return CollaborationPage(
            items: view == .invitations ? waiting : invited.filter { $0.state == .accepted }, waiting: waiting.count)
    }

    func one(_ id: String) throws -> Collaboration {
        try check()
        guard let found = invited.first(where: { $0.id == id }) else { throw refused("not_found") }
        return found
    }

    func answer(_ id: String, _ answer: CollaborationAnswer) throws -> Collaboration {
        var row = try one(id)
        switch answer {
        case .accept:
            guard row.state == .waiting else { throw refused(Refusal.invitationClosed) }
            guard row.item != nil else { throw refused("item_not_ready") }
            row.state = .accepted
        case .decline(let refuse):
            guard row.state == .waiting else { throw refused(Refusal.invitationClosed) }
            row.state = .declined
            row.item = nil
            if refuse { settings.refusedChannels.insert(row.ownerChannel, at: 0) }
        case .withdraw:
            guard row.state == .accepted else { throw refused(Refusal.invitationClosed) }
            row.state = .withdrawn
            row.item = nil
        }
        row.expiresAt = nil
        invited = invited.map { $0.id == id ? row : $0 }
        return row
    }

    func preview(_ id: String) throws -> CollaborationPreview {
        guard let item = try one(id).item else { throw refused("not_found") }
        let clip = Bundle.module.url(forResource: "kahf", withExtension: "mp4", subdirectory: "videos")
        return CollaborationPreview(
            id: item.id, playUrl: id == "fixture-invited-2" ? nil : clip, thumbnailUrl: item.thumbnailUrl, duration: 1_468,
            captions: [
                .init(
                    language: "en", label: "English", labelLocalized: LocalizedText(en: "English", ar: "الإنجليزية"),
                    url: "/api/collaborations/\(id)/preview/captions/en")
            ])
    }

    func currentSettings() throws -> CollaborationSettings {
        try check()
        return settings
    }

    func saveSettings(_ change: CollaborationSettingsChange) throws -> CollaborationSettings {
        try check()
        settings.showInTabs = change.showInTabs ?? settings.showInTabs
        settings.whoCanInvite = change.whoCanInvite ?? settings.whoCanInvite
        settings.refusedChannels.removeAll { change.allowChannels?.contains($0.id) == true }
        return settings
    }
}

extension FixtureStudioService: CollaborationsServicing {
    public func collaborators(of item: CreditedItem, accountID: String?) async throws -> CollaboratorList {
        try await collaborationStore.list(item)
    }
    public func saveCollaborators(
        _ channels: [CollaboratorChange], revision: String, of item: CreditedItem, accountID: String?
    ) async throws -> CollaboratorList { try await collaborationStore.save(channels, revision: revision, item) }
    public func channelsToInvite(matching query: String, accountID: String?) async throws -> [CollaborationChannel] {
        await collaborationStore.search(query)
    }
    public func collaborations(
        _ view: CollaborationView, channelID: String, cursor: String?, accountID: String?
    ) async throws -> CollaborationPage { try await collaborationStore.page(view) }
    public func collaboration(id: String, accountID: String?) async throws -> Collaboration {
        try await collaborationStore.one(id)
    }
    public func answerCollaboration(
        _ id: String, _ answer: CollaborationAnswer, accountID: String?
    ) async throws -> Collaboration { try await collaborationStore.answer(id, answer) }
    public func collaborationPreview(id: String, accountID: String?) async throws -> CollaborationPreview {
        try await collaborationStore.preview(id)
    }
    public func collaborationAnalytics(
        id: String, period: DateInterval, accountID: String?
    ) async throws -> SharedVideoAnalytics {
        guard try await collaborationStore.one(id).opensAnalytics else { throw CoreError.refused(Refusal(code: "forbidden")) }
        return SharedVideoAnalytics(
            stats: Self.stats(FixtureLibrary.items[6], nil, period), retention: try await retention(videoID: id, period: period))
    }
    public func collaborationCaption(_ caption: CollaborationPreview.Caption, accountID: String?) async throws -> String {
        "WEBVTT\n\n00:00:00.000 --> 00:01:00.000\nIn the name of Allah, the Most Merciful\n"
    }
    public func collaborationSettings(
        channelID: String, refusedCursor: String?, accountID: String?
    ) async throws -> CollaborationSettings { try await collaborationStore.currentSettings() }
    public func saveCollaborationSettings(
        _ change: CollaborationSettingsChange, channelID: String, accountID: String?
    ) async throws -> CollaborationSettings { try await collaborationStore.saveSettings(change) }
}
