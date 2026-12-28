import AUNDesign
import Foundation
import Testing

@testable import AUNCoreBridge
@testable import AUNFeatures

/// Channels credited on a video: the words, and one subscription each.
@MainActor
struct ChannelCreditTests {
    private static let collaborators = [
        VideoCollaborator(id: "b", name: "Bee", nameLocalized: LocalizedText(ar: "نحلة")),
        VideoCollaborator(id: "c", name: "Sea"), VideoCollaborator(id: "d", name: "Dee"),
    ]

    private func video(_ others: Int, kids: Bool = false) -> Video {
        var video = Video(id: "v1", title: "T", channelID: "a", channelName: "Ay")
        video.collaborators = Array(Self.collaborators.prefix(others))
        video.madeForKids = kids
        return video
    }

    /// With the switch off no video names anyone, and every place shows its one channel as before.
    @Test func withoutCollaboratorsThereIsNoCredit() {
        #expect(video(0).credits(.en).isEmpty)
        #expect(video(0).creditLine(.en) == "Ay")
        var nameless = video(2)
        nameless.channelName = nil
        #expect(nameless.credits(.en).isEmpty)
    }

    @Test func theOwnerComesFirstAndOnlyOnce() {
        var video = video(2)
        video.collaborators.append(VideoCollaborator(id: "a", name: "Ay"))
        #expect(video.credits(.en).map(\.id) == ["a", "b", "c"])
    }

    @Test func theWordsInBothLanguages() {
        func plain(_ text: String) -> String {
            String(
                String.UnicodeScalarView(
                    text.unicodeScalars.filter { !(0x2066...0x2069).contains($0.value) && $0.value != 0x200F }))
        }
        let (en, ar) = (L10n(.en), L10n(.ar))
        #expect(plain(CreditText.line(["Ay"], en)) == "Ay")
        #expect(plain(CreditText.line(["Ay", "Bee"], en)) == "Ay and Bee")
        #expect(plain(CreditText.line(["Ay", "Bee", "Sea"], en)) == "Ay and 2 more")
        #expect(plain(CreditText.line(["نور", "نحلة"], ar)) == "نور ونحلة")
        #expect(plain(CreditText.line(["نور", "Bee"], ar)) == "نور و Bee")
        #expect(plain(CreditText.line(["نور", "ب", "ج"], ar)) == "نور وقناتان أخريان")
        #expect(plain(CreditText.more(1, ar)) == "وقناة أخرى")
        #expect(plain(CreditText.more(3, ar)) == "و٣ قنوات أخرى")
        #expect(CreditText.more(1, en) == "and 1 more")
    }

    // MARK: The list

    private func model(_ service: SubscriptionsStub, others: Int = 2, kids: Bool = false) -> CreditedChannelsModel {
        let video = video(others, kids: kids)
        return CreditedChannelsModel(channels: video.credits(.en), item: .video("v1"), namesOnly: kids, service: service)
    }

    @Test func followingAllMeansEveryChannelButTheViewersOwn() async {
        let service = SubscriptionsStub(["b"])
        let model = model(service)
        #expect(!model.followsAll { _ in false })
        await model.load()
        #expect(model.channels.map(\.isSubscribed) == [false, true, false])
        #expect(!model.followsAll { _ in false })
        await model.toggle("c", signIn: nil)
        #expect(!model.followsAll { _ in false })
        #expect(model.followsAll { $0.id == "a" })
        await model.toggle("a", signIn: nil)
        #expect(model.followsAll { _ in false })
        await model.toggle("b", signIn: nil)
        #expect(await service.followed == ["a", "c"])
        #expect(!model.followsAll { _ in false })
    }

    /// One press is one channel, and the list shows the server's answer.
    @Test func subscribesToOneChannelOnly() async {
        let service = SubscriptionsStub([])
        let model = model(service, others: 3)
        await model.load()
        await model.toggle("c", signIn: nil)
        #expect(await service.changes == ["c"])
        #expect(model.channels.first { $0.id == "c" }?.subscribers == 11)
        #expect(model.failure == nil)
    }

    @Test func aGuestIsAskedToSignInAndAFailureIsSaid() async {
        let guest = model(SubscriptionsStub([], error: .signInRequired))
        var asked = 0
        await guest.toggle("b") { asked += 1 }
        #expect(asked == 1)
        #expect(guest.failure == nil)
        await guest.toggle("b", signIn: nil)
        #expect(guest.failure == .signIn)
        let failing = model(SubscriptionsStub([], error: .http(status: 500)))
        await failing.toggle("b", signIn: nil)
        #expect(failing.failure == .failed)
        #expect(failing.busy.isEmpty)
    }

    /// Made for kids: names and pictures, nothing to press and nothing asked of the server.
    @Test func aVideoForKidsOnlyNamesTheChannels() async {
        let service = SubscriptionsStub([])
        let model = model(service, kids: true)
        await model.load()
        await model.toggle("b", signIn: nil)
        #expect(await service.changes.isEmpty)
        #expect(model.channels.allSatisfy { $0.isSubscribed == nil })
        #expect(model.namesOnly)
    }
}

/// Subscriptions in memory, answering as the server does.
private actor SubscriptionsStub: ViewerCollectionsServing {
    private(set) var followed: Set<String>
    private(set) var changes: [String] = []
    private let error: CoreError?
    private let base = FixtureCatalogService()

    init(_ followed: Set<String>, error: CoreError? = nil) { (self.followed, self.error) = (followed, error) }

    private func state(_ id: String) -> ViewerChannelSubscription {
        .init(isSubscribed: followed.contains(id), subscriberCount: followed.contains(id) ? 11 : 10)
    }
    func channelSubscription(id: String) async throws -> ViewerChannelSubscription { state(id) }
    func setChannelSubscription(id: String, subscribed: Bool) async throws -> ViewerChannelSubscription {
        if let error { throw error }
        changes.append(id)
        if subscribed { followed.insert(id) } else { followed.remove(id) }
        return state(id)
    }
    func collaborators(of item: CreditedItem) async throws -> [VideoCollaborator] {
        ["b", "c", "d"].map {
            VideoCollaborator(id: $0, name: $0, subscriberCount: 10, isSubscribed: followed.contains($0))
        }
    }

    func channelPage(id: String, shelf: ViewerChannelShelf, cursor: String?) async throws -> ViewerChannelPage {
        try await base.channelPage(id: id, shelf: shelf, cursor: cursor)
    }
    func ownsChannel(profile: ViewerChannelProfile) async throws -> Bool { false }
    func channelProfile(id: String) async throws -> ViewerChannelProfile { try await base.channelProfile(id: id) }
    func viewerPlaylist(id: String) async throws -> ViewerPlaylistDetails { try await base.viewerPlaylist(id: id) }
    func channelSections(id: String) async throws -> [ViewerChannelSection] { [] }
    func homeRails(limit: Int) async throws -> [HomeRail] { [] }
    func video(id: String) async throws -> Video { try await base.video(id: id) }
    func subtitles(videoID: String) async throws -> [SubtitleTrack] { [] }
    func chapters(videoID: String) async throws -> [Chapter] { [] }
    func subtitleText(url: URL) async throws -> String { "" }
    func search(_ query: ViewerSearchQuery) async throws -> ViewerSearchPage { try await base.search(query) }
    func suggestions(for text: String) async throws -> [ViewerSuggestion] { [] }
}
