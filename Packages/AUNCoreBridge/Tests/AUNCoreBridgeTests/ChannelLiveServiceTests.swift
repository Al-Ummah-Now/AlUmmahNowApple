import Foundation
import Testing

@testable import AUNCoreBridge

/// What a channel's page reads about live, in the shape the server answers.
struct ChannelLiveServiceTests {
    private let base = URL(string: "https://api.test")!
    private typealias Log = ViewerActionsServiceTests.Log

    private struct SignedIn: AuthSessionProviding {
        func accessToken() async throws -> String? { "tok_viewer" }
        func currentUserID() async throws -> String? { "user-1" }
    }

    /// Two rows of `GET /api/live-streams`, every field of the schema, with the extras the store passes through.
    private static let ended = #"""
        {"success":true,"result":{"cursor":"next-page","limit":20,"data":[
        {"id":"s1","title":"Lesson","description":"","userId":"u1","channelId":"c1",
        "dateCreated":"2026-12-01T17:00:00.000Z","dateModified":"2026-12-01T19:00:00.000Z",
        "scheduledStartTime":"2026-12-01T18:00:00.000Z","actualStartTime":"2026-12-01T18:01:00.000Z",
        "actualEndTime":"2026-12-01T19:00:00.000Z","status":"ended","isPrivate":false,"allowChat":true,
        "currentViewers":0,"peakViewers":12,"tags":[],"thumbnailUrl":"","views":40,"likesCount":1,"dislikesCount":0,
        "commentsCount":0,"duration":3540,"kind":"live","eventType":null,"reminderCount":0,
        "vodUrl":"https://media.test/s1.m3u8"},
        {"id":"s2","title":"No recording","userId":"u1","channelId":"c1","dateCreated":"2026-12-01T17:00:00.000Z",
        "dateModified":"2026-12-01T19:00:00.000Z","status":"ended","isPrivate":false,"allowChat":true,
        "currentViewers":0,"peakViewers":0,"tags":[],"views":0,"likesCount":0,"dislikesCount":0,"commentsCount":0,
        "kind":"live","eventType":null,"reminderCount":0,"vodUrl":null}]}}
        """#

    @Test func aChannelsStreamsAreAskedForByChannelAndStatusAsTheViewer() async throws {
        let log = Log()
        let session = StubURLProtocol.session { request in
            log.add(request)
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer tok_viewer")
            #expect(request.url?.path() == "/api/live-streams")
            let query = request.url?.query() ?? ""
            #expect(query.contains("channelId=c1") && query.contains("status=ended"))
            return (200, [:], Data(Self.ended.utf8))
        }
        let page = try await NativeLiveService(baseURL: base, session: session, auth: SignedIn())
            .channelStreams(channelID: "c1", status: .ended, cursor: nil)
        #expect(page.next == "next-page")
        #expect(page.streams.map(\.id) == ["s1", "s2"])
        #expect(page.streams.map(\.hasRecording) == [true, false])
        #expect(page.streams[0].endedAt != nil)
        #expect(page.streams[0].thumbnailURL == nil)
        #expect(log.lines.count == 1)
    }

    @Test func sectionsKeepTheirLiveStreamsAndPosts() async throws {
        let body = #"""
            {"success":true,"result":{"channelId":"c1","sections":[
            {"id":"a","type":"live_streams","title":null,"liveFilter":"live_and_upcoming","isEmpty":false,"populatedContent":{"streams":[
            {"id":"s1","title":"On air","channelId":"c1","channelName":"Noor","thumbnailUrl":"https://media.test/1.jpg","status":"live",
            "currentViewers":7,"actualStartTime":"2026-12-01T18:01:00.000Z"},
            {"id":"s2","title":"Soon","channelId":"c1","channelName":"Noor","status":"scheduled","scheduledStartTime":"2026-12-02T18:00:00.000Z"},
            {"id":"bad","title":"?","status":"paused"}]}},
            {"id":"b","type":"live_streams","title":null,"liveFilter":"past","isEmpty":false,"populatedContent":{"streams":[]}},
            {"id":"c","type":"community_posts","title":null,"isEmpty":false,"populatedContent":{"posts":[
            {"id":"p1","channelId":"c1","type":"text","content":"Salam","image":{"url":"","width":1,"height":1},
            "likes":2,"comments":3,"pinned":true,"createdAt":"2026-12-01T18:01:00.000Z"},
            {"id":"p2","channelId":"c1","type":"poll","poll":{"question":"Which day?","optionsCount":2},
            "likes":0,"comments":0,"pinned":false,"createdAt":"2026-12-01T18:01:00.000Z"}]}},
            {"id":"d","type":"shorts","title":null,"sort":"popular","isEmpty":false,"populatedContent":{"videos":[]}}]}}
            """#
        let session = StubURLProtocol.session { request in
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer tok_viewer")
            return (200, [:], Data(body.utf8))
        }
        let sections = try await NativeCatalogService(baseURL: base, session: session, auth: SignedIn())
            .channelSections(id: "c1")
        #expect(sections.map(\.titleKey) == ["live_streams", "live_streams_past", "community_posts", "shorts_popular"])
        let streams = try #require(sections[0].populatedContent?.streams)
        #expect(streams.map(\.id) == ["s1", "s2"])
        #expect(streams[0].viewers == 7 && streams[1].scheduledStart != nil)
        let posts = try #require(sections[2].populatedContent?.posts)
        #expect(posts.map(\.text) == ["Salam", "Which day?"])
        #expect(posts[0].picture == nil && posts[0].comments == 3 && posts[0].pinned == true)
    }

    /// `GET /api/community/posts/:id` answers at the top level, without a wrapper, and with this 404 for any post the
    /// viewer may not open.
    @Test func aPostsChannelIsFoundAsTheViewer() async throws {
        let log = Log()
        let session = StubURLProtocol.session { request in
            log.add(request)
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer tok_viewer")
            return request.url?.lastPathComponent == "p1"
                ? (200, [:], Data(#"{"id":"p1","channelId":"c1"}"#.utf8)) : (404, [:], Data(#"{"error":"Post not found"}"#.utf8))
        }
        let service = NativeCommunityService(baseURL: base, auth: SignedIn(), session: session)
        #expect(try await service.channelID(ofPost: "p1") == "c1")
        await #expect(throws: CoreError.notFound) { try await service.channelID(ofPost: "p2") }
        await #expect(throws: CoreError.notFound) { try await service.channelID(ofPost: "a/b") }
        #expect(log.lines == ["GET /api/community/posts/p1", "GET /api/community/posts/p2"])
    }

    @Test func onePostIsReadFromItsChannel() async throws {
        let log = Log()
        let session = StubURLProtocol.session { request in
            log.add(request)
            return (
                200, [:],
                Data(
                    #"""
                    {"id":"p1","channelId":"c1","type":"text","content":"Salam",
                    "likes":1,"dislikes":0,"comments":0,"pinned":false,"createdAt":"2026-12-01T18:01:00.000Z"}
                    """#
                    .utf8)
            )
        }
        let post = try await NativeCommunityService(baseURL: base, auth: SignedIn(), session: session)
            .post(channelID: "c1", id: "p1")
        #expect(post.id == "p1" && post.content == "Salam")
        #expect(log.lines == ["GET /api/community/channels/c1/posts/p1"])
    }
}
