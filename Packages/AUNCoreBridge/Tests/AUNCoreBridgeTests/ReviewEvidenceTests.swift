import AUNBrand
import Foundation
import Testing

@testable import AUNCoreBridge

/// What a review says about each thing the check found, on answers of the server's own code (`review-flag-answers.json`,
/// made from admin-api's routes with invented names and videos).
struct ReviewEvidenceTests {
    private func step(_ name: String) throws -> [String: Any] {
        let file = try #require(Bundle.module.url(forResource: "review-flag-answers", withExtension: "json"))
        let steps = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [[String: Any]])
        return try #require(steps.first { $0["name"] as? String == name })
    }

    /// Answers the one call of a step as the server did, and keeps the body it was asked with.
    private func service(_ name: String, sent: Sent = Sent()) throws -> NativeReviewService {
        let step = try step(name)
        let body = try JSONSerialization.data(withJSONObject: try #require(step["answer"]))
        let path = try #require(step["path"] as? String)
        let (method, status) = (step["method"] as? String, try #require(step["status"] as? Int))
        let api = try #require(URL(string: "https://admin.api.qa.alummahnow.net"))
        return NativeReviewService(
            adminAPI: api, videosAPI: api, accounts: FixtureAccountService(signedIn: [StudioAccount(id: "u1")]),
            session: StubURLProtocol.session { request in
                let asked = request.url.map { $0.path() + ($0.query().map { "?\($0)" } ?? "") }
                guard asked == path, request.httpMethod == method else { return (404, [:], Data()) }
                sent.keep(request)
                return (status, [:], body)
            })
    }

    private func detail(_ name: String) async throws -> ReviewDetail {
        let path = try #require(try step(name)["path"] as? String)
        return try await service(name).detail(try #require(path.split(separator: "/").last.map(String.init)))
    }

    private final class Sent: @unchecked Sendable {
        private let lock = NSLock()
        private var body: Data?

        func keep(_ request: URLRequest) {
            let data =
                request.httpBody
                ?? request.httpBodyStream.map { stream in
                    stream.open()
                    defer { stream.close() }
                    var data = Data()
                    var buffer = [UInt8](repeating: 0, count: 4096)
                    while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 {
                        data.append(contentsOf: buffer.prefix(count))
                    }
                    return data
                }
            lock.withLock { body = data }
        }

        var object: NSDictionary? {
            lock.withLock { body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? NSDictionary } }
        }
    }

    /// The bodies are those the server's own code took when the answers were made.
    @Test func answersAreSentAsTheServerTakesThem() async throws {
        func sends(_ name: String, _ call: (NativeReviewService) async throws -> Void) async throws {
            let sent = Sent()
            try await call(try service(name, sent: sent))
            let taken = try step(name)["body"] as? NSDictionary
            #expect(sent.object == taken, "\(name)")
        }
        try await sends("other") {
            let answered = try await $0.answer("r1", ["f3"], .right, reason: nil)
            #expect(answered == ["f3"])
        }
        try await sends("wrong") {
            let answered = try await $0.answer("r1", ["f1"], .wrong, reason: "It is the charity’s own account.")
            #expect(answered == ["f1"])
        }
        try await sends("allWrong") {
            let answered = try await $0.answer("r1", nil, .wrong, reason: nil)
            #expect(answered == ["f2", "f4"])
        }
        try await sends("undoAll") {
            let answered = try await $0.answer("r1", ["f2", "f4"], nil, reason: nil)
            #expect(answered == ["f2", "f4"])
        }
        try await sends("missed") {
            let draft = MissedFlag.Draft(category: "spam", atMs: 41_000, note: " A phone number is read out. ")
            let saved = try await $0.saveMissed("r1", draft, replacing: nil)
            #expect(saved.playMs == 38_000 && saved.by.isMine && saved.by.name(.ar) == "يوسف حداد")
        }
        let missed = try #require(try step("missedChanged")["path"] as? String).split(separator: "/").last.map(String.init)
        try await sends("missedChanged") {
            let saved = try await $0.saveMissed("r1", .init(category: "other"), replacing: missed)
            #expect(saved.id == missed && saved.atMs == nil && saved.note == nil)
        }
        try await sends("missedRemoved") { try await $0.removeMissed("r1", try #require(missed)) }
        try await sends("clean") { try await $0.setClean("r2", true) }
    }

    @Test func whatWasAnsweredIsRead() async throws {
        let review = try await detail("answered")
        #expect(review.count(.right) == 1 && review.count(.wrong) == 1 && review.unanswered == 2)
        let mine = try #require(review.findings.first { $0.id == "f1" }?.answer)
        #expect(mine.by.isMine && mine.reason == "It is the charity’s own account." && mine.by.at != nil)
        let other = try #require(review.findings.first { $0.id == "f3" }?.answer)
        #expect(!other.by.isMine && other.by.name(.en) == "Huda Karim" && other.by.name(.ar) == "هدى كريم")
        #expect(review.answers?.missed.map(\.category) == ["other"])
        #expect(!review.mayBeClean)

        let passed = try await detail("passed")
        #expect(passed.mayBeClean)
        let clean = try await detail("passedClean")
        #expect(clean.answers?.clean?.isMine == true && !clean.mayBeClean && clean.item.passedByItself)
    }

    @Test func aRefusedAnswerIsAnError() async throws {
        await #expect(throws: CoreError.notFound) {
            _ = try await service("unknown").answer("r1", ["nope"], .right, reason: nil)
        }
        await #expect(throws: (any Error).self) { try await service("notPassed").setClean("r1", true) }
        // An entry's ID becomes a step of the path.
        await #expect(throws: CoreError.notFound) { try await service("missedRemoved").removeMissed("r1", "../x") }
        let api = try #require(URL(string: "https://admin.api.qa.alummahnow.net"))
        for (status, code, error) in [(403, "senior_only", ReviewError.seniorOnly), (409, "too_many", .tooMany)] {
            let service = NativeReviewService(
                adminAPI: api, videosAPI: api, accounts: FixtureAccountService(signedIn: [StudioAccount(id: "u1")]),
                session: StubURLProtocol.session { _ in (status, [:], Data(#"{"code":"\#(code)"}"#.utf8)) })
            await #expect(throws: error) { _ = try await service.detail("r1") }
        }
    }

    @Test func theOtherListsAreRead() async throws {
        let recorded = try await service("recordedList").queue(.recorded, query: nil, cursor: nil)
        #expect(recorded.items.map(\.id) == ["r1"] && recorded.items.first?.isOnlyRecorded == true)
        let passed = try await service("passedList").queue(.passed, query: nil, cursor: nil)
        #expect(passed.items.map(\.id) == ["r2"] && passed.items.first?.passedByItself == true)
    }

    @Test func aReviewSaysWhatEachFlagIsAbout() async throws {
        let review = try await detail("open")
        #expect(review.item.isOnlyRecorded)
        #expect(review.item.picturesChecked == 62)
        #expect(review.item.picturesSkipped == 5)
        #expect(review.item.checkedAt != nil)
        #expect(review.decisive == ["f1"])
        #expect(review.orderedFindings.map(\.id) == ["f1", "f3", "f4", "f2"])

        let said = try #require(review.findings.first { $0.id == "f1" })
        #expect(said.words?.words == "send it to my own account")
        #expect(said.words?.before.hasSuffix("If you want to help, ") == true)
        #expect(said.moment == .init(kind: .exact, from: 24_000, to: 29_000, play: 21_000))
        #expect(!said.wasFoundIn(anotherThan: review.subject))

        let written = try #require(review.findings.first { $0.id == "f2" })
        #expect(written.field == "description")
        #expect(written.moment == nil)
        #expect(written.wasFoundIn(anotherThan: review.subject))

        let picture = try #require(review.findings.first { $0.id == "f3" })
        #expect(picture.picture == .stored("review/v1/a/f3.jpg"))
        #expect(picture.moment == .init(kind: .exact, from: 5000, to: nil, play: 2000))

        // From before the words had their own time: only the passage is known.
        let old = try #require(review.findings.first { $0.id == "f4" })
        #expect(old.words?.words.isEmpty == true)
        #expect(old.moment == .init(kind: .passage, from: 60_000, to: 120_000, play: 60_000))
        #expect(old.isDecisive == nil)
    }

    @Test func aVideoThatPassedWasHeldByNothing() async throws {
        let review = try await detail("passed")
        #expect(review.item.route == "approve")
        #expect(review.findings.isEmpty)
        #expect(review.decisive.isEmpty)
        #expect(!review.item.isOnlyRecorded)
    }

    /// A server without the new fields: nothing is marked, and the page still opens.
    @Test func anOlderServerSaysLess() throws {
        let row = #"{"id":"f","source":"transcript","category":"hate","score":0.5,"at_ms":1000,"text":"A passage"}"#
        let old = try AdminHTTP.decoder.decode(ReviewFinding.self, from: Data(row.utf8))
        #expect(old.quote == nil && old.field == nil && old.isDecisive == nil && !old.isAboutTime)
        #expect(old.words == MarkedText("A passage"))
        #expect(old.answer == nil && old.earlierAnswer == nil)
        let item = ReviewItem(id: "r", subjectID: "v")
        #expect(item.picturesChecked == nil && item.route == nil)
    }

    private func finding(
        _ id: String = "1", _ source: String = "transcript", _ category: String = "hate", _ score: Double = 0.5,
        text: String? = nil, quote: String? = nil, field: String? = nil, media: String? = nil, quran: String? = nil
    ) -> ReviewFinding {
        ReviewFinding(
            id: id, source: source, category: category, score: score, mediaKey: media, text: text, quote: quote,
            field: field, quranRef: quran)
    }

    @Test func wordsAreMarkedWhereTheyAre() {
        let marked = finding(text: "أمثالك لا يحق لهم الكلام هنا", quote: "لا يحق لهم").words
        #expect(marked?.before == "أمثالك ")
        #expect(marked?.after == " الكلام هنا")
        // Words that are not in the passage are shown alone.
        #expect(finding(text: "Something else", quote: "these words").words == MarkedText(only: "these words"))
        #expect(finding(text: String(repeating: "a", count: 500)).words?.isCut == true)
        #expect(finding().words == nil)
    }

    @Test func aChangedTextIsNoticedAndAPartOfItIsNot() {
        let subject = ReviewSubject(id: "v", title: "Winter appeal", description: "Give what you can.", tags: ["winter"])
        func isOld(_ text: String, _ field: String?) -> Bool {
            finding("1", "metadata", text: text, quote: text, field: field).wasFoundIn(anotherThan: subject)
        }
        #expect(!isOld("winter  APPEAL!", "title"))
        #expect(isOld("Summer appeal", "title"))
        #expect(isOld("Give now or never", "description"))
        #expect(!isOld("what you can", nil))
        #expect(isOld("now or never", nil))
        #expect(!finding(text: "said", quote: "said").wasFoundIn(anotherThan: subject))
        // Vowel marks and spaces are no change.
        #expect(!MarkedText.wasChanged("سَلامٌ عليكم", now: "سلام عليكم"))
    }

    /// Only a file of the review and the brand's own addresses are ever asked for.
    @Test func aPictureIsNeverAskedOfAStranger() throws {
        func picture(_ key: String?) -> ReviewFinding.Picture? { finding("1", "thumbnail", media: key).picture }
        let zone = try #require(AppBrand.current.zones.first)
        #expect(picture("review/v/1.jpg") == .stored("review/v/1.jpg"))
        #expect(picture("https://images.\(zone)/a.jpg") != nil)
        for key in [
            nil, "", "https://example.com/a.jpg", "http://images.\(zone)/a.jpg", "https://\(zone).example.com/a.jpg",
            "https://images.\(zone):8443/a.jpg", "file:///etc/passwd",
        ] { #expect(picture(key) == nil, "\(key ?? "nil")") }
    }

    /// The same choice as the web's for a review that does not name what held it.
    @Test func theStrongestOfItsKindHeldAnOlderReview() {
        func held(_ cause: HoldCause?, _ findings: [ReviewFinding], route: String? = nil) -> Set<String> {
            ReviewDetail(item: ReviewItem(id: "r", subjectID: "v", holdCause: cause, route: route), findings: findings).decisive
        }
        let findings = [
            finding("spam", "metadata", "spam", 0.9), finding("scam", "transcript", "charity_scam", 0.7),
            finding("gore", "frame", "gore", 0.5), finding("child", "frame", "minor_present", 0.8),
            finding("recited", "transcript", "hate", 1, quran: "2:190"),
        ]
        #expect(held(.risk, findings) == ["scam"])
        #expect(held(.nsfw, findings) == ["gore"])
        #expect(held(.escalation, findings) == ["child"])
        for cause in [HoldCause.checkFailed, .budget, .appeal, nil] { #expect(held(cause, findings).isEmpty) }
        #expect(held(.risk, findings, route: "approve").isEmpty)
    }

    @Test func aSensitivePictureCoversTheReview() {
        func covered(_ findings: [ReviewFinding]) -> Bool {
            ReviewDetail(item: ReviewItem(id: "r", subjectID: "v"), findings: findings).isSensitive
        }
        #expect(covered([finding("1", "frame", "disturbing")]))
        #expect(!covered([finding("1", "frame", "spam")]))
        #expect(!covered([finding("1", "metadata", "sexual")]))
    }

    @Test func aTextShowsTheWordsTheCheckMarked() throws {
        func evidence(_ fields: [String: Any], now: String?) throws -> [AdminDecision.Evidence] {
            let row = try JSONSerialization.data(withJSONObject: ["id": "s1"].merging(fields) { $1 })
            return NativeAdminDecisions.evidence(
                try JSONDecoder().decode(NativeAdminDecisions.TextItem.self, from: row), now: now)
        }
        let same = try evidence(
            ["quote": "like you", "rationale": "Why.", "checkedText": "People like you"], now: "People like you")
        #expect(same.count == 1)
        #expect(same.first?.quote == "like you" && same.first?.said == "Why." && same.first?.isEarlier == false)

        let edited = try evidence(["quote": "like you", "checkedText": "People like you"], now: "I am sorry")
        #expect(edited.map(\.text) == ["People like you", "I am sorry"])
        #expect(edited.map(\.isEarlier) == [true, false] && edited.map(\.isNow) == [false, true])

        let older = try evidence([:], now: "Only the text")
        #expect(older.map(\.text) == ["Only the text"] && older.first?.quote == nil)
        #expect(try evidence([:], now: nil).isEmpty)
    }
}
