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

/// One blocked channel or person stored on this device. The videos API has no viewer blocks yet; see `ViewerBlockSyncing`.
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

/// Sends a block or an unblock to the server once the videos API keeps viewer blocks (only channel-to-person blocks
/// exist there today, for a channel's moderators). Until then blocks stay on the device and nothing is sent.
public protocol ViewerBlockSyncing: Sendable {
    func blocked(_ entry: BlockedEntry) async
    func unblocked(id: String) async
}

public struct NoViewerBlockSync: ViewerBlockSyncing {
    public init() {}
    public func blocked(_ entry: BlockedEntry) async {}
    public func unblocked(id: String) async {}
}

/// Device-local block list for the Viewer apps (App Store 1.2, AlUmmahNowApple#91). Hides videos and live streams from
/// blocked channels, and the chat messages, comments and post comments of blocked people, immediately.
@MainActor @Observable
public final class ViewerBlockStore {
    public static let shared = ViewerBlockStore()

    public private(set) var entries: [BlockedEntry] = []
    /// The server hook; a no-op until the API keeps viewer blocks.
    @ObservationIgnored public var sync: any ViewerBlockSyncing = NoViewerBlockSync()

    private let defaults: UserDefaults
    private let persists: Bool
    private let key = "AUNViewerBlockedEntries"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let ephemeralFixtures = defaults === UserDefaults.standard && defaults.bool(forKey: "AUNUseFixtures")
        self.persists = !ephemeralFixtures
        if persists, let data = defaults.data(forKey: key),
            let decoded = try? JSONDecoder().decode([BlockedEntry].self, from: data)
        {
            entries = decoded
        }
    }

    public func blockChannel(id: String?, name: String) {
        let keyID = Self.channelKey(id: id, name: name)
        guard !entries.contains(where: { $0.id == keyID }) else { return }
        let entry = BlockedEntry(id: keyID, kind: .channel, name: name)
        entries.insert(entry, at: 0)
        save()
        synced(entry)
    }

    /// Blocks a live-chat user by stable user ID only (parity with Android #70; never falls back to display name).
    public func blockChatUser(id: String?, name: String) {
        add(id: id, kind: .chatUser, name: name)
    }

    /// Blocks the author of a comment or a post comment by their account id: their comments and chat messages
    /// disappear everywhere at once.
    public func blockPerson(id: String?, name: String) {
        add(id: id, kind: .person, name: name)
    }

    private func add(id: String?, kind: BlockedEntry.Kind, name: String) {
        guard let keyID = Self.chatUserKey(id: id) else { return }
        guard !entries.contains(where: { $0.id == keyID }) else { return }
        let entry = BlockedEntry(id: keyID, kind: kind, name: name)
        entries.insert(entry, at: 0)
        save()
        synced(entry)
    }

    public func unblock(id: String) {
        entries.removeAll { $0.id == id }
        save()
        let sync = sync
        Task { await sync.unblocked(id: id) }
    }

    private func synced(_ entry: BlockedEntry) {
        let sync = sync
        Task { await sync.blocked(entry) }
    }

    /// Removes any blocked channel entry matching `id` or fallback `name` (handles entries saved before a channel ID was present).
    public func unblockChannel(id: String?, name: String?) {
        let cleanID = id?.trimmingCharacters(in: .whitespacesAndNewlines)
        let byID = (cleanID?.isEmpty == false) ? Self.channelKey(id: cleanID, name: name ?? "") : nil
        let cleanName = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let byName = (cleanName?.isEmpty == false) ? Self.channelKey(id: nil, name: cleanName!) : nil
        entries.removeAll { entry in
            guard entry.kind == .channel else { return false }
            if let byID, entry.id == byID { return true }
            if byID != nil && entry.id.hasPrefix("channel:id:") { return false }
            if let byName, entry.id == byName { return true }
            if let cleanName, !cleanName.isEmpty, entry.name.caseInsensitiveCompare(cleanName) == .orderedSame {
                return true
            }
            return false
        }
        save()
    }

    public func isChannelBlocked(id: String?, name: String?) -> Bool {
        let cleanID = id?.trimmingCharacters(in: .whitespacesAndNewlines)
        let byID = (cleanID?.isEmpty == false) ? Self.channelKey(id: cleanID, name: name ?? "") : nil
        let cleanName = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let byName = (cleanName?.isEmpty == false) ? Self.channelKey(id: nil, name: cleanName!) : nil
        return entries.contains { entry in
            guard entry.kind == .channel else { return false }
            if let byID, entry.id == byID { return true }
            // When both the stored block and the queried channel carry a stable ID, match by ID only so
            // two distinct channels that happen to share a display name never collide.
            if byID != nil && entry.id.hasPrefix("channel:id:") { return false }
            if let byName, entry.id == byName { return true }
            if let cleanName, !cleanName.isEmpty, entry.name.caseInsensitiveCompare(cleanName) == .orderedSame {
                return true
            }
            return false
        }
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
        }
    }
}

/// Accessible in-app confirmation for blocking a channel or chat user (never a system alert).
struct ViewerBlockConfirmSheet: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @FocusState private var cancelFocused: Bool
    @AccessibilityFocusState private var cancelSpoken: Bool
    @ScaledMetric(relativeTo: .title2) private var titleSize: CGFloat = 20
    @ScaledMetric(relativeTo: .body) private var bodySize: CGFloat = 15
    @ScaledMetric(relativeTo: .subheadline) private var labelSize: CGFloat = 15
    @State private var contentHeight: CGFloat = 240

    let title: String
    let message: String
    let onConfirm: () -> Void

    var body: some View {
        Group {
            #if os(macOS)
                page.fanousSheetHeight()
            #else
                ScrollView { page }
            #endif
        }
        .scrollBounceBehavior(.basedOnSize)
        .onAppear {
            cancelFocused = true
            cancelSpoken = true
        }
        #if !os(macOS)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        #endif
        .fanousPage()
        .environment(\.layoutDirection, l10n.language.isRTL ? .rightToLeft : .leftToRight)
        #if os(iOS)
            .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.height(contentHeight)])
            .presentationBackground { FanousSurfaceKind(kind: .page, shape: .rect) }
        #elseif os(macOS)
            .frame(width: 460)
        #endif
    }

    private var page: some View {
        VStack(spacing: FanousScale.spacingLg) {
            Image(systemName: "hand.raised.slash")
                .font(.title)
                .foregroundStyle(Fanous.errorText)
                .accessibilityHidden(true)
            Text(title)
                .font(.system(size: titleSize, weight: .bold))
                .foregroundStyle(Fanous.textPrimary)
                .accessibilityAddTraits(.isHeader)
                .fixedSize(horizontal: false, vertical: true)
            Text(message)
                .font(.system(size: bodySize))
                .foregroundStyle(Fanous.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            ViewThatFits {
                HStack(spacing: FanousScale.spacingMd) { buttons }
                VStack(spacing: FanousScale.spacingMd) { buttons }
            }
        }
        .multilineTextAlignment(.center)
        .padding(FanousScale.spacingXl)
        .frame(maxWidth: 460)
        .frame(maxWidth: .infinity)
        #if os(iOS)
            .onGeometryChange(for: CGFloat.self) {
                $0.size.height
            } action: { height in
                if height > 0 { contentHeight = ceil(height) }
            }
        #endif
    }

    /// Large text fills the button's own height: its marks and tails stay clear of the edge.
    private var labelInsets: EdgeInsets {
        dynamicTypeSize.isAccessibilitySize
            ? EdgeInsets(top: 8, leading: 6, bottom: 8, trailing: 6) : EdgeInsets()
    }

    @ViewBuilder private var buttons: some View {
        let cancel = Button {
            dismiss()
        } label: {
            Text(l10n("common.cancel"))
                .font(.system(size: labelSize, weight: .semibold))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(labelInsets)
        }
        .buttonStyle(FanousButtonStyle(.primary))
        .focused($cancelFocused)
        .accessibilityFocused($cancelSpoken)
        .accessibilityIdentifier("block-confirm-cancel")
        #if !os(tvOS)
            cancel.keyboardShortcut(.cancelAction)
        #else
            cancel
        #endif
        Button(role: .destructive) {
            onConfirm()
            dismiss()
        } label: {
            Text(l10n("safety.block.confirm"))
                .font(.system(size: labelSize, weight: .semibold))
                .foregroundStyle(Fanous.errorText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(labelInsets)
        }
        .buttonStyle(FanousButtonStyle(.secondary))
        .accessibilityIdentifier("block-confirm-action")
    }
}

/// Full-width blocked-channel placeholder with wrapped message and Unblock action (scales with Dynamic Type).
struct BlockedChannelCard: View {
    @Environment(\.l10n) private var l10n
    @ScaledMetric(relativeTo: .body) private var bodySize: CGFloat = 16
    @ScaledMetric(relativeTo: .subheadline) private var labelSize: CGFloat = 15

    let channelDisplayName: String
    let cardIdentifier: String
    let unblockIdentifier: String
    let onUnblock: () -> Void

    var body: some View {
        VStack(spacing: FanousScale.spacingMd) {
            Image(systemName: "hand.raised.slash")
                .font(.title2)
                .foregroundStyle(Fanous.textSecondary)
                .accessibilityHidden(true)
            Text(l10n("safety.blocked.channelBanner", channelDisplayName))
                .font(.system(size: bodySize))
                .foregroundStyle(Fanous.textPrimary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                onUnblock()
            } label: {
                Text(l10n("safety.unblock"))
                    .font(.system(size: labelSize, weight: .semibold))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 8)
                    .padding(.horizontal, 6)
            }
            .buttonStyle(FanousButtonStyle(.secondary))
            .accessibilityIdentifier(unblockIdentifier)
        }
        .padding(FanousScale.spacingXl)
        .frame(maxWidth: 640, minHeight: 220)
        .frame(maxWidth: .infinity)
        .fanousMaterial(.hero) { .rounded($0.lg) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(cardIdentifier)
    }
}

#if os(iOS) || os(macOS)
    /// Manage channels and live-chat users blocked on this device.
    struct BlockedListSheet: View {
        @Environment(\.l10n) private var l10n
        @Environment(\.dismiss) private var dismiss
        @ScaledMetric(relativeTo: .body) private var bodySize: CGFloat = 16
        @ScaledMetric(relativeTo: .caption) private var captionSize: CGFloat = 13
        @ScaledMetric(relativeTo: .subheadline) private var labelSize: CGFloat = 15
        let store: ViewerBlockStore

        var body: some View {
            SheetStack {
                Group {
                    if store.entries.isEmpty {
                        EmptyStateView(
                            title: l10n("safety.blockedList.emptyTitle"),
                            message: l10n("safety.blockedList.emptyMessage")
                        )
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("blocked-list-empty")
                    } else {
                        List {
                            ForEach(store.entries) { entry in
                                ViewThatFits(in: .horizontal) {
                                    HStack(spacing: FanousScale.spacingMd) {
                                        entryLabels(entry)
                                        Spacer(minLength: 0)
                                        unblockButton(entry)
                                    }
                                    VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                                        entryLabels(entry)
                                        unblockButton(entry)
                                    }
                                }
                                .padding(.vertical, 4)
                                .listRowBackground(Rectangle().fill(Fanous.surfaceRaised))
                            }
                        }
                        .scrollContentBackground(.hidden)
                    }
                }
                #if os(macOS)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .fanousPage()
                    .macSheetTitle(l10n("safety.blockedList.title"))
                    .macSheetDone(l10n("common.dismiss"), id: "blocked-list-done") { dismiss() }
                #else
                    .fanousPage()
                    .navigationTitle(l10n("safety.blockedList.title"))
                    .fanousHeaderBar()
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .principal) {
                            Text(l10n("safety.blockedList.title"))
                            .fanousFont(.headline)
                            .foregroundStyle(Fanous.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        }
                        ToolbarItem(placement: .cancellationAction) {
                            Button(l10n("common.dismiss")) { dismiss() }
                            .foregroundStyle(Fanous.textPrimary)
                            .accessibilityIdentifier("blocked-list-done")
                        }
                    }
                #endif
            }
            .environment(\.layoutDirection, l10n.language.isRTL ? .rightToLeft : .leftToRight)
            #if os(macOS)
                .frame(minWidth: 420, minHeight: 360)
            #endif
        }

        private func displayName(for entry: BlockedEntry) -> String {
            let trimmed = entry.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
            return l10n(Self.kindKey(entry.kind))
        }

        static func kindKey(_ kind: BlockedEntry.Kind) -> String {
            switch kind {
            case .channel: "safety.blockedList.kind.channel"
            case .chatUser: "safety.blockedList.kind.user"
            case .person: "safety.blockedList.kind.person"
            }
        }

        private func entryLabels(_ entry: BlockedEntry) -> some View {
            VStack(alignment: .leading, spacing: 2) {
                Text(displayName(for: entry))
                    .font(.system(size: bodySize, weight: .medium))
                    .foregroundStyle(Fanous.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(l10n(Self.kindKey(entry.kind)))
                    .font(.system(size: captionSize))
                    .foregroundStyle(Fanous.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }

        private func unblockButton(_ entry: BlockedEntry) -> some View {
            Button {
                store.unblock(id: entry.id)
            } label: {
                Text(l10n("safety.unblock"))
                    .font(.system(size: labelSize, weight: .semibold))
            }
            .buttonStyle(.borderless)
            .foregroundStyle(Fanous.accent)
            .frame(minHeight: 44)
            .accessibilityLabel(l10n("safety.unblockFor", displayName(for: entry)))
            .accessibilityIdentifier("unblock-\(entry.id)")
        }
    }
#endif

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
