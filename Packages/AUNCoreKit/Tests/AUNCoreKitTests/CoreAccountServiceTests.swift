import AUNCoreBridge
import AunCore
import Foundation
import Testing

@testable import AUNCoreKit

final class MemoryStorage: SecureStorage, @unchecked Sendable {
    private var values: [String: Data] = [:]
    private let lock = NSLock()

    func get(key: String) throws -> Data? { lock.withLock { values[key] } }
    func set(key: String, value: Data) throws { lock.withLock { values[key] = value } }
    func delete(key: String) throws { _ = lock.withLock { values.removeValue(forKey: key) } }
    func list(prefix: String) throws -> [String] { lock.withLock { values.keys.filter { $0.hasPrefix(prefix) }.sorted() } }
}

struct CoreAccountServiceTests {
    private func service() throws -> CoreAccountService {
        try CoreAccountService(
            environment: .qa, clientID: "studio-client", storage: MemoryStorage())
    }

    private func query(_ url: URL) -> [String: String] {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { $1 })
    }

    @Test func signInUsesPKCEAndTheStudioRedirect() async throws {
        let request = try await service().beginSignIn(.standard)
        #expect(request.url.absoluteString.hasPrefix("https://auth.qa.alummahnow.net/authorize?"))
        #expect(request.callbackScheme == "alummahnow-studio")
        let items = query(request.url)
        #expect(items["client_id"] == "studio-client")
        #expect(items["redirect_uri"] == "alummahnow-studio://auth/callback")
        #expect(items["code_challenge_method"] == "S256")
        #expect(items["code_challenge"]?.isEmpty == false)
        #expect(items["state"]?.isEmpty == false)
        #expect(items["scope"]?.contains("offline_access") == true)
        #expect(items["prompt"] == nil)
    }

    @Test func theAdminAppUsesItsOwnSchemeAndStepUpAsksForARecentSignIn() async throws {
        let admin = try CoreAccountService(
            environment: .qa, clientID: "admin-client", storage: MemoryStorage(),
            callbackScheme: "alummahnow-admin")
        let standard = try await admin.beginSignIn(.standard)
        #expect(standard.callbackScheme == "alummahnow-admin")
        #expect(query(standard.url)["redirect_uri"] == "alummahnow-admin://auth/callback")
        #expect(query(standard.url)["max_age"] == nil)
        let stepUp = try await admin.beginSignIn(.stepUp(maxAge: 900))
        #expect(query(stepUp.url)["prompt"] == "login")
        #expect(query(stepUp.url)["max_age"] == "900")
        #expect(query(stepUp.url)["code_challenge_method"] == "S256")
    }

    @Test func addAccountUsesTheSameFreshSignIn() async throws {
        let service = try service()
        let first = try await service.beginSignIn(.addAccount)
        let second = try await service.beginSignIn(.addAccount)
        #expect(query(first.url)["state"] != query(second.url)["state"])
        #expect(query(first.url)["code_challenge"] != query(second.url)["code_challenge"])
    }

    /// Passkey sign-in reuses this PKCE sign-in: the code from /native/passkey/verify goes back as the redirect.
    @Test func passkeySignInReadsThePKCEValuesAndBuildsTheRegisteredRedirect() async throws {
        let request = try await service().beginSignIn(.standard)
        let pkce = try #require(request.pkce)
        #expect(pkce.issuer.absoluteString == "https://auth.qa.alummahnow.net")
        #expect(pkce.clientID == "studio-client")
        #expect(pkce.codeChallenge == query(request.url)["code_challenge"])
        #expect(pkce.redirectURI == CoreAccountService.redirectURI)
        let redirect = try #require(pkce.redirect(code: "c1"))
        #expect(redirect.absoluteString == "\(CoreAccountService.redirectURI)?code=c1&state=\(pkce.state)")
    }

    @Test func aRedirectWithAnotherStateIsRefused() async throws {
        let service = try service()
        _ = try await service.beginSignIn(.standard)
        await #expect(throws: CoreError.self) {
            try await service.completeSignIn(redirect: URL(string: "alummahnow-studio://auth/callback?code=x&state=forged")!)
        }
        #expect(try await service.accounts().isEmpty)
    }

    @Test func noAccountMeansNoToken() async throws {
        let service = try service()
        #expect(try await service.activeAccount() == nil)
        #expect(try await service.accessToken() == nil)
    }

    @Test func scopedTokensUseTheStoredAccountKey() async throws {
        let storage = MemoryStorage()
        let service: any AccountServicing = try CoreAccountService(
            environment: .qa, clientID: "studio-client", storage: storage)
        // Old accounts use the OpenAuth properties ID. OIDC sign-ins can use the ID token's subject.
        for key in ["old-account", "user:subject"] {
            let record = """
                {"info":{"user_id":"\(key)","added_at_ms":0,"last_used_at_ms":0},
                 "tokens":{"access_token":"fixture-token-for-\(key)"}}
                """
            try storage.set(key: "aun/auth/account/\(key)", value: Data(record.utf8))
        }
        _ = try await service.switchAccount(to: "old-account")
        #expect(try await service.accessToken(for: nil) == "fixture-token-for-old-account")
        #expect(try await service.accessToken(for: "old-account") == "fixture-token-for-old-account")
        await #expect(throws: CoreError.cancelled) { _ = try await service.accessToken(for: "user:subject") }
        _ = try await service.switchAccount(to: "user:subject")
        #expect(try await service.accessToken(for: "user:subject") == "fixture-token-for-user:subject")
    }

    /// Two brands in one Keychain service: neither sees the other's account.
    @Test func anotherBrandHasItsOwnAccounts() async throws {
        let storage = MemoryStorage()
        try storage.set(
            key: "aun/auth/account/u1",
            value: Data(
                #"{"info":{"user_id":"u1","added_at_ms":0,"last_used_at_ms":0},"tokens":{"access_token":"t"}}"#.utf8))
        var other = AppEnvironment.qa
        other.brand.id = "other"
        let mine = try CoreAccountService(environment: .qa, clientID: "c", storage: storage)
        let theirs = try CoreAccountService(environment: other, clientID: "c", storage: storage)
        #expect(try await mine.accounts().map(\.id) == ["u1"])
        #expect(try await theirs.accounts().isEmpty)
    }

    @Test func errorsMapOntoTheBridge() {
        #expect(CoreError(AunError.Unauthorized(code: nil, detail: "x")) == .signInRequired)
        #expect(CoreError(AunError.Forbidden(code: nil, detail: "x")) == .forbidden)
        #expect(CoreError(AunError.Http(status: 503, code: nil, detail: "x")) == .http(status: 503))
        #expect(CoreError(AunError.Offline) == .offline)
        #expect(CoreError(AunError.Cancelled) == .cancelled)
    }

    @Test func environmentCarriesTheStudioClient() {
        let environment = AppEnvironment.fromInfoDictionary([
            "AUNAPIBaseURL": "https://videos.api.qa.alummahnow.net", "AUNEnvironment": "qa",
            "AUNAuthIssuer": "https://auth.qa.alummahnow.net", "AUNOAuthClientID": "abc",
        ])
        #expect(environment.oauthClientID == "abc")
        #expect(environment.authIssuer.host() == "auth.qa.alummahnow.net")
        let viewer = AppEnvironment.fromInfoDictionary([
            "AUNAPIBaseURL": "https://videos.api.qa.alummahnow.net", "AUNEnvironment": "qa",
            "AUNAuthIssuer": "http://auth.qa.alummahnow.net", "AUNOAuthClientID": "",
        ])
        #expect(viewer.oauthClientID == nil)
        #expect(viewer.authIssuer == AppEnvironment.qaAuthIssuer)
    }
}
