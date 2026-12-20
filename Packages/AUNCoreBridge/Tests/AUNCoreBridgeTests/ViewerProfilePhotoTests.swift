import Foundation
import Testing

@testable import AUNCoreBridge

/// The header's profile photo comes from `/api/profile`, whose id is the videos user id (`usr_…`): never the sign-in
/// subject (`user:…`) the app holds the account by. The answers below have the shape QA gives.
struct ViewerProfilePhotoTests {
    private let environment = AppEnvironment(name: "qa", apiBaseURL: URL(string: "https://videos.api.qa.alummahnow.net")!)
    private let account = StudioAccount(id: "user:91e8be178a0d41c6", displayName: "QA Creator")

    private func photo(_ profile: String) -> ViewerProfilePhoto {
        let session = StubURLProtocol.session { request in
            #expect(request.url?.path() == "/api/profile")
            return (200, [:], Data(#"{"success":true,"result":{"profile":\#(profile)}}"#.utf8))
        }
        return ViewerProfilePhoto(
            environment: environment, accounts: FixtureAccountService(signedIn: [account]), session: session)
    }

    @Test func photoOfTheVideosProfileWhoseIdIsNotTheSignInSubject() async throws {
        let url = try await photo(
            #"{"id":"usr_a534f3be15ec45788bd245893bd07094","avatarUrl":"https://images.alummahnow.net/44ec700f_avatar.jpeg"}"#
        ).load(accountID: account.id)
        #expect(url?.absoluteString == "https://images.alummahnow.net/44ec700f_avatar.jpeg")
    }

    @Test func noPhotoWhenTheProfileHasNone() async throws {
        #expect(try await photo(#"{"id":"usr_a534"}"#).load(accountID: account.id) == nil)
        #expect(try await photo(#"{"id":"usr_a534","avatarUrl":""}"#).load(accountID: account.id) == nil)
        #expect(try await photo(#"{"id":"usr_a534","avatarUrl":"/avatar.png"}"#).load(accountID: account.id) == nil)
        let insecure = #"{"id":"usr_a534","avatarUrl":"http://images.example/a.jpeg"}"#
        #expect(try await photo(insecure).load(accountID: account.id) == nil)
    }
}
