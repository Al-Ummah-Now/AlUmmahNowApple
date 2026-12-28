import Foundation
import Testing

@testable import AUNCoreBridge

/// Channels credited on a video, as api-videos answers them (credits.spec.ts, collaborations-routes.spec.ts).
struct CollaborationsTests {
    private static let credited = #"""
        {"id":"v1","title":"T","channelId":"a","channelName":"Name a","madeForKids":true,"collaborators":[
          {"id":"c","name":"Name c","nameLocalized":{"en":"Name c","ar":"قناة c"},"handle":"c","isVerified":false,"subscriberCount":0},
          {"id":"b","name":"Name b","nameLocalized":{"en":"Name b","ar":"قناة b"},"handle":"b",
           "avatarUrl":"https://img.example/b.jpg","isVerified":true,"subscriberCount":7,"isSubscribed":true}]}
        """#

    private func video(_ json: String) throws -> Video { try JSONDecoder().decode(Video.self, from: Data(json.utf8)) }

    private func service(_ handler: @escaping StubURLProtocol.Handler) -> NativeStudioService {
        NativeStudioService(
            baseURL: URL(string: "https://api.example.test")!,
            accounts: FixtureAccountService(signedIn: [FixtureAccountService.creator]),
            session: StubURLProtocol.session(handler: handler))
    }

    private func answer(_ text: String, _ status: Int = 200) -> (Int, [String: String], Data) {
        (status, ["Content-Type": "application/json"], Data(text.utf8))
    }

    private func body(_ request: URLRequest) -> NSDictionary? {
        (try? JSONSerialization.jsonObject(with: StubURLProtocol.body(of: request))) as? NSDictionary
    }

    // MARK: Credits on a video

    @Test func readsTheChannelsInTheOwnersOrder() throws {
        let video = try video(Self.credited)
        #expect(video.collaborators.map(\.id) == ["c", "b"])
        #expect(video.collaborators.map(\.isSubscribed) == [nil, true])
        #expect(video.collaborators.map(\.subscriberCount) == [0, 7])
        #expect(video.collaborators[1].displayName(.ar) == "قناة b")
        #expect(video.madeForKids)
        #expect(video.channelID == "a")
    }

    /// The switch is off, the server is older, or one row is broken: the video reads as it always did.
    @Test(arguments: [
        #"{"id":"v1","title":"T"}"#, #"{"id":"v1","title":"T","collaborators":null}"#,
        #"{"id":"v1","title":"T","collaborators":[]}"#, #"{"id":"v1","title":"T","collaborators":"b"}"#,
        #"{"id":"v1","title":"T","collaborators":[{"name":"no id"}]}"#,
    ])
    func withoutCreditsNothingChanges(json: String) throws {
        let video = try video(json)
        #expect(video.title == "T")
        #expect(video.collaborators.isEmpty)
        #expect(!video.madeForKids)
    }

    @Test func aBrokenRowLeavesTheOthersAndAChannelIsNamedOnce() throws {
        let video = try video(
            #"{"id":"v1","collaborators":[{"id":"b","name":"B"},{"id":7},{"id":"b","name":"B"},{"id":"c","name":"C"}]}"#)
        #expect(video.collaborators.map(\.id) == ["b", "c"])
    }

    @Test func theSectionIsOneListNewestFirst() throws {
        let json = #"""
            {"id":"s","type":"collaborations","populatedContent":{
              "videos":[{"id":"new","title":"N","publishedAt":"2026-12-20T10:00:00.000Z","channelId":"b","channelName":"B"},
                        {"id":"old","title":"O","publishedAt":"2026-12-01T10:00:00.000Z"}],
              "streams":[{"id":"rec","title":"R","status":"ended","actualStartTime":"2026-12-10T09:00:00.000Z",
                          "actualEndTime":"2026-12-10T10:00:00.000Z"}]}}
            """#
        let section = try JSONDecoder().decode(ViewerChannelSection.self, from: Data(json.utf8))
        #expect(section.isCollaborations)
        #expect(section.collaborations.map(\.id) == ["video-new", "stream-rec", "video-old"])
    }

    // MARK: The owner's list

    private static let list = #"""
        {"success":true,"data":{"revision":"r8","limit":10,"collaborators":[
          {"id":"col_1","channel":{"id":"b","name":"B","nameLocalized":{"ar":"ب"},"handle":"b"},"state":"accepted","analytics":true},
          {"id":"col_2","channel":{"id":"c","name":"C"},"state":"waiting","analytics":false,"expiresAt":"2026-12-30T10:00:00.000Z",
           "link":"https://site.example/studio/collaborations/col_2"},
          {"id":"col_3","channel":{"id":"e","name":""},"state":"withdrawn","analytics":false,"endedAt":"2026-12-20T10:00:00.000Z"}],
          "refused":[{"channelId":"d","code":"cannot_invite"}]}}
        """#

    @Test func savesTheWholeListInOrder() async throws {
        let list = try await service { request in
            #expect(request.httpMethod == "PUT")
            #expect(request.url?.path() == "/api/videos/v1/collaborators")
            #expect(
                body(request)
                    == ["revision": "r7", "collaborators": [["channelId": "b", "analytics": true], ["channelId": "c"]]])
            return answer(Self.list)
        }.saveCollaborators(
            [.init(channelId: "b", analytics: true), .init(channelId: "c")], revision: "r7", of: .video("v1"), accountID: nil)
        #expect(list.revision == "r8")
        #expect(list.collaborators.map(\.state) == [.accepted, .waiting, .withdrawn])
        #expect(list.collaborators[1].link?.lastPathComponent == "col_2")
        #expect(list.collaborators[1].expiresAt != nil)
        #expect(list.refused == [.init(channelId: "d")])
    }

    @Test func aRecordingHasItsOwnRoute() async throws {
        _ = try await service { request in
            #expect(request.url?.path() == "/api/live-streams/s1/collaborators")
            return answer(Self.list)
        }.collaborators(of: .stream("s1"), accountID: nil)
    }

    /// Every refusal keeps its code, so the page can say what happened.
    @Test(arguments: [
        (409, "changed_elsewhere"), (409, "collaborator_limit"), (400, "own_channel"), (409, "invitation_closed"),
        (409, "accept_after_live"), (409, "item_not_ready"), (429, "rate_limited"), (404, "not_found"), (403, "forbidden"),
        (503, "service_unavailable"),
    ])
    func refusalsKeepTheirCode(status: Int, code: String) async {
        do {
            _ = try await service { _ in answer(#"{"success":false,"code":"\#(code)","error":"x"}"#, status) }
                .answerCollaboration("col_1", .accept, accountID: nil)
            Issue.record("answered")
        } catch {
            #expect((error as? CoreError)?.refusal?.code == code)
        }
    }

    @Test func aSwitchThatIsOffHidesTheFeature() async {
        await #expect(throws: CoreError.featureOff) {
            _ = try await service { _ in answer(#"{"success":false,"code":"feature_off"}"#, 404) }
                .collaborators(of: .video("v1"), accountID: nil)
        }
    }

    // MARK: The invited channel

    @Test func readsInvitationsAndAnswers() async throws {
        let row = #"""
            {"id":"col_1","state":"waiting","channel":{"id":"b","name":"B"},"ownerChannel":{"id":"a","name":"A"},
             "item":{"kind":"video","id":"v1","title":"T","titleLocalized":{"ar":"ع"},"thumbnailUrl":"https://img.example/t.jpg",
             "visibility":"private","isShort":false,"scheduledFor":"2026-12-31T10:00:00.000Z"},
             "analytics":true,"canAnswer":true,"invitedAt":"2026-12-20T10:00:00.000Z","expiresAt":"2027-01-03T10:00:00.000Z"}
            """#
        let page = try await service { request in
            #expect(request.url?.path() == "/api/channels/b/collaborations")
            #expect(request.url?.query() == "view=invitations&cursor=next")
            return answer(#"{"success":true,"data":{"items":[\#(row)],"cursor":null,"waiting":2}}"#)
        }.collaborations(.invitations, channelID: "b", cursor: "next", accountID: nil)
        #expect(page.waiting == 2)
        #expect(page.cursor == nil)
        #expect(page.items.first?.item?.displayTitle(.ar) == "ع")
        #expect(page.items.first?.item?.scheduledFor != nil)
        #expect(page.items.first?.item?.duration == nil)

        let declined = try await service { request in
            #expect(request.httpMethod == "POST")
            #expect(request.url?.path() == "/api/collaborations/col_1/decline")
            #expect(body(request) == ["refuseChannel": true])
            return answer(
                #"""
                {"success":true,"data":{"id":"col_1","state":"declined","channel":{"id":"b","name":"B"},
                "ownerChannel":{"id":"a","name":"A"},"analytics":false,"canAnswer":true}}
                """#)
        }.answerCollaboration("col_1", .decline(refuseChannel: true), accountID: nil)
        #expect(declined.state == .declined)
        #expect(declined.item == nil)
    }

    @Test func readsThePreviewAndItsCaptions() async throws {
        let preview = try await service { request in
            #expect(request.url?.path() == "/api/collaborations/col_1/preview")
            return answer(
                #"""
                {"success":true,"data":{"id":"v1","thumbnailUrl":"https://img.example/t.jpg","duration":61.5,"sources":[],
                "captions":[{"language":"ar","label":"Arabic","labelLocalized":{"ar":"العربية"},"isDefault":true,
                "url":"/api/collaborations/col_1/preview/captions/ar"}]}}
                """#)
        }.collaborationPreview(id: "col_1", accountID: nil)
        #expect(preview.playUrl == nil)
        #expect(preview.duration == 61.5)
        let caption = try #require(preview.captions.first)
        let text = try await service { request in
            #expect(request.url?.path() == "/api/collaborations/col_1/preview/captions/ar")
            #expect(request.value(forHTTPHeaderField: "Authorization") != nil)
            return (200, ["Content-Type": "text/vtt"], Data("WEBVTT\n".utf8))
        }.collaborationCaption(caption, accountID: nil)
        #expect(text.hasPrefix("WEBVTT"))
    }

    @Test func savesOnlyTheSettingsThatChanged() async throws {
        let settings = try await service { request in
            #expect(request.httpMethod == "PUT")
            #expect(request.url?.path() == "/api/channels/b/collaboration-settings")
            #expect(body(request) == ["whoCanInvite": "subscribed", "allowChannels": ["x"]])
            return answer(
                #"""
                {"success":true,"data":{"showInTabs":true,"whoCanInvite":"subscribed","refusedChannels":[{"id":"y","name":"Y"}],
                "refusedCursor":"more"}}
                """#)
        }.saveCollaborationSettings(
            .init(whoCanInvite: .subscribed, allowChannels: ["x"]), channelID: "b", accountID: nil)
        #expect(settings.whoCanInvite == .subscribed)
        #expect(settings.refusedChannels.map(\.id) == ["y"])
        #expect(settings.refusedCursor == "more")
    }

    /// Queues saved by a version without collaborators still open.
    @Test func anUploadKeepsItsChannelsAndAnOlderOneOpens() throws {
        var settings = UploadSettings()
        settings.collaborators = [.init(channel: .init(id: "b", name: "B", handle: "b"), analytics: true)]
        let data = try JSONEncoder().encode(settings)
        #expect(try JSONDecoder().decode(UploadSettings.self, from: data) == settings)
        var older = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        older["collaborators"] = nil
        let opened = try JSONDecoder().decode(UploadSettings.self, from: JSONSerialization.data(withJSONObject: older))
        #expect(opened.collaborators.isEmpty)
    }

    // MARK: The notices' switch

    private struct Signed: AuthSessionProviding {
        func accessToken() async throws -> String? { "token" }
    }

    private func notices(_ result: String) -> NativeNotificationsService {
        NativeNotificationsService(
            baseURL: URL(string: "https://api.example.test")!, auth: Signed(),
            session: StubURLProtocol.session { _ in self.answer(#"{"success":true,"result":\#(result)}"#) })
    }

    /// The switch is shown when the server lists the category, not from a list of ours.
    @Test func theSwitchFollowsTheServersCategories() async throws {
        #expect(
            try await notices(#"{"settings":{"collaborations":false},"categories":["collaborations"]}"#).collaborationNotices()
                == false)
        #expect(try await notices(#"{"settings":{},"categories":["collaborations"]}"#).collaborationNotices() == true)
        #expect(
            try await notices(#"{"settings":{"collaborations":true},"categories":["comments"]}"#).collaborationNotices() == nil)
        #expect(try await notices(#"{"settings":{}}"#).collaborationNotices() == nil)
    }
}
