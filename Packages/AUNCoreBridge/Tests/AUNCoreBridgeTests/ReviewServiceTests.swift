import Foundation
import Testing

@testable import AUNCoreBridge

/// admin-api review routes (AlUmmahNow #1280) and the push registry (#1278), against stubbed responses.
struct ReviewServiceTests {
    private let admin = URL(string: "https://admin.api.qa.alummahnow.net")!
    private let videos = URL(string: "https://videos.api.qa.alummahnow.net")!

    private func service(_ handler: @escaping StubURLProtocol.Handler) -> NativeReviewService {
        NativeReviewService(
            adminAPI: admin, videosAPI: videos,
            accounts: FixtureAccountService(signedIn: [StudioAccount(id: "u1", displayName: "Reviewer")]),
            session: StubURLProtocol.session(handler: handler))
    }

    private func json(_ object: Any) -> Data { (try? JSONSerialization.data(withJSONObject: object)) ?? Data() }

    @Test func theQueueDecodesD1RowsWithTheBearerToken() async throws {
        let row: [String: Any] = [
            "id": "r1", "subject_id": "v1", "status": "in_review", "risk": 0.7, "nsfw": 1, "escalate": 0,
            "hold_cause": "nsfw", "top_category": "sexual", "sla_due_at": "2026-11-13T12:00:00.000Z",
            "assigned_to": NSNull(), "findings_count": 2,
        ]
        let payload = json(["success": true, "result": ["items": [row], "nextCursor": NSNull()]])
        let service = service { request in
            let bearer = request.value(forHTTPHeaderField: "Authorization")?.split(separator: " ")
            #expect(bearer?.first == "Bearer")
            #expect(DeletionToken.accountID(of: String(bearer?.last ?? "")) != nil)
            #expect(request.url?.path == "/api/review/queue")
            #expect(request.url?.query?.contains("tab=action_needed") == true)
            #expect(request.cachePolicy == .reloadIgnoringLocalAndRemoteCacheData)
            return (200, [:], payload)
        }
        let page = try await service.queue(.actionNeeded, query: nil, cursor: nil)
        #expect(page.items.count == 1)
        #expect(page.items[0].nsfw)
        #expect(!page.items[0].escalate)
        #expect(page.items[0].holdCause == .nsfw)
        #expect(page.items[0].isSensitive)
        #expect(page.items[0].slaDueAt != nil)
    }

    /// `GET /api/review/:id` as admin-api's `getReview` makes it: no address of a video in it, and a key to the frames.
    private func review(_ type: String, subject: [String: Any]) -> [String: Any] {
        [
            "review": ["id": "r1", "subject_id": "v1", "subject_type": type, "status": "in_review"],
            "findings": [
                [
                    "id": "f1", "source": "frame", "category": "violence", "score": 0.8, "at_ms": 42_000,
                    "end_ms": NSNull(), "media_key": "review/v1/r1/f42.jpg", "model": "m",
                ]
            ], "history": [], "manifestKey": "review/v1/r1/manifest.json",
            "subject": ["id": "v1", "title": "T", "description": "", "tags": []].merging(subject) { $1 },
        ]
    }

    private func detail(_ review: [String: Any], video: (Int, String) = (200, "")) async throws -> ReviewDetail {
        let review = json(["success": true, "result": review])
        return try await service { request in
            switch request.url?.path {
            case "/api/review/r1": return (200, [:], review)
            case "/api/review/r1/media":
                let frames = [["key": "review/v1/r1/f42.jpg", "atMs": 42_000], ["key": "review/v1/r1/f10.jpg", "atMs": 10_000]]
                return (200, [:], self.json(["frames": frames]))
            case "/api/content/videos/v1":
                return (video.0, [:], self.json(["success": true, "result": ["id": "v1", "playUrl": video.1]]))
            default:
                Issue.record("unexpected request \(request.url?.path ?? "")")
                return (404, [:], Data())
            }
        }.detail("r1")
    }

    @Test func aVideoInReviewCanBeWatched() async throws {
        let found = try await detail(review("video", subject: [:]), video: (200, "https://cdn.example/t=1/playlist.m3u8"))
        #expect(found.stream?.url.absoluteString == "https://cdn.example/t=1/playlist.m3u8")
        #expect(found.frames.map(\.atMs) == [42_000, 10_000])
        #expect(found.frames.map(\.flagged) == [true, false])
    }

    /// `sources` are tried in order and the MP4 last; without them there is only `playUrl`.
    @Test(arguments: [
        (
            ["https://a.example/1", "https://b.example/2"],
            ["https://a.example/1", "https://b.example/2", "https://a.example/v.mp4"]
        ),
        (["http://a.example/1", "https://b.example/2"], ["https://b.example/2", "https://a.example/v.mp4"]),
        ([], ["https://a.example/1", "https://a.example/v.mp4"]),
    ])
    func everyReadyCopyIsTried(_ sources: [String], _ tried: [String]) async throws {
        let copies = sources.map { ["provider": "r2", "src": $0, "type": "application/vnd.apple.mpegurl"] }
        let answer = json([
            "result": ["playUrl": "https://a.example/1", "videoUrl": "https://a.example/v.mp4", "sources": copies]
        ])
        let review = json(["result": self.review("video", subject: [:])])
        let found = try await service { request in
            (200, [:], request.url?.path == "/api/content/videos/v1" ? answer : review)
        }.detail("r1")
        #expect(found.stream.map { [$0.url] + $0.others }?.map(\.absoluteString) == tried)
    }

    @Test func aReviewOpensWithoutItsVideo() async throws {
        #expect(try await detail(review("video", subject: [:]), video: (503, "")).stream == nil)
    }

    @Test func anAudioTrackInReviewCanBeHeard() async throws {
        let track = ["language": "fr", "label": "Français", "kind": "dub"]
        let found = try await detail(review("audio_track", subject: ["trackId": "t1", "track": track]))
        #expect(found.subject?.track == ReviewTrack(label: "Français", language: "fr", kind: "dub"))
        #expect(found.stream?.isAudio == true)
        #expect(try await detail(review("video", subject: [:]), video: (200, "https://a.example/1")).stream?.isAudio == false)
    }

    /// The sound comes from admin-api in parts, each asked for with the person's token and kept by no cache.
    @Test func theSoundIsReadInParts() async throws {
        let part = try await service { request in
            #expect(request.url?.path == "/api/review/r1/audio")
            #expect(AdminRoutes.has("GET", "/api/review/r1/audio"))
            #expect(request.value(forHTTPHeaderField: "Authorization")?.hasPrefix("Bearer ") == true)
            #expect(request.value(forHTTPHeaderField: "Range") == "bytes=2-4")
            #expect(request.cachePolicy == .reloadIgnoringLocalAndRemoteCacheData)
            return (206, ["Content-Range": "bytes 2-4/9"], Data([2, 3, 4]))
        }.audio("r1", 2..<5)
        #expect(part == MediaPart(data: Data([2, 3, 4]), total: 9))
    }

    @Test func aWholeFileIsCutHere() async throws {
        let whole = service { _ in (200, [:], Data(0..<9)) }
        #expect(try await whole.audio("r1", 2..<5) == MediaPart(data: Data([2, 3, 4]), total: 9))
        #expect(try await whole.audio("r1", 7..<20) == MediaPart(data: Data([7, 8]), total: 9))
        await #expect(throws: CoreError.notFound) { try await whole.audio("../users", 0..<2) }
        let gone = service { _ in (404, [:], Data()) }
        await #expect(throws: CoreError.notFound) { try await gone.audio("r1", 0..<2) }
    }

    @Test func aRecordingComesWithItsAddress() async throws {
        let live = review("livestream", subject: ["playUrl": "https://cdn.example/live/playlist.m3u8"])
        #expect(try await detail(live).stream?.url.absoluteString == "https://cdn.example/live/playlist.m3u8")
    }

    @Test func anIdFromALinkOrPushNeverReachesAnotherRoute() async throws {
        let service = service { request in
            Issue.record("unexpected request \(request.url?.absoluteString ?? "")")
            return (200, [:], Data())
        }
        for id in ["../users", "r1/claim", "%2e%2e", "r1?x=1", "r1#x", "", String(repeating: "a", count: 65), "رقم"] {
            #expect(!ReviewID.isValid(id))
            await #expect(throws: CoreError.self) { try await service.claim(id) }
        }
        #expect(ReviewID.isValid("fx-minor_2"))
    }

    @Test func aConflictSaysWhoDecided() async throws {
        let service = service { _ in
            (
                409, [:],
                self.json([
                    "success": false, "code": "already_decided", "error": "x", "decision": "approve",
                    "decidedByName": "Amina", "decidedAt": "2026-11-13T12:00:00Z",
                ])
            )
        }
        await #expect(throws: ReviewError.self) {
            _ = try await service.decide("r1", .approve, reason: nil, note: nil, version: 3)
        }
        do {
            _ = try await service.decide("r1", .approve, reason: nil, note: nil, version: 3)
        } catch let ReviewError.alreadyDecided(decision, name, at) {
            #expect(decision == "approve")
            #expect(name == "Amina")
            #expect(at != nil)
        }
    }

    @Test func aDecisionSendsTheVersionAndReason() async throws {
        let service = service { request in
            let body = try JSONSerialization.jsonObject(with: StubURLProtocol.body(of: request)) as? [String: Any]
            #expect(body?["decision"] as? String == "reject")
            #expect(body?["reasonCode"] as? String == "spam_scam")
            #expect(body?["version"] as? Int == 4)
            return (
                200, [:],
                self.json(["success": true, "result": ["review": ["id": "r1", "subject_id": "v1", "status": "rejected"]]])
            )
        }
        let result = try await service.decide("r1", .reject, reason: .spamScam, note: "", version: 4)
        #expect(result.item.status == "rejected")
    }

    @Test func notAReviewerIsNotStaff() async {
        let service = service { _ in (403, [:], self.json(["success": false, "code": "reviewer_only"])) }
        await #expect(throws: ReviewError.notStaff) { _ = try await service.profile() }
    }

    @Test func meReadsRolesAndSeniority() async throws {
        let service = service { request in
            #expect(request.url?.path == "/api/me")
            return (
                200, [:],
                self.json(["success": true, "result": ["userId": "u1", "roles": ["Senior Reviewer"], "permissions": []]])
            )
        }
        let profile = try await service.profile()
        #expect(profile.isReviewer)
        #expect(profile.isSeniorReviewer)
    }

    /// The review queue is for reviewers, the whole app for every member of staff; admin-api has already refused the rest.
    @Test func staffWithoutReviewsUseTheWholeApp() async throws {
        let answer: StubURLProtocol.Handler = { _ in
            (200, [:], self.json(["success": true, "result": ["userId": "u1", "roles": ["support"], "permissions": []]]))
        }
        await #expect(throws: ReviewError.notStaff) { _ = try await service(answer).profile() }
        let base = URL(string: "https://admin.api.qa.alummahnow.net")!
        let whole = NativeReviewService(
            adminAPI: base, videosAPI: base,
            accounts: FixtureAccountService(signedIn: [StudioAccount(id: "u1", displayName: "Admin")]),
            session: StubURLProtocol.session(handler: answer), servesAllStaff: true)
        #expect(try await whole.profile().roles == ["support"])
    }

    @Test func aMissingPasskeyIsNotMissingARole() async {
        let service = service { _ in (403, [:], self.json(["success": false, "code": "passkey_required"])) }
        await #expect(throws: ReviewError.passkeyRequired) { _ = try await service.profile() }
    }

    @Test func withoutAMeRouteTheQueueAnswers() async throws {
        let service = service { request in
            if request.url?.path == "/api/me" { return (404, [:], Data()) }
            return (200, [:], self.json(["success": true, "result": ["items": [], "nextCursor": NSNull()]]))
        }
        let profile = try await service.profile()
        #expect(profile.userID == "u1")
        #expect(!profile.isSeniorReviewer)
    }

    @Test func pushRegistersAsTheAdminApp() async throws {
        let service = service { request in
            #expect(request.httpMethod == "PUT")
            #expect(request.url?.absoluteString == "https://videos.api.qa.alummahnow.net/api/v1/devices/install1234")
            let body = try JSONSerialization.jsonObject(with: StubURLProtocol.body(of: request)) as? [String: Any]
            #expect(body?["app"] as? String == "admin")
            #expect(body?["provider"] as? String == "apns")
            #expect(body?["platform"] as? String == "ios")
            return (200, [:], Data("{}".utf8))
        }
        try await service.register(installID: "install1234", token: "abcd", platform: "ios", locale: "en", appVersion: "1.0")
    }

    @Test func roleNamesReadLikeTheServer() {
        #expect(StaffProfile(userID: "a", roles: ["Super Admin"]).isSeniorReviewer)
        #expect(StaffProfile(userID: "a", roles: ["content-reviewer"]).isReviewer)
        #expect(!StaffProfile(userID: "a", roles: ["content_reviewer"]).isSeniorReviewer)
        #expect(!StaffProfile(userID: "a", roles: ["creator"]).isReviewer)
    }

    /// The sample's frames are pictures of its video: a different card for each, in both languages.
    @Test(arguments: [true, false]) func theSampleVideoHasItsFrames(_ arabic: Bool) async throws {
        #expect(FixtureReviewService.clip(arabic: arabic) != nil)
        let frames = try await FixtureReviewService().detail("fx-risk").frames
        let cards = try frames.map { try FixtureReviewService.frame($0.key, arabic: arabic) }
        #expect(cards.count == 5 && Set(cards).count == 5)
    }
}
