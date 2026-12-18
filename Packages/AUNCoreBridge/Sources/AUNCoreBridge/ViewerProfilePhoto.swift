import Foundation

/// Reads the signed-in profile used by the web profile editor.
public struct ViewerProfilePhoto: Sendable {
    private let client: StudioHTTPClient
    private let webBaseURL: URL

    public init(environment: AppEnvironment, accounts: any AccountServicing, session: URLSession = .shared) {
        client = StudioHTTPClient(baseURL: environment.apiBaseURL, accounts: accounts, session: session, proofs: nil)
        webBaseURL = environment.webBaseURL
    }

    public func load(accountID: String) async throws -> URL? {
        let reply = try await client.send(.get, "/api/profile", accountID: accountID, as: Reply.self)
        let profile = reply.result?.profile ?? reply.profile
        guard profile?.id == accountID, let address = profile?.avatarUrl,
            !address.isEmpty, let url = URL(string: address, relativeTo: webBaseURL)?.absoluteURL,
            url.scheme == "https", url.path != "/avatar.png"
        else { return nil }
        return url
    }

    private struct Profile: Decodable {
        var id: String
        var avatarUrl: String?
    }

    private struct Reply: Decodable {
        struct Result: Decodable { var profile: Profile? }
        var profile: Profile?
        var result: Result?
    }
}
