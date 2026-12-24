import Foundation
import Testing

@testable import AUNCoreBridge

struct AdminCheckServiceTests {
    private func service(_ answers: [String: (Int, String)]) -> NativeAdminChecks {
        NativeAdminChecks(
            adminAPI: URL(string: "https://admin.api.qa.alummahnow.net")!,
            accounts: FixtureAccountService(signedIn: [StudioAccount(id: "u1", displayName: "Admin")]),
            session: StubURLProtocol.session { request in
                let (status, body) = answers[request.url?.path() ?? ""] ?? (403, "{}")
                return (status, [:], Data(#"{"success":true,"result":\#(body)}"#.utf8))
            })
    }

    private func videos(_ mode: String, allowed: Bool = true) -> (Int, String) {
        (200, #"{"settings":{"mode":"\#(mode)"},"effectiveMode":"\#(mode)","allowedHere":\#(allowed)}"#)
    }

    @Test(arguments: [
        ("off", AdminCheck.State.off), ("shadow", .recording), ("enforce_nsfw", .narrow), ("enforce", .on),
    ]) func theVideoCheckHasFourStates(_ mode: String, _ state: AdminCheck.State) async throws {
        let found = try await service(["/api/review/settings": videos(mode)]).checks()
        // The two this account may not read are left out.
        #expect(found.map(\.kind) == [.videos])
        #expect(found.first?.state == state)
    }

    @Test func aCheckThatNeverRunsHereIsOff() async throws {
        let check = try #require(
            try await service(["/api/review/settings": videos("enforce", allowed: false)]).checks().first)
        #expect((check.state, check.isAllowedHere) == (.off, false))
    }

    @Test func theTextCheckListsOrHides() async throws {
        func text(_ enabled: Bool, _ mode: String) -> (Int, String) {
            (200, #"{"enabled":\#(enabled),"policies":{"S1":{"mode":"\#(mode)"}},"canEdit":true}"#)
        }
        let path = "/api/moderation/ai/config"
        let hiding = try #require(try await service([path: text(true, "enforce")]).checks().first)
        #expect((hiding.state, hiding.states) == (.on, [.off, .on]))
        let listing = try #require(try await service([path: text(true, "shadow")]).checks().first)
        #expect((listing.state, listing.states) == (.recording, [.off, .recording]))
        #expect(try await service([path: text(false, "enforce")]).checks().first?.state == .off)
    }

    @Test func aBrokenServerIsNotNoChecks() async throws {
        await #expect(throws: (any Error).self) {
            try await service(["/api/review/kids/settings": (500, "null")]).checks()
        }
    }
}
