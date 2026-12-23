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
    var linkSerial = 0

    func open(_ link: StudioLink, in session: StudioSession) async {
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
}
