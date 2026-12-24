import AUNCoreBridge
import Observation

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

    private func open(_ link: StudioLink, content: LinkedContent?, in session: StudioSession) async {
        linkedContent = content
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

    /// The list asked for on the page of `channelID`, once.
    func takeContent(for channelID: String) -> LinkedContent? {
        guard let content = linkedContent, content.channelID == channelID else { return nil }
        linkedContent = nil
        return content
    }
}
