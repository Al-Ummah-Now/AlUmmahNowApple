import Foundation
import Testing

@testable import AUNCoreBridge

/// The tag routes, against a fake HTTP server that answers in the contract's format.
struct TagSuggestionServiceTests {
    private struct Sent: Sendable {
        var method: String?
        var path: String?
        var query: String?
        var body = Data()

        func fields() throws -> [String: Any] {
            try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        }
    }

    private func service(_ body: String, status: Int = 200, sent: LockedBox<Sent>? = nil) -> NativeStudioService {
        NativeStudioService(
            baseURL: URL(string: "https://api.example.test")!,
            accounts: FixtureAccountService(signedIn: [FixtureAccountService.creator]),
            session: StubURLProtocol.session { request in
                sent?.value = Sent(
                    method: request.httpMethod, path: request.url?.path(), query: request.url?.query(),
                    body: StubURLProtocol.body(of: request))
                return (status, ["Content-Type": "application/json"], Data(body.utf8))
            })
    }

    @Test func searchesTheChannelsTags() async throws {
        let sent = LockedBox(Sent())
        let found = try await service(FixtureTagStore.known, sent: sent)
            .tagSuggestions(channelID: "c1", query: "fiqh", limit: 50, accountID: nil)
        #expect(sent.value.method == "GET")
        #expect(sent.value.path == "/api/channels/c1/tag-suggestions")
        #expect(sent.value.query == "q=fiqh&limit=50")
        #expect(found.first == TagSuggestion(tag: "tafsir", language: .en, source: .channel))
        #expect(found.last?.source == .glossary)
    }

    @Test func theMostUsedTagsNeedNoQuery() async throws {
        let sent = LockedBox(Sent())
        _ = try await service(FixtureTagStore.known, sent: sent)
            .tagSuggestions(channelID: "c1", query: "", limit: 50, accountID: nil)
        #expect(sent.value.query == "limit=50")
    }

    @Test func sendsWhatTheVideoSaysAboutItself() async throws {
        let sent = LockedBox(Sent())
        let video = StudioVideo(
            id: "v1", title: "Patience", titleLocalized: LocalizedText(en: "Patience", ar: "الصبر"), description: "Old")
        let context = TagContext(video: video, title: "Patience and gratitude", description: " ")
        let answer = try await service(FixtureTagStore.quick, sent: sent)
            .tagSuggestions(channelID: "c1", for: context, tags: ["fiqh"], accountID: nil)
        #expect(sent.value.method == "POST")
        #expect(sent.value.path == "/api/channels/c1/tag-suggestions")
        let fields = try sent.value.fields()
        #expect(fields["videoId"] as? String == "v1")
        #expect(fields["title"] as? [String: String] == ["en": "Patience and gratitude", "ar": "الصبر"])
        // Left out, the server would read the description it has stored.
        #expect(fields["description"] as? [String: String] == [:])
        #expect(fields["tags"] as? [String] == ["fiqh"])
        #expect(answer.isPending)
        #expect(answer.suggestions.first?.source == .title)
    }

    @Test func aChangedTextLeavesNothingOfTheOldOne() {
        let video = StudioVideo(
            id: "v1", title: "Patience", titleLocalized: LocalizedText(en: "Patience", ar: "الصبر"), description: "Old",
            descriptionLocalized: LocalizedText(en: "Old"))
        let same = TagContext(video: video, title: "Patience", description: "Old")
        #expect(same.title == LocalizedText(en: "Patience", ar: "الصبر") && same.description == LocalizedText(en: "Old"))
        let arabic = TagContext(video: video, title: "الشكر", description: "جديد")
        #expect(arabic.title == LocalizedText(ar: "الشكر") && arabic.description == LocalizedText(ar: "جديد"))
        let emptied = TagContext(video: video, title: "", description: "")
        #expect(emptied.title == LocalizedText() && emptied.description == LocalizedText())
    }

    @Test func aNewItemSendsNoEmptyTexts() async throws {
        let sent = LockedBox(Sent())
        _ = try await service(FixtureTagStore.quick, sent: sent)
            .tagSuggestions(channelID: "c1", for: TagContext(title: "T", description: ""), tags: [], accountID: nil)
        #expect(try Set(sent.value.fields().keys) == ["title"])
    }

    @Test func readsAFinishedAnswerAndSourcesOfALaterServer() async throws {
        let body = #"{"success":true,"data":{"status":"done","suggestions":[{"tag":"x","language":"tr","source":"chapters"}]}}"#
        let answer = try await service(body)
            .tagSuggestions(channelID: "c1", for: TagContext(title: "T", description: ""), tags: [], accountID: nil)
        #expect(!answer.isPending)
        #expect(answer.suggestions == [TagSuggestion(tag: "x")])
    }

    @Test func asksForTheOtherLanguage() async throws {
        let sent = LockedBox(Sent())
        let body = #"""
            {"success":true,"data":{"counterparts":[
            {"tag":"Prayer","language":"en","counterpart":"صلاة","counterpartLanguage":"ar","source":"glossary"},
            {"tag":"xyz","language":"en","counterpart":null,"counterpartLanguage":null,"source":null}]}}
            """#
        let answer = try await service(body, sent: sent)
            .tagCounterparts(channelID: "c1", tags: ["Prayer", "xyz"], accountID: nil)
        #expect(sent.value.path == "/api/channels/c1/tag-counterparts")
        #expect(try sent.value.fields()["tags"] as? [String] == ["Prayer", "xyz"])
        #expect(answer.map(\.counterpart) == ["صلاة", nil])
        #expect(answer[0].counterpartLanguage == .ar)
    }

    @Test func aServerWithoutTheRoutesSaysNotFound() async {
        await #expect(throws: CoreError.notFound) {
            _ = try await service(#"{"error":"Not found"}"#, status: 404)
                .tagSuggestions(channelID: "c1", query: "", limit: 50, accountID: nil)
        }
        await #expect(throws: CoreError.notFound) {
            _ = try await service("{}").tagSuggestions(channelID: "../me", query: "", limit: 50, accountID: nil)
        }
    }

    @Test func aStreamSendsAndReadsItsTags() async throws {
        let sent = LockedBox(Sent())
        let body = #"{"success":true,"result":{"stream":{"id":"s1","title":"T","status":"scheduled","tags":[" fiqh ",""]}}}"#
        let made = try await service(body, sent: sent)
            .createLiveStream(LiveDraft(title: "T", tags: ["fiqh"]), withChat: false, channelID: "c1")
        #expect(try sent.value.fields()["tags"] as? [String] == ["fiqh"])
        #expect(made.tags == ["fiqh"] && made.draft.tags == ["fiqh"])
    }

    @Test func bulkReplaceSendsTheWholeList() throws {
        let data = try JSONEncoder().encode(BulkChanges(replaceTags: ["fiqh"]))
        #expect(try JSONSerialization.jsonObject(with: data) as? [String: [String]] == ["replaceTags": ["fiqh"]])
        #expect(BulkChanges(replaceTags: []).isEmpty)
    }
}
