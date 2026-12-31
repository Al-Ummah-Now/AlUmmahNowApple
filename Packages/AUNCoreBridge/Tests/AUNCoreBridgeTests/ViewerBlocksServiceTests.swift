import Foundation
import Testing

@testable import AUNCoreBridge

@Suite struct ViewerBlocksServiceTests {
    private struct SignedIn: AuthSessionProviding {
        func accessToken() async throws -> String? { "tok_viewer" }
        func currentUserID() async throws -> String? { "user-1" }
    }

    private func service(
        _ log: ViewerActionsServiceTests.Log, status: Int = 200, _ body: String = "{}",
        auth: any AuthSessionProviding = SignedIn()
    ) -> NativeViewerBlocks {
        let session = StubURLProtocol.session { request in
            log.add(request)
            return (status, [:], Data(body.utf8))
        }
        return NativeViewerBlocks(baseURL: URL(string: "https://api.test")!, auth: auth, session: session)
    }

    @Test func readsTheListWithNames() async throws {
        let log = ViewerActionsServiceTests.Log()
        let body = """
            {"success":true,"max":500,"items":[
              {"kind":"channel","id":"c1","blockedAt":"2026-12-31T10:00:00Z","displayName":"Chan","avatarUrl":"https://x.test/a.jpg"},
              {"kind":"user","id":"u1","blockedAt":"2026-12-31T09:00:00Z"}]}
            """
        let list = try await service(log, body).blocks()
        #expect(list == [.init(kind: .channel, id: "c1", displayName: "Chan"), .init(kind: .user, id: "u1")])
        #expect(log.lines == ["GET /api/blocked-channels?details=true"])
        #expect(log.bearers == ["Bearer tok_viewer"])
    }

    @Test func sendsEachChange() async throws {
        let log = ViewerActionsServiceTests.Log()
        let blocks = service(log)
        try await blocks.block(.init(kind: .channel, id: "c1"))
        try await blocks.unblock(.init(kind: .user, id: "u1"))
        try await blocks.merge([])
        try await blocks.merge([.init(kind: .channel, id: "c1", displayName: "Chan"), .init(kind: .user, id: "u1")])
        #expect(
            log.lines == [
                "POST /api/blocked-channels", "DELETE /api/blocked-channels/user/u1", "POST /api/blocked-channels/merge",
            ])
        #expect(log.bodies[0] as? [String: String] == ["kind": "channel", "id": "c1"])
        #expect(
            log.bodies[2]?["items"] as? [[String: String]] == [["kind": "channel", "id": "c1"], ["kind": "user", "id": "u1"]])
    }

    @Test(arguments: [
        (400, "own_channel", ViewerBlockRefusal.ownChannel), (400, "self", .ownAccount), (409, "limit_reached", .limitReached),
        (404, "not_found", nil), (503, "index_unavailable", nil),
    ])
    func saysWhyABlockIsNotKept(_ status: Int, _ code: String, _ refusal: ViewerBlockRefusal?) async {
        let blocks = service(.init(), status: status, #"{"success":false,"error":"\#(code)"}"#)
        do {
            try await blocks.block(.init(kind: .channel, id: "c1"))
            Issue.record("The server refused it")
        } catch {
            #expect(ViewerBlockRefusal(error) == refusal)
        }
    }

    @Test func aGuestSendsNothing() async {
        let log = ViewerActionsServiceTests.Log()
        let blocks = service(log, auth: GuestAuthSession())
        await #expect(throws: CoreError.signInRequired) { try await blocks.block(.init(kind: .channel, id: "c1")) }
        #expect(log.lines.isEmpty)
    }
}
