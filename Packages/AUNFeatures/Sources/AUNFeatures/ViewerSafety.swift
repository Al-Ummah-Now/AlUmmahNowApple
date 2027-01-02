import AUNAccount
import AUNCoreBridge
import AUNDesign
import Foundation
import SwiftUI

/// Web URLs for reporting videos, channels, live streams, and live chat messages from guest viewers
/// (App Store 1.2, AlUmmahNowApple#91). Points at the public guest `/[locale]/report` page.
public enum ViewerReportURL {
    private static func localeSegment(_ language: String) -> String {
        language.lowercased().hasPrefix("ar") ? "ar" : "en"
    }

    private static func build(webBaseURL: URL, language: String, queryItems: [URLQueryItem]) -> URL {
        var components = URLComponents(url: webBaseURL, resolvingAgainstBaseURL: false) ?? URLComponents()
        components.user = nil
        components.password = nil
        let scheme = components.scheme?.lowercased()
        let host = components.host?.lowercased()
        if scheme != "https" && !(scheme == "http" && host.map(SafeInput.isLoopbackHost) == true) {
            components.scheme = "https"
            components.host = AppEnvironment.qa.webBaseURL.host
            components.port = nil
        } else if let host, !SafeInput.isSafeHostname(host) {
            components.scheme = "https"
            components.host = AppEnvironment.qa.webBaseURL.host
            components.port = nil
        }
        components.path = "/\(localeSegment(language))/report"
        components.queryItems = queryItems.filter { !($0.value ?? "").isEmpty }
        components.fragment = nil
        return components.url ?? AppEnvironment.qa.webBaseURL
    }

    public static func video(id: String, language: String, webBaseURL: URL) -> URL {
        build(
            webBaseURL: webBaseURL, language: language,
            queryItems: [URLQueryItem(name: "type", value: "video"), URLQueryItem(name: "id", value: id)]
        )
    }

    public static func channel(id: String, language: String, webBaseURL: URL) -> URL {
        build(
            webBaseURL: webBaseURL, language: language,
            queryItems: [URLQueryItem(name: "type", value: "channel"), URLQueryItem(name: "id", value: id)]
        )
    }

    /// An ad: its id and where it was seen, nothing else.
    public static func ad(id: String, surface: AdSurface, language: String, webBaseURL: URL) -> URL {
        build(
            webBaseURL: webBaseURL, language: language,
            queryItems: [
                URLQueryItem(name: "type", value: "ad"), URLQueryItem(name: "id", value: id),
                URLQueryItem(name: "surface", value: surface.rawValue),
            ])
    }

    public static func liveStream(id: String, language: String, webBaseURL: URL) -> URL {
        build(
            webBaseURL: webBaseURL, language: language,
            queryItems: [URLQueryItem(name: "type", value: "livestream"), URLQueryItem(name: "id", value: id)]
        )
    }

    public static func liveChat(
        streamID: String, messageID: String, language: String, webBaseURL: URL
    ) -> URL {
        build(
            webBaseURL: webBaseURL, language: language,
            queryItems: [
                URLQueryItem(name: "type", value: "live_chat"),
                URLQueryItem(name: "stream", value: streamID),
                URLQueryItem(name: "message", value: messageID),
            ]
        )
    }
}

/// What is being reported on Apple TV, which has no browser: the page that says where to report it.
public struct ViewerReportRequest: Identifiable, Equatable, Sendable {
    public let id: String
    public let titleKey: String
    public let bodyKey: String
    public let url: URL

    public static func video(id: String, language: String, webBaseURL: URL) -> Self {
        Self(
            id: "video:\(id)", titleKey: "safety.report.video", bodyKey: "safety.report.tvBody",
            url: ViewerReportURL.video(id: id, language: language, webBaseURL: webBaseURL))
    }

    public static func liveStream(id: String, language: String, webBaseURL: URL) -> Self {
        Self(
            id: "stream:\(id)", titleKey: "safety.report.stream", bodyKey: "safety.report.tvStreamBody",
            url: ViewerReportURL.liveStream(id: id, language: language, webBaseURL: webBaseURL))
    }

    public static func liveChat(streamID: String, messageID: String, language: String, webBaseURL: URL) -> Self {
        Self(
            id: "chat:\(messageID)", titleKey: "safety.report.message", bodyKey: "safety.report.tvMessageBody",
            url: ViewerReportURL.liveChat(
                streamID: streamID, messageID: messageID, language: language, webBaseURL: webBaseURL))
    }
}

/// One blocked channel or person, as this device keeps it.
public struct BlockedEntry: Identifiable, Hashable, Codable, Sendable {
    /// `chatUser` and `person` share one key per account (`user:id:`): a person blocked in a chat is blocked in comments
    /// and posts too, and the other way round. `person` is one blocked from a comment or a post.
    public enum Kind: String, Codable, Hashable, Sendable { case channel, chatUser, person }

    public var id: String
    public var kind: Kind
    public var name: String
    public var blockedAt: Date

    public init(id: String, kind: Kind, name: String, blockedAt: Date = Date()) {
        self.id = id
        self.kind = kind
        self.name = name
        self.blockedAt = blockedAt
    }
}

/// The viewer's block list (App Store 1.2, AlUmmahNowApple#91; wiki AUN-VIEWER-BLOCKS). Hides videos and live streams from
/// blocked channels, and the chat messages, comments and post comments of blocked people, immediately.
///
/// A guest's list stays on the device. At sign-in it joins the account's, and from then on the device holds a copy of that:
/// a change shows here at once and is sent, or kept to be sent when the server cannot be reached.
@MainActor @Observable
public final class ViewerBlockStore {
    public static let shared = ViewerBlockStore()
    /// The most a device keeps for a guest.
    public nonisolated static let guestLimit = 50

    public private(set) var entries: [BlockedEntry] = []
    /// The L10n key that says why the last block was not kept, until dismissed.
    public var notice: String?

    /// Whose list this is; nil for a guest's.
    @ObservationIgnored private(set) var account: String?
    /// Changes the server has not answered yet: an entry's id, and whether it is blocked.
    @ObservationIgnored private(set) var pending: [String: Bool] = [:]
    @ObservationIgnored private var service: (any ViewerBlocksServing)?
    @ObservationIgnored private var sending = false
    /// The whole list is on its way to the account: its entries are not sent one by one as well.
    @ObservationIgnored private var merging = false
    private let defaults: UserDefaults
    private let persists: Bool
    private let key = "AUNViewerBlockedEntries"
    private let accountKey = "AUNViewerBlocksAccount"
    private let pendingKey = "AUNViewerBlocksPending"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let ephemeralFixtures = defaults === UserDefaults.standard && defaults.bool(forKey: "AUNUseFixtures")
        self.persists = !ephemeralFixtures
        if persists, let data = defaults.data(forKey: key),
            let decoded = try? JSONDecoder().decode([BlockedEntry].self, from: data)
        {
            entries = decoded
            account = defaults.string(forKey: accountKey)
            pending = defaults.dictionary(forKey: pendingKey) as? [String: Bool] ?? [:]
        }
    }

    /// False when the list is full (`notice` says so).
    @discardableResult
    public func blockChannel(id: String?, name: String) -> Bool {
        add(BlockedEntry(id: Self.channelKey(id: id, name: name), kind: .channel, name: name))
    }

    /// Blocks a live-chat user by stable user ID only (parity with Android #70; never falls back to display name).
    public func blockChatUser(id: String?, name: String) {
        if let key = Self.chatUserKey(id: id) { add(BlockedEntry(id: key, kind: .chatUser, name: name)) }
    }

    /// Blocks the author of a comment or a post comment by their account id: their comments and chat messages
    /// disappear everywhere at once.
    public func blockPerson(id: String?, name: String) {
        if let key = Self.chatUserKey(id: id) { add(BlockedEntry(id: key, kind: .person, name: name)) }
    }

    @discardableResult
    private func add(_ entry: BlockedEntry) -> Bool {
        guard !entries.contains(where: { $0.id == entry.id }) else { return true }
        guard entries.count < (account == nil ? Self.guestLimit : NativeViewerBlocks.limit) else {
            notice = fullNotice
            return false
        }
        entries.insert(entry, at: 0)
        changed(entry.id, blocked: true)
        return true
    }

    /// What a text says of these blocks: on this device for a guest, and everywhere for an account, which also loses its
    /// subscription to a blocked channel.
    func text(_ key: String) -> String { account == nil ? key : key + ".account" }

    private var fullNotice: String {
        #if os(tvOS)
            "safety.block.full"
        #else
            account == nil ? "safety.block.fullGuest" : "safety.block.full"
        #endif
    }

    public func unblock(id: String) {
        entries.removeAll { $0.id == id }
        changed(id, blocked: false)
    }

    /// Removes any blocked channel entry matching `id` or fallback `name` (handles entries saved before a channel ID was present).
    public func unblockChannel(id: String?, name: String?) {
        for entry in entries where Self.matches(entry, id: id, name: name) { unblock(id: entry.id) }
    }

    private func changed(_ id: String, blocked: Bool) {
        if account != nil, Self.target(of: id) != nil { pending[id] = blocked }
        save()
        Task { await send() }
    }

    // MARK: The account's list

    /// At the start, and after every sign-in and sign-out. A guest's list joins the account's; signing out takes the
    /// account's list off the device.
    public func follow(_ service: (any ViewerBlocksServing)?, account id: String?) async {
        guard let id else {
            self.service = nil
            if account != nil { belong(to: nil) }
            return
        }
        // An account without a way to read its list keeps what the device has.
        guard let service else { return }
        self.service = service
        if account != id { join(id) }
        let waiting = entries.filter { pending[$0.id] == true }.compactMap { Self.target(of: $0.id) }
        do {
            // One call for a device's whole list; what the server refuses is left out by it.
            if waiting.count > 1 {
                merging = true
                defer { merging = false }
                try await service.merge(waiting)
                guard account == id else { return }
                for block in waiting where pending[Self.key(of: block)] == true { pending[Self.key(of: block)] = nil }
            }
            await send()
            let list = try await service.blocks()
            guard account == id else { return }
            take(list)
        } catch {
            AUNLog.network.error("Blocks not read: \(String(describing: error), privacy: .public)")
        }
    }

    /// Another account's list leaves the device, and a guest's goes to the new account.
    private func join(_ id: String) {
        let guest = account == nil ? entries.map(\.id) : []
        if account != nil { belong(to: nil) }
        account = id
        for key in guest where Self.target(of: key) != nil { pending[key] = true }
        save()
    }

    /// Only what never was the account's stays: channels known by name alone.
    private func belong(to id: String?) {
        entries.removeAll { Self.target(of: $0.id) != nil }
        pending = [:]
        account = id
        save()
    }

    /// The account's list, with the changes it does not know of yet.
    private func take(_ list: [ViewerBlock]) {
        let known = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let listed = Set(list.map(Self.key))
        let own = entries.filter { !listed.contains($0.id) && (Self.target(of: $0.id) == nil || pending[$0.id] == true) }
        entries =
            own
            + list.filter { pending[Self.key(of: $0)] != false }.map { block in
                let key = Self.key(of: block)
                return known[key]
                    ?? BlockedEntry(id: key, kind: block.kind == .channel ? .channel : .person, name: block.displayName ?? "")
            }
        save()
    }

    /// Sends what waits, one after the other. One that fails waits for the next change or the next start.
    private func send() async {
        guard !sending, !merging else { return }
        sending = true
        defer { sending = false }
        var failed: Set<String> = []
        while let service, let account, let (key, blocked) = pending.first(where: { !failed.contains($0.key) }),
            let block = Self.target(of: key)
        {
            var refusal: ViewerBlockRefusal?
            do {
                if blocked {
                    try await service.block(block)
                    if block.kind == .channel { SubscriptionChanges.shared.tell(.left(block.id)) }
                } else {
                    try await service.unblock(block)
                }
            } catch {
                refusal = ViewerBlockRefusal(error)
                if refusal == nil {
                    AUNLog.network.error("Block not sent: \(String(describing: error), privacy: .public)")
                    failed.insert(key)
                }
            }
            guard self.account == account, !failed.contains(key), pending[key] == blocked else { continue }
            pending[key] = nil
            if let refusal {
                entries.removeAll { $0.id == key }
                notice = refusal == .limitReached ? "safety.block.full" : "safety.block.own"
            }
            save()
        }
    }

    private static func key(of block: ViewerBlock) -> String {
        "\(block.kind.rawValue):id:\(block.id)"
    }

    /// What the server knows an entry as; nil for a channel known by name alone.
    private static func target(of key: String) -> ViewerBlock? {
        for kind in [ViewerBlock.Kind.channel, .user] {
            let prefix = "\(kind.rawValue):id:"
            guard key.hasPrefix(prefix) else { continue }
            let id = String(key.dropFirst(prefix.count))
            return id.range(of: "^[A-Za-z0-9_-]{1,128}$", options: .regularExpression) == nil ? nil : .init(kind: kind, id: id)
        }
        return nil
    }

    public func isChannelBlocked(id: String?, name: String?) -> Bool {
        entries.contains { Self.matches($0, id: id, name: name) }
    }

    private static func matches(_ entry: BlockedEntry, id: String?, name: String?) -> Bool {
        guard entry.kind == .channel else { return false }
        let cleanID = id?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cleanName = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !cleanID.isEmpty {
            if entry.id == channelKey(id: cleanID, name: "") { return true }
            // When both the stored block and the queried channel carry a stable ID, match by ID only so
            // two distinct channels that happen to share a display name never collide.
            if entry.id.hasPrefix("channel:id:") { return false }
        }
        guard !cleanName.isEmpty else { return false }
        return entry.id == channelKey(id: nil, name: cleanName) || entry.name.caseInsensitiveCompare(cleanName) == .orderedSame
    }

    public func isChatUserBlocked(id: String? = nil, name: String? = nil) -> Bool {
        isPersonBlocked(id: id)
    }

    /// Whether the person with this account id is blocked, from a chat, a comment or a post.
    public func isPersonBlocked(id: String?) -> Bool {
        guard let byID = Self.chatUserKey(id: id) else { return false }
        return entries.contains { $0.kind != .channel && $0.id == byID }
    }

    public func filterComments(_ comments: [ViewerComment]) -> [ViewerComment] {
        comments.filter { !isPersonBlocked(id: $0.author.userID) }
    }

    public func filterVideos(_ videos: [Video]) -> [Video] {
        videos.filter { !isChannelBlocked(id: $0.channelID, name: $0.channelName) && !creditsBlocked($0.collaborators) }
    }

    public func filterRails(_ rails: [HomeRail]) -> [HomeRail] {
        rails.compactMap { rail in
            var kept = rail
            kept.videos = filterVideos(rail.videos)
            return kept.videos.isEmpty ? nil : kept
        }
    }

    public func filterLiveStreams(_ streams: [LiveStream]) -> [LiveStream] {
        streams.filter { !isChannelBlocked(id: $0.channelID, name: $0.channelName) && !creditsBlocked($0.collaborators) }
    }

    func filterCollaborations(_ items: [ViewerCollaboration]) -> [ViewerCollaboration] {
        items.filter {
            switch $0 {
            case .video(let entry): !filterVideos([entry.video]).isEmpty
            case .stream(let stream): !filterLiveStreams([stream]).isEmpty
            }
        }
    }

    /// A channel's Home sections that have something to show: the server's own word for empty is not relied on.
    func filterSections(_ sections: [ViewerChannelSection], hidesPosts: Bool = false) -> [ViewerChannelSection] {
        sections.filter { section in
            guard section.isEmpty != true, let content = section.populatedContent else { return false }
            if section.isCollaborations { return !filterCollaborations(section.collaborations).isEmpty }
            let entries = [content.videos, content.playlists, content.channels].contains { $0?.isEmpty == false }
            return entries || content.playlist != nil || content.spotlight?.trailer != nil || content.spotlight?.returning != nil
                || !filterLiveStreams(content.streams ?? []).isEmpty || (!hidesPosts && content.posts?.isEmpty == false)
        }
    }

    /// Lists leave out what credits a channel the viewer blocked. The item's own page still opens from a link.
    private func creditsBlocked(_ channels: [VideoCollaborator]) -> Bool {
        channels.contains { isChannelBlocked(id: $0.id, name: $0.name) }
    }

    public func filterMessages(_ messages: [LiveChatMessage]) -> [LiveChatMessage] {
        messages.filter { !isChatUserBlocked(id: $0.userID, name: $0.authorName) }
    }

    static func channelKey(id: String?, name: String) -> String {
        if let id = id?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty { return "channel:id:\(id)" }
        return "channel:name:\(name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())"
    }

    static func chatUserKey(id: String?) -> String? {
        guard let id = id?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else { return nil }
        return "user:id:\(id)"
    }

    private func save() {
        guard persists else { return }
        if let data = try? JSONEncoder().encode(entries) {
            defaults.set(data, forKey: key)
            defaults.set(account, forKey: accountKey)
            defaults.set(pending, forKey: pendingKey)
        }
    }
}

extension ViewerBlockStore {
    /// The list of whoever is signed in, once that is known.
    func follow(_ core: CoreBridge, _ session: ViewerSession) async {
        // An account that could not be read is no sign-out: its list and unsent changes stay.
        guard session.phase != .loading, !session.isUnread else { return }
        await follow(core.viewerBlocks, account: session.isSignedIn ? session.account?.id : nil)
    }
}

extension ViewerChannelSection {
    /// The creator's title, or the type's own words; the page's title for a type this app does not know.
    func heading(_ l10n: L10n, fallback: String) -> String {
        if let custom = title?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty, custom != type + " section" {
            return custom
        }
        switch type {
        case "channel_spotlight", "featured_videos", "recent_uploads", "popular_uploads", "shorts", "live_streams",
            "liked_videos", "single_playlist", "multiple_playlists", "created_playlists", "featured_channels",
            "subscribed_channels", "community_posts", "collaborations":
            return l10n("viewer.channelSection." + titleKey)
        default: return fallback
        }
    }
}
