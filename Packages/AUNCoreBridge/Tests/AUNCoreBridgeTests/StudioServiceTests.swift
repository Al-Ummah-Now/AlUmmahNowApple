import Foundation
import Testing
import os

@testable import AUNCoreBridge

struct StudioServiceTests {
    private let base = URL(string: "https://videos.api.qa.alummahnow.net")!

    private func service(signedIn: Bool = true, _ handler: @escaping StubURLProtocol.Handler) -> NativeStudioService {
        NativeStudioService(
            baseURL: base,
            accounts: FixtureAccountService(signedIn: signedIn ? [FixtureAccountService.creator] : []),
            session: StubURLProtocol.session(handler: handler))
    }

    @Test func backgroundUploadUsesItsOwnersBearerForHTTPAndTUS() async throws {
        let owner = StudioAccount(id: "owner", email: "owner@example.org")
        let accounts = FixtureAccountService(signedIn: [FixtureAccountService.creator, owner])
        let token = try #require(try await accounts.uploadToken(for: owner.id))
        let service = NativeStudioService(
            baseURL: base, accounts: accounts,
            session: StubURLProtocol.session { request in
                #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(token)")
                return (200, [:], Data())
            })
        try await StudioUploadAccount.$id.withValue(owner.id) {
            let endpoint = try await service.tusEndpoint()
            #expect(endpoint.headers["Authorization"] == "Bearer \(token)")
            try await service.reportUploadFailure(videoID: "v", reason: "Offline", channelID: "c", accountID: owner.id)
            await #expect(throws: CoreError.cancelled) {
                try await service.reportUploadFailure(
                    videoID: "v", reason: "Offline", channelID: "c", accountID: FixtureAccountService.creator.id)
            }
            try await accounts.signOut(owner.id)
            await #expect(throws: CoreError.signInRequired) { _ = try await service.tusEndpoint() }
        }
    }

    @Test func resumeDecodesTheEarlierFile() async throws {
        let earlier = #""tusUploadFileSize":4294967296,"tusUploadFileName":"درس.mp4","tusUploadFileHash":"ab""#
        let answer = #"{"result":{"videoId":"v","tusSessionId":"s","chunkSize":1024,"tusUploadId":"old",\#(earlier)}}"#
        let ticket = try await service { _ in (200, [:], Data(answer.utf8)) }.resumeUpload(videoID: "v", channelID: "c")
        #expect(ticket.tusUploadFileSize == 4294967296)
        #expect(ticket.tusUploadFileName == "درس.mp4")
        #expect(ticket.tusUploadFileHash == "ab")
    }

    /// A date without a time, or nothing where the server removes nothing (and on a server that does not say it).
    @Test(arguments: ["2027-01-11", nil] as [String?]) func theLastDayIsReadAsTheServerWritesIt(_ day: String?) async throws {
        let field = day.map { #","finishBy":"\#($0)""# } ?? ""
        let answer = try await service { request in
            #expect(request.url?.path == "/api/videos/v1/upload-status")
            #expect(request.value(forHTTPHeaderField: "channelId") == "c")
            return (
                200, [:], Data(#"{"success":true,"result":{"videoId":"v1","status":"uploading","progress":1\#(field)}}"#.utf8)
            )
        }.uploadFinishBy(videoID: "v1", channelID: "c", accountID: nil)
        #expect(answer.date == day)
        let ticket = try await service { _ in
            (200, [:], Data(#"{"result":{"videoId":"v1","tusSessionId":"s","chunkSize":1024\#(field)}}"#.utf8))
        }.resumeUpload(videoID: "v1", channelID: "c")
        #expect(ticket.finishBy == day)
    }

    @Test func reportingFailurePostsTheReasonForThisVideo() async throws {
        try await service { request in
            #expect(request.httpMethod == "POST")
            #expect(request.url?.path == "/api/videos/upload/failed/v1")
            #expect(request.value(forHTTPHeaderField: "channelId") == "c")
            let body = try JSONDecoder().decode([String: String].self, from: StubURLProtocol.body(of: request))
            #expect(body["reason"] == "stalled")
            return (200, [:], Data())
        }.reportUploadFailure(videoID: "v1", reason: "stalled", channelID: "c", accountID: nil)
    }

    @Test(arguments: [401, 408, 429, 503, 403, 404, 422]) func failureReportsRetryOnlyTransientStatuses(_ status: Int) async {
        let attempts = OSAllocatedUnfairLock(initialState: 0)
        let client = service { _ in
            let count = attempts.withLock { value in
                value += 1; return value
            }
            return (count == 1 ? status : 200, [:], Data())
        }
        try? await client.reportUploadFailure(videoID: "v", reason: "Offline", channelID: "c", accountID: nil)
        #expect(attempts.withLock { $0 } == ([408, 429, 503].contains(status) ? 2 : 1))
    }

    @Test func completedConflictEndsAResume() async {
        await #expect(throws: UploadAlreadyCompleted.self) {
            try await service { _ in (409, [:], Data(#"{"completed":true}"#.utf8)) }.resumeUpload(videoID: "v", channelID: "c")
        }
    }

    /// Known by `code`: `error` is a sentence there, and may be one for the others too.
    @Test(arguments: ["SCH004", "SCH005", "premiere_scheduled", "job_in_progress"])
    func aPublishTimesConflictIsKnownByItsCode(_ code: String) async {
        for error in ["Video is already scheduled for publication. Cancel existing schedule first.", code] {
            await #expect(throws: CoreError.refused(Refusal(code: code))) {
                try await service { _ in (409, [:], Data(#"{"success":false,"error":"\#(error)","code":"\#(code)"}"#.utf8)) }
                    .schedule(videoID: "v", at: .now, timeZone: .gmt, channelID: "c")
            }
        }
    }

    @Test func aPublishTimeTheServerDoesNotTakeIsKnownByItsCode() async {
        await #expect(throws: CoreError.refused(Refusal(code: Refusal.badPublishTime))) {
            try await service { _ in
                (400, [:], Data(#"{"error":"Scheduled date must be at least 5 minutes in the future","code":"SCH001"}"#.utf8))
            }.schedule(videoID: "v", at: .now, timeZone: .gmt, channelID: "c")
        }
    }

    @Test func everyUploadRequestKnowsAVideoThatIsBeingChanged() async {
        let service = service { _ in (409, [:], Data(#"{"error":"Try later","code":"job_in_progress"}"#.utf8)) }
        let busy = CoreError.refused(Refusal(code: Refusal.jobInProgress))
        await #expect(throws: busy) { try await service.resumeUpload(videoID: "v", channelID: "c") }
        await #expect(throws: busy) { try await service.completeUpload(videoID: "v", fileSize: 1, channelID: "c") }
        await #expect(throws: busy) { try await service.setLanguage(.ar, videoID: "v", channelID: "c") }
        await #expect(throws: busy) { try await service.addToPlaylists(["p"], videoID: "v", orderKey: "1", channelID: "c") }
    }

    @Test func createRecognizesDisabledUploads() async {
        let control = StubURLProtocol.session { _ in (404, [:], Data(#"{"code":"feature_off"}"#.utf8)) }
        let transfer = TUSTransfer(chunkConfiguration: .ephemeral, control: control)
        await #expect(throws: CoreError.featureOff) {
            try await transfer.create(endpoint: base, headers: [:], size: 1, metadata: [:])
        }
    }

    @Test func channelsUseTheBearerTokenAndNoChannelHeader() async throws {
        let body = """
            {"success":true,"data":[
              {"id":"c1","userId":"u1","name":"Main","nameLocalized":{"ar":"الرئيسية"},"isMain":true,"role":"owner",
               "capabilities":["video.upload"],"handle":"main"},
              {"id":"c2","userId":"u2","name":"Helped","isMain":false,"role":"moderator","capabilities":["comment.moderate"]},
              {"id":"c3","userId":"u3","name":"Paused","isMain":false,"role":"owner","capabilities":[],"isSuspended":true},
              {"id":"c4","userId":"u4","name":"Future","role":"curator"}
            ]}
            """
        let channels = try await service { request in
            #expect(request.url?.path() == "/api/channels/access")
            let bearer = request.value(forHTTPHeaderField: "Authorization")?.split(separator: " ")
            #expect(bearer?.first == "Bearer")
            #expect(DeletionToken.accountID(of: String(bearer?.last ?? "")) == FixtureAccountService.creator.id)
            #expect(request.value(forHTTPHeaderField: "channelId") == nil)
            return (200, [:], Data(body.utf8))
        }.channels()
        #expect(channels.map(\.id) == ["c1", "c2", "c3", "c4"])
        #expect(channels[0].displayName(.ar) == "الرئيسية")
        #expect(channels[0].displayName(.en) == "Main")
        #expect(channels.map(\.canUpload) == [true, false, false, false])
        #expect(channels[3].role == .moderator)
    }

    @Test func signedOutNeverCallsTheServer() async {
        await #expect(throws: CoreError.signInRequired) {
            try await service(signedIn: false) { _ in
                Issue.record("no request expected")
                return (500, [:], Data())
            }.channels()
        }
    }

    @Test func serverErrorsMapOntoCoreErrors() async {
        for (status, expected) in [
            (401, CoreError.signInRequired), (403, .forbidden), (404, .notFound), (503, .http(status: 503)),
        ] {
            await #expect(throws: expected) {
                try await service { _ in (status, [:], Data(#"{"success":false,"error":"x"}"#.utf8)) }.channels()
            }
        }
        await #expect(throws: CoreError.invalid("Title is required")) {
            try await service { _ in (400, [:], Data(#"{"success":false,"error":"Title is required"}"#.utf8)) }.channels()
        }
    }
}
