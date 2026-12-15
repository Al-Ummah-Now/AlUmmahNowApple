import AUNCoreBridge
import Foundation
import Testing

/// Studio's Share gives the links the web's Share buttons copy (shared-types `shortLinkUrl`, ShareLinkButton).
struct StudioShareLinksTests {
    private let qa = AppEnvironment.qa
    private let local = AppEnvironment(name: "local", apiBaseURL: URL(string: "http://localhost:8787")!)

    @Test func channelByHandleElseID() {
        let handle = StudioChannel(id: "c1", name: "Noor", handle: "noor.media")
        #expect(
            StudioShareLinks.channel(handle, environment: qa, language: .en)?.absoluteString
                == "https://qa.alummahnow.link/@noor.media")
        #expect(
            StudioShareLinks.channel(handle, environment: qa, language: .ar)?.absoluteString
                == "https://qa.alummahnow.link/@noor.media?lang=ar")
        let atHandle = StudioChannel(id: "c1", name: "Noor", handle: "@noor.media")
        #expect(
            StudioShareLinks.channel(atHandle, environment: qa, language: .en)?.absoluteString
                == "https://qa.alummahnow.link/@noor.media")
        let noHandle = StudioChannel(id: "c1", name: "Noor")
        #expect(
            StudioShareLinks.channel(noHandle, environment: qa, language: .ar)?.absoluteString
                == "https://qa.alummahnow.link/c/c1?lang=ar")
        let empty = StudioChannel(id: "c1", name: "Noor", handle: "")
        #expect(
            StudioShareLinks.channel(empty, environment: qa, language: .en)?.absoluteString == "https://qa.alummahnow.link/c/c1")
    }

    /// The Worker refuses an Arabic handle, so the web shares the channel page itself (`channelPath`); so does Studio.
    @Test func arabicHandleSharesThePage() {
        let arabic = StudioChannel(id: "c1", name: "قناة النور", handle: "قناة_النور")
        let url = StudioShareLinks.channel(arabic, environment: qa, language: .ar)
        #expect(url?.host() == "videos.qa.alummahnow.net")
        #expect(url?.path(percentEncoded: false) == "/ar/@قناة_النور")
        #expect(url?.query() == nil)
    }

    @Test func noShortLinkHostSharesThePage() {
        let channel = StudioChannel(id: "c1", name: "Noor")
        #expect(StudioShareLinks.channel(channel, environment: local, language: .en)?.path() == "/en/channels/c1")
        let playlist = StudioPlaylist(id: "pl1", title: "Seerah")
        #expect(StudioShareLinks.playlist(playlist, environment: local, language: .ar)?.path() == "/ar/playlist/pl1")
    }

    @Test(
        arguments: [
            (true, false, "https://qa.alummahnow.link/l/pl1?lang=ar"),
            (false, true, "https://qa.alummahnow.link/l/pl1?lang=ar"),
            (false, false, nil),
        ] as [(Bool, Bool, String?)])
    func playlistWhilePublicOrUnlisted(isPublic: Bool, isUnlisted: Bool, expected: String?) {
        let playlist = StudioPlaylist(id: "pl1", title: "Seerah", isPublic: isPublic, isUnlisted: isUnlisted)
        #expect(StudioShareLinks.playlist(playlist, environment: qa, language: .ar)?.absoluteString == expected)
    }

    @Test func playlistDecodesUnlisted() throws {
        let decoded = try JSONDecoder().decode(
            StudioPlaylist.self, from: Data(#"{"id":"pl1","title":"x","isPublic":false,"isUnlisted":true}"#.utf8))
        #expect(decoded.isUnlisted)
        let legacy = try JSONDecoder().decode(StudioPlaylist.self, from: Data(#"{"id":"pl1"}"#.utf8))
        #expect(!legacy.isUnlisted)
        #expect(legacy.isPublic)
    }
}
