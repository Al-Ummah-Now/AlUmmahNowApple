import AUNBrand
import Foundation
import Testing

@testable import AUNCoreBridge

/// What a review says about each thing the check found, on answers of the server's own code (`review-flag-answers.json`,
/// made from admin-api's routes with invented names and videos).
struct ReviewEvidenceTests {
    private func detail(_ name: String) async throws -> ReviewDetail {
        let file = try #require(Bundle.module.url(forResource: "review-flag-answers", withExtension: "json"))
        let steps = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [[String: Any]])
        let step = try #require(steps.first { $0["name"] as? String == name })
        let body = try JSONSerialization.data(withJSONObject: try #require(step["answer"]))
        let path = try #require(step["path"] as? String)
        let api = try #require(URL(string: "https://admin.api.qa.alummahnow.net"))
        let service = NativeReviewService(
            adminAPI: api, videosAPI: api, accounts: FixtureAccountService(signedIn: [StudioAccount(id: "u1")]),
            session: StubURLProtocol.session { $0.url?.path() == path ? (200, [:], body) : (404, [:], Data()) })
        return try await service.detail(try #require(path.split(separator: "/").last.map(String.init)))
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
