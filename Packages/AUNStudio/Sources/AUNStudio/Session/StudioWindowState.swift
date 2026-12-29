import AUNCoreBridge
import Observation
import SwiftUI

/// What a Studio window was asked to open.
@MainActor @Observable
final class StudioWindowState {
    var passkeyDialog: PasskeyDialog?
    var accountsOpen = false
    var linkedSection: StudioLink.Section?
    /// A period or a video of Analytics a link asked for, until the Analytics page opened it.
    var linkedAnalytics: StudioLink?
    /// The Videos list the Dashboard asked for, until the Videos page showed it.
    private(set) var linkedContent: LinkedContent?
    var linkSerial = 0
    /// The team page, the invitations or the leave dialog open over Studio.
    var teamSheet: TeamSheet?
    /// The bell's list and the accounts, open over Studio.
    var inboxOpen = false
    var accountsShown = false
    /// The theme and language, opened from the identity menu.
    var themeShown = false
    var accountsBinding: Binding<Bool> { Binding(get: { self.accountsShown }, set: { self.accountsShown = $0 }) }
    /// What the bells count: every tab has one.
    var badge = NotificationBadge()
    /// The live stream a notification asked for, until the Live page opened it.
    var linkedStream: LinkedStream?

    /// The invitation or joined video a notification asked for, until the Content page opened it.
    private var linkedCollaboration: (channelID: String, id: String)?

    /// The Upload page was asked for, until Create (iPhone and iPad) opened it.
    var opensUpload = false

    struct LinkedContent {
        let channelID: String
        let list: ContentList
        /// The one video to edit, on top of its list.
        var video: StudioVideo?
    }

    func open(_ link: StudioLink, in session: StudioSession) async { await open(link, content: nil, in: session) }

    /// The channel's Videos page on one list, and one video's editor.
    func openContent(
        _ list: ContentList, video: StudioVideo? = nil, of channelID: String, in session: StudioSession
    ) async {
        let content = LinkedContent(channelID: channelID, list: list, video: video)
        await open(StudioLink(section: .content), content: content, in: session)
    }

    /// The channel's Content page on one invitation or joined video.
    func openCollaboration(_ id: String?, of channelID: String, in session: StudioSession) async {
        linkedCollaboration = id.map { (channelID, $0) }
        await open(StudioLink(section: .content), content: nil, in: session)
    }

    private func open(_ link: StudioLink, content: LinkedContent?, in session: StudioSession) async {
        var link = link
        if link.section == .permissions {
            // Whether the page may be shown depends on the role in the link's channel, so that channel opens first.
            await session.start()
            await session.openChannel(for: link)
            let opened = link.channelID == nil || link.channelID == session.channel?.id
            if !opened || !session.showsPermissions { link.section = .home }
        }
        linkedContent = content
        if link.section != .live { linkedStream = nil }
        opensUpload = link.section == .upload
        linkedSection = link.section
        linkedAnalytics = link.section == .analytics && (link.period != nil || link.videoID != nil) ? link : nil
        linkSerial += 1
        await session.openChannel(for: link)
    }

    /// The link's period and video for the page of `channelID`, once.
    func takeAnalytics(for channelID: String) -> StudioLink? {
        guard let link = linkedAnalytics, link.channelID == nil || link.channelID == channelID else { return nil }
        linkedAnalytics = nil
        return link
    }

    /// The invitation or joined video asked for on the page of `channelID`, once.
    func takeCollaboration(for channelID: String) -> String? {
        guard let linked = linkedCollaboration, linked.channelID == channelID else { return nil }
        linkedCollaboration = nil
        return linked.id
    }

    /// The list asked for on the page of `channelID`, once.
    func takeContent(for channelID: String) -> LinkedContent? {
        guard let content = linkedContent, content.channelID == channelID else { return nil }
        linkedContent = nil
        return content
    }
}
