import Foundation
import Testing

@testable import AUNCoreBridge

/// Answers as the server really sends them, with the row or the blank that used to take the whole screen with it.
struct ServerRowsTests {
    private static let base = URL(string: "https://api.example.test")!

    private struct SignedIn: AuthSessionProviding {
        func currentUserID() async throws -> String? { "u1" }
        func accessToken() async throws -> String? { "token" }
    }

    private func catalog(_ body: String) -> NativeCatalogService {
        NativeCatalogService(baseURL: Self.base, session: session(body))
    }

    private func studio(_ body: String) -> NativeStudioService {
        NativeStudioService(
            baseURL: Self.base, accounts: FixtureAccountService(signedIn: [FixtureAccountService.creator]),
            session: session(body))
    }

    private func session(_ body: String) -> URLSession {
        StubURLProtocol.session { _ in (200, ["Content-Type": "application/json"], Data(body.utf8)) }
    }

    // MARK: Blank picture addresses (stored as "" and sent as they are)

    @Test func exploreShowsAVideoWithABlankPicture() async throws {
        let page = try await catalog(
            #"""
            {"categories":[{"value":"quran","label":{"en":"Quran","ar":"قرآن"},"count":2}],
            "newChannels":[{"id":"c1","name":"Noor","avatarUrl":""}],
            "seasonal":[{"id":"r1","title":{"en":"Ramadan","ar":"رمضان"},"videos":[
            {"id":"v1","title":"One","thumbnailUrl":""},{"id":"v2","title":"Two","thumbnailUrl":"https://cdn.example.test/2.jpg"}]}]}
            """#
        ).explore(language: nil)
        #expect(page.seasonal.first?.videos.map(\.id) == ["v1", "v2"])
        #expect(page.seasonal.first?.videos.map { $0.thumbnailUrl != nil } == [false, true])
    }

    @Test func searchShowsAChannelWithABlankPicture() async throws {
        let page = try await catalog(
            #"""
            {"results":[{"type":"channel","id":"c1","score":1,"channel":{"name":"Noor","handle":"noor","avatarUrl":""}},
            {"type":"video","id":"v1","score":1,"video":{"title":"One","thumbnailUrl":"","views":3}}],"nextCursor":null}
            """#
        ).search(ViewerSearchQuery(text: "noor"))
        #expect(page.results.map(\.id) == ["c1", "v1"])
    }

    @Test func aChannelWithoutPicturesOpens() async throws {
        let service = catalog(#"{"id":"c1","userId":"u1","name":"Noor","avatarUrl":"","coverUrl":"","subscribersCount":4}"#)
        let profile = try await service.channelProfile(id: "c1")
        #expect(profile.name == "Noor")
        #expect(profile.avatarUrl == nil && profile.coverUrl == nil)
    }

    @Test func commentsShowAnAuthorWithABlankPicture() async throws {
        let page = try await catalog(
            #"""
            {"success":true,"result":{"comments":[{"id":"m1","text":"Salam","author":{"displayName":"Amina","avatarUrl":""}}],
            "nextCursor":null}}
            """#
        ).videoComments(id: "v1", cursor: nil)
        #expect(page.comments.map(\.text) == ["Salam"])
    }

    // MARK: One row this version cannot read

    @Test func aRowThatCannotBeReadLeavesTheOthers() async throws {
        let page = try await catalog(#"{"data":[{"id":"v1","title":"One"},{"title":"No id"},{"id":"v3","title":"Three"}]}"#)
            .channelPage(id: "c1", shelf: .videos, cursor: nil)
        #expect(page.data.map(\.id) == ["v1", "v3"])
    }

    @Test func aRoleThisVersionDoesNotKnowLeavesTheTeam() async throws {
        let team = try await studio(
            #"""
            {"success":true,"data":{"members":[{"userId":"u1","role":"owner","isYou":true},
            {"userId":"u2","role":"analyst","isYou":false}],"invites":[],"maxMembers":50}}
            """#
        ).team(channelID: "c1", accountID: nil)
        #expect(team.members.map(\.role) == [.owner])
    }

    @Test func studioContentKeepsItsOtherVideos() async throws {
        let page = try await studio(
            #"{"success":true,"result":{"items":[{"title":"No id"},{"id":"v2","title":"Two"}],"cursor":""}}"#
        ).content(channelID: "c1", query: ContentQuery(), cursor: nil)
        #expect(page.items.map(\.id) == ["v2"])
    }

    @Test func anUnreadableNotificationLeavesTheOthers() async throws {
        func row(_ id: String, _ createdAt: String) -> String {
            #"{"id":"\#(id)","category":"system","notificationType":"system","notificationKey":"newSubscriber","params":{},"#
                + #""actionUrl":null,"isRead":false,"createdAt":\#(createdAt)}"#
        }
        let rows = [row("n1", #""2026-12-27T06:30:00.250Z""#), row("n2", "null")].joined(separator: ",")
        let service = NativeNotificationsService(
            baseURL: Self.base, auth: SignedIn(), session: session(#"{"result":{"items":[\#(rows)]}}"#))
        #expect(try await service.list().0.map(\.id) == ["n1"])
    }

    /// An empty screen would hide it that the app and the server no longer agree.
    @Test func aListInWhichNothingCanBeReadIsAnError() async {
        await #expect(throws: (any Error).self) {
            _ = try await catalog(#"{"data":[{"videoId":"v1"},{"videoId":"v2"}]}"#)
                .channelPage(id: "c1", shelf: .videos, cursor: nil)
        }
    }

    // MARK: Chapters and captions

    @Test func aVideoWithoutChaptersHasNone() async throws {
        #expect(try await catalog(#"{"success":true,"chapters":null}"#).chapters(videoID: "v1").isEmpty)
    }

    @Test func savingADraftKeepsWhichTranslatedLinesNeedReview() throws {
        let sent = #"{"id":"1","startMs":0,"endMs":900,"segments":[],"translationNeedsReview":true}"#
        var cue = try JSONDecoder().decode(CaptionCue.self, from: Data(sent.utf8))
        cue.endMs = 1000
        let kept = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(cue)) as? [String: Any])
        #expect(kept["translationNeedsReview"] as? Bool == true)

        cue.segments = [.speech("Corrected")]
        let corrected = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(cue)) as? [String: Any])
        // The server takes `true` or no key at all, not null.
        #expect(!corrected.keys.contains("translationNeedsReview"))
    }
}
