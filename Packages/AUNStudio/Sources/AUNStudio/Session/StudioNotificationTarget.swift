import AUNCoreBridge
import AUNDesign
import SwiftUI

/// Where a notification leads in Studio: the screen it is about, in its own channel, or its page on the site.
struct StudioNotificationTarget: Equatable {
    enum Place: Equatable {
        /// One of Studio's sections.
        case section(StudioLink)
        /// One video's editor. The address names no channel, so the video says which one it is in.
        case video(String)
        case live(channelID: String, streamID: String)
        case invitations
        /// An invitation to a video, or a video the channel joined. The address names no channel, so it says which one.
        case collaboration(String)
    }

    /// Nil for what Studio has no screen for.
    let place: Place?
    /// Its page on the site: also where it opens when the place cannot be, as when the channel is not this account's.
    let page: URL

    /// Nil for anything but a path on the site.
    init?(_ item: OpenedNotification.Item, site: URL, language: AppLanguage) {
        guard let address = NotificationAddress(item.action), let page = address.page(on: site, language: language) else {
            return nil
        }
        self.page = page
        place = Self.place(address.segments, key: item.key)
    }

    private static func place(_ segments: [String], key: String?) -> Place? {
        switch (segments.first, segments.count) {
        case ("studio", _): return studio(Array(segments.dropFirst()), key: key)
        // The upload's own notifications point at the watch page and at the site's editor.
        case ("video", 2...3) where key == "uploadReady" || key == "uploadFailed": return .video(segments[1])
        // An upload that needs the person: the page with the queue.
        case ("upload", 1): return .section(StudioLink(section: .upload))
        case ("settings", 2) where segments[1] == "channel-invites": return .invitations
        case ("settings", 4) where segments[1] == "channel" && segments[3] == "team":
            return .section(StudioLink(channelID: segments[2], section: .permissions))
        default: return nil
        }
    }

    /// What follows `/studio`.
    private static func studio(_ parts: [String], key: String?) -> Place? {
        guard let first = parts.first else { return .section(StudioLink(section: .home)) }
        if first == "video" { return parts.count == 3 && parts[2] == "edit" ? .video(parts[1]) : nil }
        if first == "collaborations" { return parts.count == 2 ? .collaboration(parts[1]) : nil }
        guard first != "go" else { return nil }
        func section(_ section: StudioLink.Section) -> Place { .section(StudioLink(channelID: first, section: section)) }
        switch Array(parts.dropFirst()) {
        case [], ["dashboard"]: return section(.home)
        case ["content"], ["content", "videos"]: return section(.content)
        case ["content", "deleted"]: return section(.deleted)
        // Comments that wait are decided on the Dashboard.
        case ["comments"]: return section(.home)
        case ["analytics"]: return section(.analytics)
        case ["settings", "permissions"]: return section(.permissions)
        // Premieres are made and changed on the site: Studio's Live page does not list them.
        case ["content", "live"]: return key == "premiereCancelled" ? nil : section(.live)
        case let rest where rest.count == 3 && rest[0] == "content" && rest[1] == "live":
            return .live(channelID: first, streamID: rest[2])
        case let rest where rest.count == 4 && rest[0] == "content" && rest[1] == "videos" && rest[3] == "edit":
            return .video(rest[2])
        default: return nil
        }
    }
}

/// A live stream a notification asked for, until the Live page (Create on iPhone and iPad) opened it.
struct LinkedStream {
    let stream: StudioLiveStream
    let channelID: String
    /// Its page on the site, for when a stream on air keeps the Live page.
    let page: URL
}

extension StudioWindowState {
    /// Shows what a notification is about. False when it belongs on the site instead: Studio has no screen for it, the
    /// account cannot work in its channel, or it could not be read.
    func open(_ place: StudioNotificationTarget.Place?, page: URL, in session: StudioSession) async -> Bool {
        guard let place else { return false }
        await closeSheets()
        switch place {
        case .invitations:
            teamSheet = .invitations
            return true
        case .section(let link):
            guard await select(link.channelID, in: session), session.canShow(link.section) else { return false }
            await open(link, in: session)
            return true
        case .video(let id):
            return await openEditor(of: id, in: session)
        case .collaboration(let id):
            guard session.shows(.collaborations),
                let row = try? await session.services.collaborations.collaboration(id: id, accountID: session.account?.id),
                await select(row.channel.id, in: session), session.showsContent
            else { return false }
            await openCollaboration(id, of: row.channel.id, in: session)
            return true
        case .live(let channelID, let streamID):
            guard await select(channelID, in: session), session.showsLive,
                let streams = try? await session.services.liveStudio.liveStreams(channelID: channelID),
                let stream = streams.first(where: { $0.id == streamID && $0.kind == .live && $0.status != .cancelled })
            else { return false }
            linkedStream = LinkedStream(stream: stream, channelID: channelID, page: page)
            await open(StudioLink(channelID: channelID, section: .live), in: session)
            return true
        }
    }

    /// One video's editor, in the video's own channel. False when it could not be read or is not this account's to edit.
    func openEditor(of id: String, in session: StudioSession) async -> Bool {
        guard let video = try? await session.services.studio.video(id, accountID: session.account?.id),
            let channelID = video.channelID, await select(channelID, in: session), session.showsContent,
            session.channel?.can("video.edit") == true
        else { return false }
        await openContent(.all, video: video, of: channelID, in: session)
        return true
    }

    /// The live stream asked for on the page of `channelID`, once.
    func takeStream(for channelID: String?) -> LinkedStream? {
        guard let linked = linkedStream, linked.channelID == channelID else { return nil }
        linkedStream = nil
        return linked
    }

    private func select(_ channelID: String?, in session: StudioSession) async -> Bool {
        guard let channelID else { return true }
        guard let channel = session.channels.first(where: { $0.id == channelID }) else { return false }
        if channel.id != session.channel?.id { await session.select(channel) }
        return session.channel?.id == channelID
    }

    /// One sheet cannot open over another, nor while it is closing.
    private func closeSheets() async {
        guard inboxOpen || accountsShown || themeShown || teamSheet != nil else { return }
        (inboxOpen, accountsShown, themeShown, teamSheet) = (false, false, false, nil)
        try? await Task.sleep(for: .milliseconds(700))
    }
}

extension StudioSession {
    fileprivate func canShow(_ section: StudioLink.Section) -> Bool {
        switch section {
        case .home: showsDashboard
        case .content: showsContent
        case .deleted: showsDeleted
        case .analytics: showsAnalytics
        case .live: showsLive
        case .permissions: showsPermissions
        case .upload: showsUpload
        }
    }
}

extension View {
    /// A tap on a system notification, also the one that started the app, opens here and is read. Every window has
    /// this, as any of them can be the only one: the first to see the notification takes it.
    func opensSystemNotifications(session: StudioSession, window: StudioWindowState) -> some View {
        modifier(OpensSystemNotifications(session: session, window: window))
    }
}

private struct OpensSystemNotifications: ViewModifier {
    private struct Waiting: Equatable {
        var item: OpenedNotification.Item?
        var isReady: Bool
    }

    @Environment(\.l10n) private var l10n
    @Environment(\.openURL) private var openURL
    let session: StudioSession
    let window: StudioWindowState

    /// The account's channels are known, and what they show: before that nothing can say where a notification leads.
    private var waiting: Waiting {
        Waiting(
            item: OpenedNotification.shared.item, isReady: session.phase == .signedIn && session.channelsState == .loaded)
    }

    func body(content: Content) -> some View {
        content
            .task { OpenedNotification.shared.openForAutomation() }
            .onChange(of: waiting, initial: true) { _, waiting in
                guard waiting.isReady, let item = OpenedNotification.shared.take() else { return }
                Task { await window.open(item, in: session, language: l10n.language) { openURL($0) } }
                guard let id = item.id else { return }
                Task {
                    let counts = try? await session.services.notifications.setRead(true, ids: [id])
                    if let counts { window.badge = counts }
                }
            }
    }
}

extension StudioWindowState {
    /// Opens a notification, from the system or from the bell's list; `browser` gets what belongs on the site.
    func open(
        _ item: OpenedNotification.Item, in session: StudioSession, language: AppLanguage, browser: (URL) -> Void
    ) async {
        guard let target = StudioNotificationTarget(item, site: session.environment.webBaseURL, language: language) else {
            AUNLog.studio.error("A notification without a page")
            return
        }
        if await !open(target.place, page: target.page, in: session) { browser(target.page) }
    }
}
