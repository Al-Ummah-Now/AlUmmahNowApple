import Foundation
import Testing

@testable import AUNCoreBridge

/// The queues as admin-api sends them (its routers and `packages/shared-types`), over made-up rows.
struct AdminDecisionServiceTests {
    /// What the service asked for, in order.
    private final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var kept: [(String, [String: Any])] = []

        func add(_ request: URLRequest) {
            let data = StubURLProtocol.body(of: request)
            let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            lock.withLock { kept.append(("\(request.httpMethod ?? "") \(request.url?.path() ?? "")", body)) }
        }

        var all: [(String, [String: Any])] { lock.withLock { kept } }
    }

    private let admin = URL(string: "https://admin.api.qa.alummahnow.net")!

    /// Answers by path; anything else is a 404.
    private func service(_ answers: [String: String], status: Int = 200, log: Log = Log()) -> NativeAdminDecisions {
        NativeAdminDecisions(
            adminAPI: admin, accounts: FixtureAccountService(signedIn: [StudioAccount(id: "u1", displayName: "Admin")]),
            review: FixtureReviewService(role: .admin),
            session: StubURLProtocol.session { request in
                log.add(request)
                let answer = answers[request.url?.path() ?? ""]
                let body = status == 200 ? #"{"success":true,"result":\#(answer ?? "null")}"# : answer ?? "{}"
                return (answer == nil ? 404 : status, [:], Data(body.utf8))
            })
    }

    private static let group = """
        {"key":"comment:c1","item":{"type":"comment","id":"c1","title":"Send money","parentId":"v1","parentType":"video",
        "channel":{"id":"ch","name":"Debates"},"owner":{"id":"u9","name":"Prizes","isBanned":false},"found":true},
        "reportCount":3,"reasons":{"other":1,"spam":2},"firstReportedAt":"2026-12-22 09:00:00","lastReportedAt":"x",
        "latest":[{"reportId":"r1","reason":"spam","description":"Asks for money","reporter":{"id":"u2","name":null}},
        {"reportId":"r2","reason":"spam","description":null,"reporter":{"id":"u3","name":"Ali"}}],"ai":{"topScore":0.9}}
        """

    // MARK: Reports

    @Test func aReportSaysWhatItIsAbout() async throws {
        let list = try await service([
            "/api/moderation/queue": #"{"items":[\#(Self.group),{"key":"broken"}],"total":70,"page":1,"pageSize":50}"#
        ]).list(.reports, .en)
        // A row that cannot be read hides none of the others.
        #expect((list.items.count, list.total, list.hasMore) == (1, 70, true))
        let item = try #require(list.items.first)
        #expect(
            (item.id, item.title, item.what, item.by, item.place) == (
                "reports-comment-c1", "Send money", "comment", "Prizes", "Debates"
            ))
        #expect(item.reasons == ["reports.spam", "reports.other"])
        #expect(item.evidence.map(\.text) == ["Asks for money"])
        #expect((item.reports, item.score, item.sitePath) == (3, 0.9, "video/v1"))
        #expect(item.since == Date(timeIntervalSince1970: 1_797_930_000))
        #expect(item.answers.isEmpty, "nobody decides from a row")
    }

    @Test func onlyWhatTheServerOffersCanBeAnswered() async throws {
        let outcomes =
            #"[{"action":"warning","available":false},{"action":"removed","#
            + #""available":true},{"action":"dismissed","available":true},{"action":"banned","available":true}]"#
        let detail =
            #"{"group":\#(Self.group),"item":{"type":"comment","id":"c1","#
            + #""title":"Send money"},"open":[],"history":[],"outcomes":\#(outcomes)}"#
        let log = Log()
        let service = service(
            [
                "/api/moderation/queue/items/comment/c1": detail,
                "/api/moderation/queue/items/comment/c1/action": #"{"closed":["r1"]}"#,
            ], log: log)
        let item = try await service.detail(.reports, "comment-c1", .en)
        #expect(item.answers == [.takeDown, .leaveUp])
        #expect(item.moreAnswers == [.ban])
        #expect(try await service.decide(item, .takeDown, text: nil, choice: nil) == .done)
        #expect(log.all.last?.0 == "POST /api/moderation/queue/items/comment/c1/action")
        #expect(log.all.last?.1["action"] as? String == "removed")
    }

    @Test func aPostIsTakenDownByItsDeletion() async throws {
        let detail =
            #"{"group":\#(Self.group),"item":{"type":"post","id":"p1"},"#
            + #""outcomes":[{"action":"deleted","available":true},{"action":"dismissed","available":true}]}"#
        let log = Log()
        let path = "/api/moderation/queue/items/post/p1"
        let service = service([path: detail, "\(path)/action": "{}"], log: log)
        let item = try await service.detail(.reports, "post-p1", .en)
        #expect((item.answers, item.moreAnswers) == ([.takeDown, .leaveUp], []))
        _ = try await service.decide(item, .takeDown, text: nil, choice: nil)
        #expect(log.all.last?.1["action"] as? String == "deleted")
    }

    @Test func whatIsUnderATakedownIsNotNamed() async throws {
        let detail =
            #"{"group":\#(Self.group),"item":{"type":"video","id":"v1","takenDown":true,"#
            + #""title":null},"outcomes":[{"action":"dismissed","available":true}]}"#
        let item = try await service(["/api/moderation/queue/items/video/v1": detail]).detail(.reports, "video-v1", .en)
        #expect((item.isWithheld, item.title, item.sitePath, item.answers) == (true, "", nil, [.leaveUp]))
    }

    @Test func aReportSomebodyClosedIsGone() async throws {
        let detail = #"{"group":null,"item":{"type":"video","id":"v1"},"outcomes":[]}"#
        await #expect(throws: AdminRefusal(code: "already_closed")) {
            try await service(["/api/moderation/queue/items/video/v1": detail]).detail(.reports, "video-v1", .en)
        }
    }

    // MARK: Texts and appeals

    private static func signal(_ state: String, canHide: Bool = true) -> String {
        """
        {"id":"s1","surface":"video_comment","subjectType":"comment","subjectId":"c1","subjectLabel":"Go away",
        "place":{"kind":"video","id":"v1","name":"Debate"},"author":{"id":"u1","name":"Omar"},"category":"harassment",
        "score":0.8,"state":"\(state)","canHide":\(canHide),"createdAt":"2026-12-23T10:00:00.000Z"}
        """
    }

    @Test(arguments: [
        (true, false, [AdminAnswer.hide, .leaveUp]), (true, true, [.keepHidden, .putBack]), (false, false, [.agree, .leaveUp]),
    ]) func aTextIsAnsweredAsItStands(_ canHide: Bool, _ hidden: Bool, _ answers: [AdminAnswer]) async throws {
        let detail =
            #"{"signal":{},"content":{"text":"Go away now","hidden":\#(hidden),"canHide":\#(canHide)},"item":\#(Self.signal("waiting"))}"#
        let item = try await service(["/api/moderation/ai/signals/s1": detail]).detail(.text, "s1", .en)
        #expect(item.answers == answers)
        #expect((item.evidence.first?.text, item.place, item.sitePath) == ("Go away now", "Debate", "video/v1"))
    }

    @Test(arguments: [
        (AdminAnswer.hide, "visibility", ["hidden": true] as [String: any Sendable]),
        (.leaveUp, "review", ["verdict": "disagree"]), (.keepHidden, "review", ["verdict": "agree"]),
        (.putBack, "review", ["verdict": "disagree", "restore": true]),
    ]) func aTextsAnswerIsSentAsTheWebSendsIt(
        _ answer: AdminAnswer, _ step: String, _ body: [String: any Sendable]
    ) async throws {
        let log = Log()
        let item = AdminDecision(kind: .text, ref: "s1", title: "", since: nil)
        _ = try await service(["/api/moderation/ai/signals/s1/\(step)": "{}"], log: log)
            .decide(item, answer, text: nil, choice: nil)
        #expect(log.all.first?.0 == "POST /api/moderation/ai/signals/s1/\(step)")
        #expect(NSDictionary(dictionary: log.all.first?.1 ?? [:]) == NSDictionary(dictionary: body))
    }

    @Test func anAppealShowsWhatWasHiddenAndWhy() async throws {
        let appeal =
            #"{"id":"a1","message":"It was a joke","author":{"id":"u1","name":"Omar"},"#
            + #""createdAt":"2026-12-23T10:00:00Z","item":\#(Self.signal("hidden")),"handled":null}"#
        let log = Log()
        let service = service(
            [
                "/api/moderation/appeals": #"{"items":[\#(appeal)],"total":1}"#, "/api/moderation/appeals/a1": appeal,
                "/api/moderation/appeals/a1/decision": "{}",
            ], log: log)
        #expect(try await service.list(.appeals, .en).items.map(\.id) == ["appeals-a1"])
        let item = try await service.detail(.appeals, "a1", .en)
        #expect((item.title, item.evidence.map(\.text)) == ("Go away", ["It was a joke", "Go away"]))
        #expect(item.answers == [.putBack, .keepHidden])
        _ = try await service.decide(item, .putBack, text: nil, choice: nil)
        #expect(log.all.last?.1["outcome"] as? String == "overturned")
    }

    @Test func aServerFromBeforeAppealsHasNone() async throws {
        #expect(try await service([:]).list(.appeals, .en).total == 0)
    }

    // MARK: Kids

    private static func kids(_ extra: String) -> String {
        """
        {"videoId":"v1","category":"kids","state":"waiting","held":false,"contentKey":"k1","askedAt":1797930000000,
        "reasons":[{"code":"violence","level":"high","quote":"The wolf ate","atMs":74000},{"code":"violence"}],
        "title":"Boats","titleLocalized":{"en":"Boats","ar":"قوارب"},"channelName":"Garden",
        "categories":[{"value":"kids","label":{"en":"Kids","ar":"أطفال"},"kids":true,"retired":false},
        {"value":"family","label":{"en":"Family","ar":"الأسرة"},"kids":false,"retired":false}],\(extra)}
        """
    }

    @Test func aKidsVideoIsDecidedForWhatWasSeen() async throws {
        let log = Log()
        let service = service(
            [
                "/api/review/kids/v1": Self.kids(#""restricted":false,"video":{"ageRestricted":false}"#),
                "/api/review/kids/v1/decision": "{}", "/api/review/kids/v1/move": "{}",
            ], log: log)
        let item = try await service.detail(.kids, "v1", .ar)
        #expect((item.title, item.reasons, item.evidence.first?.seconds) == ("قوارب", ["kids.violence"], 74))
        #expect(item.choices == [AdminDecision.Choice(id: "family", name: "الأسرة")])
        #expect(item.since == Date(timeIntervalSince1970: 1_797_930_000))
        _ = try await service.decide(item, .suitable, text: nil, choice: nil)
        #expect(log.all.last?.1["contentKey"] as? String == "k1")
        #expect(log.all.last?.1["suitable"] as? Bool == true)
        _ = try await service.decide(item, .chooseOther, text: nil, choice: "family")
        #expect(log.all.last?.1["category"] as? String == "family")
    }

    @Test func aKidsVideoWithSomethingInTheWay() async throws {
        let aged = Self.kids(#""restricted":false,"video":{"ageRestricted":true}"#)
        #expect(try await service(["/api/review/kids/v1": aged]).detail(.kids, "v1", .en).answers == [.notSuitable])
        let item = try await service(["/api/review/kids/v1": Self.kids(#""restricted":true,"video":null"#)])
            .detail(.kids, "v1", .en)
        #expect((item.isWithheld, item.title, item.answers, item.closed) == (true, "", [], "senior"))
    }

    /// The address is the web admin's: read when it is asked for, and only for what may be watched here.
    @Test func aKidsVideoCanBeWatchedBeforeItIsDecided() async throws {
        let log = Log()
        let video = Self.kids(#""restricted":false,"video":{"thumbnailUrl":"https://cdn.example/v1.jpg"}"#)
        let service = service(
            [
                "/api/review/kids": #"{"items":[\#(video)],"total":1}"#, "/api/review/kids/v1": video,
                "/api/content/videos/v1":
                    #"{"id":"v1","playUrl":"https://cdn.example/t=1/v1/playlist.m3u8","videoUrl":null,"reports":[]}"#,
            ], log: log)
        #expect(try await service.list(.kids, .en).items.first?.videoID == nil)
        let item = try await service.detail(.kids, "v1", .en)
        #expect((item.videoID, item.isHeld) == ("v1", false))
        #expect(item.picture != nil)
        #expect(!log.all.contains { $0.0.contains("/content/videos/") })
        #expect(try await service.video(item).map(\.absoluteString) == ["https://cdn.example/t=1/v1/playlist.m3u8"])
    }

    @Test(arguments: [#"{"playUrl":null,"videoUrl":null}"#, #"{"playUrl":"file:///etc/hosts"}"#, "{}"])
    func aVideoWithNothingToPlayHasNoAddress(_ answer: String) async throws {
        let service = service([
            "/api/review/kids/v1": Self.kids(#""restricted":false,"video":{}"#), "/api/content/videos/v1": answer,
        ])
        #expect(try await service.video(service.detail(.kids, "v1", .en)).isEmpty)
    }

    @Test func aVideoHeldForChildSafetyShowsNoPictureAndNoVideo() async throws {
        let log = Log()
        let held = Self.kids(#""restricted":false,"video":{"thumbnailUrl":"https://cdn.example/v1.jpg"}"#)
            .replacingOccurrences(of: #""held":false"#, with: #""held":true"#)
        let service = service(["/api/review/kids/v1": held, "/api/content/videos/v1": "{}"], log: log)
        let item = try await service.detail(.kids, "v1", .en)
        #expect((item.isHeld, item.isWithheld, item.picture, item.videoID) == (true, false, nil, nil))
        #expect(item.answers == [.suitable, .notSuitable])
        #expect(try await service.video(item).isEmpty)
        #expect(!log.all.contains { $0.0.contains("/content/videos/") })
    }

    /// A moment nobody said anything at still takes the player there.
    @Test func aReasonWithATimeAndNoWordsIsKept() async throws {
        let seen = Self.kids(#""restricted":false,"video":{}"#)
            .replacingOccurrences(of: #"{"code":"violence"}"#, with: #"{"code":"adult","source":"frames","atMs":9000}"#)
        let item = try await service(["/api/review/kids/v1": seen]).detail(.kids, "v1", .en)
        #expect(item.evidence.map(\.text) == ["The wolf ate", ""])
        #expect(item.evidence.map(\.seconds) == [74, 9])
        #expect(item.evidence.last?.reason == "kids.adult")
    }

    // MARK: Requests, approvals, messages, categories

    @Test func aRequestMayNeedASecondPerson() async throws {
        let request =
            #"{"request":{"id":"t1","name":"Mariam","about":"Bread","status":"pending","createdAt":"2026-12-23T10:00:00Z","#
            + #""userName":"mariam","tierName":"Creator","tierNameAr":"صانع محتوى","currentTierName":"Viewer"}}"#
        let log = Log()
        let path = "/api/content/tier-requests/t1"
        let service = service(
            [
                path: request, "\(path)/approve": #"{"status":"pending_approval","request":{"id":"w"}}"#,
                "\(path)/decline": request,
            ],
            log: log)
        let item = try await service.detail(.access, "t1", .ar)
        #expect((item.title, item.by, item.proposal, item.place) == ("Mariam", "@mariam", "صانع محتوى", "Viewer"))
        #expect(try await service.decide(item, .approve, text: nil, choice: nil) == .sentForApproval)
        #expect(try await service.decide(item, .decline, text: "Later", choice: nil) == .done)
        #expect(log.all.last?.1["reason"] as? String == "Later")
    }

    @Test func anApprovalNamesPeopleAndFormatsItsValues() async throws {
        let request = """
            {"id":"w1","title":{"en":"Change a price","ar":"تغيير سعر"},"status":"pending","proposedBy":"u1",
            "proposedAt":"2026-12-23T10:00:00Z","expiresAt":"2026-12-25T10:00:00Z","reason":"Agreed","version":4,"fields":[
            {"key":"price","label":{"en":"Price","ar":"السعر"},"kind":"money","before":900,"after":1250,"currency":"USD"},
            {"key":"fee","label":{"en":"Fee","ar":"الرسوم"},"kind":"bps","before":290,"after":300},
            {"key":"same","label":{"en":"Same","ar":"نفسه"},"kind":"text","before":"a","after":"a"},
            {"key":"owner","label":{"en":"Owner","ar":"المالك"},"kind":"person","before":null,"after":["u1","u7"]},
            {"key":"key","label":{"en":"Key","ar":"المفتاح"},"kind":"secret","before":"set","after":"replaced"}],
            "can":{"approve":true,"reject":true,"withdraw":false,"blocks":[]}}
            """
        let log = Log()
        let path = "/api/workflows/requests/w1"
        let service = service(
            [path: request, "\(path)/reject": "{}", "/api/names": #"{"users":{"u1":{"id":"u1","name":"Huda"}},"items":{}}"#],
            log: log)
        let item = try await service.detail(.approvals, "w1", .en)
        #expect((item.by, item.changes.map(\.name)) == ("Huda", ["Price", "Fee", "Owner", "Key"]))
        #expect(item.changes[0].after == .money(Decimal(string: "12.5")!, currency: "USD"))
        #expect(item.changes[1].before == .percent(0.029))
        #expect((item.changes[2].before, item.changes[2].after) == (.none, .text("Huda, …")))
        #expect(item.changes[3].after == .secret)
        _ = try await service.decide(item, .decline, text: "Too high", choice: nil)
        #expect(log.all.last?.1["version"] as? Int == 4)
        #expect(log.all.last?.1["reason"] as? String == "Too high")
    }

    @Test func myOwnRequestSaysWhyItHasNoAnswer() async throws {
        let request = #"{"id":"w1","title":{"en":"A"},"can":{"approve":false,"reject":false,"blocks":["own_request"]}}"#
        let item = try await service(["/api/workflows/requests/w1": request]).detail(.approvals, "w1", .en)
        #expect((item.answers, item.closed) == ([], "own_request"))
    }

    @Test func aReplyWhoseEmailFailedDoesNotCount() async throws {
        let thread =
            #"{"message":{"id":"m1","status":"open","topic":"account","name":"Khalid","#
            + #""message":"Hello\nI cannot sign in","created_at":"2026-12-23T10:00:00Z"},"notes":[{"kind":"note","body":"Seen"}]}"#
        let path = "/api/contact/messages/m1"
        let failing = service([path: thread, "\(path)/reply": #"{"note":{"email_status":"failed"}}"#])
        let item = try await failing.detail(.messages, "m1", .en)
        #expect((item.title, item.evidence.count, item.answers) == ("Hello", 2, [.reply, .close]))
        await #expect(throws: AdminRefusal(code: "reply_not_sent")) {
            try await failing.decide(item, .reply, text: "Hi", choice: nil)
        }
        let sending = service([path: thread, "\(path)/reply": #"{"note":{"email_status":"queued"}}"#])
        #expect(try await sending.decide(item, .reply, text: "Hi", choice: nil) == .done)
    }

    @Test func everyEmailOfAMessageThatFailedIsSentAgain() async throws {
        func thread(_ status: String) -> String {
            """
            {"message":{"id":"m1","status":"\(status)","message":"Hello","notify_status":"failed","ack_status":"sent"},
            "notes":[{"id":"n1","kind":"reply","body":"Hi","email_status":"failed"},
            {"id":"n2","kind":"reply","body":"Hi","email_status":"sent"},{"id":"n3","kind":"note","body":"Seen","email_status":null}]}
            """
        }
        let path = "/api/contact/messages/m1"
        let queue = #"{"items":[{"id":"m1","excerpt":"Hello","sendFailed":true},{"id":"m2","sendFailed":false}],"total":2}"#
        let log = Log()
        let service = service([path: thread("replied"), "/api/contact/queue": queue, "\(path)/retry": "{}"], log: log)
        #expect(try await service.list(.messages, .en).items.map(\.isUnsent) == [true, false])
        let item = try await service.detail(.messages, "m1", .en)
        #expect(item.unsent == [.init(.reply, note: "n1"), .init(.notify)])
        // Answered already; what is left is to send it again or to let it be.
        #expect((item.answers, item.closed) == ([.close], nil))
        _ = try await service.decide(item, .sendAgain, text: nil, choice: nil)
        let sent = log.all.suffix(2)
        #expect(sent.map(\.0) == ["POST \(path)/retry", "POST \(path)/retry"])
        #expect(sent.map { $0.1["kind"] as? String } == ["reply", "notify"])
        #expect(sent.map { $0.1["noteId"] as? String } == ["n1", nil])
        // Closed, it is settled.
        let closed = try await self.service([path: thread("closed")]).detail(.messages, "m1", .en)
        #expect((closed.isUnsent, closed.answers, closed.closed) == (false, [], "decided"))
    }

    @Test func aCategoryCountsOnlyWhenItsVideoWasChanged() async throws {
        let answers = [
            "/api/category-suggestions":
                #"{"items":[{"videoId":"v1","category":"food","confidence":0.6,"updatedAt":1797930000000,"video":{"title":"Bread","#
                + #""thumbnailUrl":"https://img.example/a.jpg","channelName":"Kitchen"}}],"total":1,"canEdit":true}"#,
            "/api/video-categories":
                #"{"categories":[{"value":"food","label":{"en":"Food","#
                + #""ar":"الطعام"}},{"value":"old","label":{"en":"Old"},"retired":true}]}"#,
            "/api/category-suggestions/accept": #"{"results":[{"videoId":"v1","ok":false,"error":"video_missing"}]}"#,
            "/api/category-suggestions/set": #"{"results":[{"videoId":"v1","ok":true}]}"#,
        ]
        let service = service(answers)
        let item = try #require(try await service.list(.categories, .ar).items.first)
        #expect((item.proposal, item.choices.map(\.id), item.answers) == ("الطعام", ["food"], [.accept, .chooseOther]))
        await #expect(throws: AdminRefusal(code: "conflict")) {
            try await service.decide(item, .accept, text: nil, choice: nil)
        }
        #expect(try await service.decide(item, .chooseOther, text: nil, choice: "food") == .done)
    }

    // MARK: Refusals and IDs

    @Test func theServersOwnReasonIsKept() async throws {
        let item = AdminDecision(kind: .kids, ref: "v1", title: "", since: nil, seen: "k")
        for (status, body, error) in [
            (409, #"{"success":false,"code":"kids_changed_since","error":"x"}"#, AdminRefusal(code: "kids_changed_since")),
            (409, #"{"success":false,"error":"conflict"}"#, AdminRefusal(code: "conflict")),
            (403, #"{"success":false,"code":"passkey_required"}"#, AdminRefusal(code: "passkey_required")),
        ] {
            await #expect(throws: error) {
                try await service(["/api/review/kids/v1/decision": body], status: status)
                    .decide(item, .suitable, text: nil, choice: nil)
            }
        }
        await #expect(throws: ReviewError.stepUpRequired) {
            try await service(
                ["/api/review/kids/v1/decision": #"{"success":false,"code":"step_up_required","error":"step_up_required"}"#],
                status: 401
            ).decide(item, .suitable, text: nil, choice: nil)
        }
    }

    @Test(arguments: ["", "..", "a/b", "a?b", "a#b", #"a\b"#]) func noIDReachesAnotherRoute(_ id: String) {
        #expect(throws: CoreError.notFound) { try NativeAdminDecisions.step(id) }
    }

    @Test func aLinkNamesAKindAndAPlainID() throws {
        let found = try #require(AdminDecision.parse("reports-live_chat-m-1"))
        #expect((found.kind, found.ref) == (.reports, "live_chat-m-1"))
        for bad in ["reports", "reports-", "nothing-1", "kids-../me", "kids-a b"] { #expect(AdminDecision.parse(bad) == nil) }
    }

    @Test func theSampleAnswersOnce() async throws {
        let sample = SampleAdminDecisions()
        let item = try #require(try await sample.list(.kids, .en).items.first)
        #expect(try await sample.decide(item, .suitable, text: nil, choice: nil) == .done)
        #expect(try await sample.list(.kids, .en).items.count == 1)
        await #expect(throws: AdminRefusal.self) { try await sample.decide(item, .suitable, text: nil, choice: nil) }
    }
}
