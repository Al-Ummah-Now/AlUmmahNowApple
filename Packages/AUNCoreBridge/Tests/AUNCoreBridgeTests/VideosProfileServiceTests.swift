import Foundation
import Testing

@testable import AUNCoreBridge

@Suite struct VideosProfileServiceTests {
    private let environment = AppEnvironment(name: "qa", apiBaseURL: URL(string: "https://videos.api.qa.alummahnow.net")!)
    private let account = StudioAccount(id: "user:91e8be178a0d41c6", displayName: "QA Viewer")

    private func makeService(handler: @escaping StubURLProtocol.Handler) -> NativeVideosProfileService {
        NativeVideosProfileService(
            environment: environment,
            accounts: FixtureAccountService(signedIn: [account]),
            session: StubURLProtocol.session(handler: handler)
        )
    }

    @Test func statusReturnsExistsOn200WithBearerToken() async {
        let service = makeService { request in
            #expect(request.httpMethod == "GET")
            #expect(request.url?.path() == "/api/profile")
            #expect(request.value(forHTTPHeaderField: "Authorization")?.hasPrefix("Bearer ") == true)
            return (200, [:], Data(#"{"success":true,"result":{"profile":{"id":"usr_123"}}}"#.utf8))
        }
        let status = await service.status(accountID: account.id)
        #expect(status == .exists)
    }

    @Test func statusReturnsMissingOn404() async {
        let service = makeService { request in
            #expect(request.httpMethod == "GET")
            #expect(request.url?.path() == "/api/profile")
            return (404, [:], Data(#"{"success":false,"error":"Profile not found"}"#.utf8))
        }
        let status = await service.status(accountID: account.id)
        #expect(status == .missing)
    }

    @Test func statusReturnsUnavailableOn404FeatureOff() async {
        let service = makeService { _ in
            (404, [:], Data(#"{"success":false,"code":"feature_off"}"#.utf8))
        }
        let status = await service.status(accountID: account.id)
        #expect(status == .unavailable)
    }

    @Test func statusReturnsRefusedOn403VideosBanned() async {
        let service = makeService { _ in
            (403, [:], Data(#"{"success":false,"code":"videos_banned","error":"Banned"}"#.utf8))
        }
        let status = await service.status(accountID: account.id)
        #expect(status == .refused(Refusal(code: Refusal.banned)))
    }

    @Test func statusReturnsRefusedOn403PendingDeletion() async {
        let service = makeService { _ in
            (403, [:], Data(#"{"success":false,"code":"videos_account_pending_deletion","error":"Pending"}"#.utf8))
        }
        let status = await service.status(accountID: account.id)
        #expect(status == .refused(Refusal(code: Refusal.accountPendingDeletion)))
    }

    @Test(arguments: [401, 403, 500, 503]) func statusFailsSafeOnAuthForbiddenAndServerErrors(_ code: Int) async {
        let service = makeService { _ in
            (code, [:], Data(#"{"success":false,"error":"failure"}"#.utf8))
        }
        let status = await service.status(accountID: account.id)
        #expect(status == .unavailable)
    }

    @Test func statusFailsSafeOnNetworkError() async {
        let service = makeService { _ in
            throw URLError(.notConnectedToInternet)
        }
        let status = await service.status(accountID: account.id)
        #expect(status == .unavailable)
    }

    @Test func createPostsDisplayNameAndTimezoneWithBearerToken() async throws {
        let captured = TestBox<[String: String]?>(nil)
        let service = makeService { request in
            #expect(request.httpMethod == "POST")
            #expect(request.url?.path() == "/api/profiles")
            #expect(request.value(forHTTPHeaderField: "Authorization")?.hasPrefix("Bearer ") == true)
            #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
            let data = StubURLProtocol.body(of: request)
            let decoded = try JSONDecoder().decode([String: String].self, from: data)
            captured.withLock { $0 = decoded }
            return (200, [:], Data(#"{"success":true,"result":{"profile":{"id":"usr_123","displayName":"Maryam"}}}"#.utf8))
        }

        try await service.create(accountID: account.id, displayName: "  Maryam  ", timezone: "America/New_York")
        #expect(captured.value == ["displayName": "Maryam", "timezone": "America/New_York"])
    }

    @Test func createRejectsEmptyDisplayNameWithoutCallingNetwork() async {
        let called = TestBox(false)
        let service = makeService { _ in
            called.withLock { $0 = true }
            return (200, [:], Data())
        }

        await #expect(throws: CoreError.invalid("displayName")) {
            try await service.create(accountID: account.id, displayName: "   \n\t ", timezone: "UTC")
        }
        #expect(!called.value)
    }
}

private final class TestBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: Value

    init(_ initial: Value) { storage = initial }

    var value: Value { lock.withLock { storage } }

    func withLock(_ body: (inout Value) -> Void) {
        lock.withLock { body(&storage) }
    }
}
