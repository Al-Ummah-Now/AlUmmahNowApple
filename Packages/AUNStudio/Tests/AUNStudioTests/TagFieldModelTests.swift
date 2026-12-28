import Foundation
import Testing

@testable import AUNCoreBridge
@testable import AUNStudio

/// A server's answers to a tag field, as a test sets them, and what it was asked.
private actor FakeTags: TagSuggesting {
    var refusal: CoreError?
    var found: [VideoTagSuggestions] = []
    var known: [TagSuggestion] = [
        TagSuggestion(tag: "fiqh", language: .en, source: .channel), TagSuggestion(tag: "Prayer", source: .glossary),
    ]
    private(set) var queries: [String] = []
    private(set) var contexts: [TagContext] = []
    private(set) var asked: [[String]] = []

    init(found: [VideoTagSuggestions] = [], refusal: CoreError? = nil) {
        self.found = found
        self.refusal = refusal
    }

    func refuse(_ error: CoreError) { refusal = error }

    func tagSuggestions(channelID: String, query: String, limit: Int, accountID: String?) async throws -> [TagSuggestion] {
        queries.append(query)
        if let refusal { throw refusal }
        return known.filter { query.isEmpty || $0.tag.lowercased().contains(query.lowercased()) }
    }

    func tagSuggestions(
        channelID: String, for context: TagContext, tags: [String], accountID: String?
    ) async throws -> VideoTagSuggestions {
        contexts.append(context)
        if let refusal { throw refusal }
        return found.count > 1 ? found.removeFirst() : found[0]
    }

    func tagCounterparts(channelID: String, tags: [String], accountID: String?) async throws -> [TagCounterpart] {
        asked.append(tags)
        if let refusal { throw refusal }
        let words = ["Prayer": " صلاة ", "fiqh": "فقه"]
        return tags.map { TagCounterpart(tag: $0, counterpart: words[$0], counterpartLanguage: words[$0].map { _ in .ar }) }
    }
}

@MainActor
struct TagFieldModelTests {
    private let pauses = LiveBox<[Duration]>([])
    private let title = TagSuggestion(tag: "Patience", language: .en, source: .title)
    private let spoken = TagSuggestion(tag: "Gratitude", language: .en, source: .transcript)

    private func field(_ service: FakeTags = FakeTags(), tags: [String] = [], onlyChannelTags: Bool = false) -> TagFieldModel {
        let pauses = pauses
        let model = TagFieldModel(tags: tags, onlyChannelTags: onlyChannelTags) { pause in pauses.change { $0.append(pause) } }
        var services = StudioServices.fixtures(signedIn: true)
        services.tags = service
        model.use(TagSource(channelID: "c1", accountID: nil, services: services))
        return model
    }

    /// As the view does: the box changes during the keystroke, and is told again with the next update.
    private func write(_ text: String, in model: TagFieldModel) {
        let left = model.write(text)
        #expect(left == model.text)
        #expect(model.write(model.text) == left, "the same text again changes nothing")
    }

    private func type(_ text: String, in model: TagFieldModel) {
        for letter in text { write(model.text + String(letter), in: model) }
    }

    // MARK: Typing

    @Test func aSeparatorMakesATagWhileTyping() {
        let model = field()
        type("Friday sermon", in: model)
        #expect(model.tags.isEmpty, "a space does not separate")
        type(", فقه،", in: model)
        #expect(model.tags == ["Friday sermon", "فقه"])
        #expect(model.text.isEmpty)
        type("salah\n", in: model)
        #expect(model.tags.last == "salah")
    }

    @Test func aHashStartsTheNextTagWhileTyping() {
        let model = field()
        type("#fiqh #صلاة_الفجر", in: model)
        #expect(model.tags == ["fiqh"])
        #expect(model.text == "#صلاة_الفجر")
        model.commit()
        #expect(model.tags == ["fiqh", "صلاة الفجر"])
        type("C# ", in: model)
        #expect(model.text == "C# ")
    }

    @Test func aPastedListBecomesTagsAndTheLongOneStays() {
        let model = field()
        let long = String(repeating: "a", count: 60)
        write("  fiqh  \n#salah #Friday   sermon\n\(long)", in: model)
        #expect(model.tags == ["fiqh", "salah", "Friday sermon"])
        #expect(model.text == long)
        #expect(model.problems == [.tooLong])
        #expect(!model.commitToSave())
        #expect(model.focusRequests == 1)
        #expect(model.takeFocusRequest(), "also for a field that is only shown again later")
        #expect(!model.takeFocusRequest(), "and only once")
        #expect(model.text == long, "nothing is cut")
        write(String(long.prefix(50)), in: model)
        #expect(model.problems.isEmpty, "the message goes when the tag is short enough")
        #expect(model.commitToSave())
        #expect(model.tags.count == 4)
    }

    /// Two long tags stay with a comma between them: shortening one must not add the other half-edited.
    @Test func shorteningOneOfTwoLongTagsWaits() {
        let model = field()
        let long = String(repeating: "a", count: 51)
        let other = String(repeating: "b", count: 60)
        write("\(long), \(other)", in: model)
        #expect(model.text == "\(long), \(other)")
        write("\(long.dropLast()), \(other)", in: model)
        #expect(model.tags.isEmpty)
        #expect(!model.commit())
        #expect(model.tags == [String(long.dropLast())] && model.text == other)
    }

    @Test func theNextTagDoesNotRunIntoALongOneThatStayed() {
        let model = field()
        let long = String(repeating: "a", count: 60)
        type("\(long),fiqh, salah\n", in: model)
        #expect(model.tags == ["fiqh", "salah"])
        #expect(model.text == "\(long), ")
        #expect(!model.commit() && model.text == long)
    }

    @Test func tagsBeyondThirtyStayInTheBox() {
        let model = field(tags: (1...29).map { "t\($0)" })
        write("one, two, three", in: model)
        #expect(model.tags.count == 30)
        #expect(model.text == "two, three")
        #expect(model.problems == [.tooMany])
        model.remove("t1")
        #expect(!model.commit())
        #expect(model.tags.last == "two" && model.text == "three")
    }

    @Test func backspaceTakesTheLastTag() {
        let model = field(tags: ["a", "b"])
        model.removeLast()
        #expect(model.tags == ["a"])
    }

    // MARK: Suggestions

    @Test func theChannelsTagsShowBeforeTypingAndFilterWhileTyping() async {
        let service = FakeTags()
        let model = field(service, tags: ["Fiqh"])
        await model.search()
        #expect(model.matchingSuggestions.map(\.tag) == ["Prayer"], "never one that is on the item")
        type("pra", in: model)
        #expect(model.matchingSuggestions.map(\.tag) == ["Prayer"], "filtered before the server answers")
        await model.search()
        #expect(await service.queries == ["", "pra"])
        model.pick(model.matchingSuggestions[0])
        #expect(model.tags == ["Fiqh", "Prayer"])
        #expect(model.text.isEmpty, "the letters typed to find it go away")
    }

    @Test func removingOffersOnlyTheChannelsTags() async {
        let model = field(onlyChannelTags: true)
        await model.search()
        #expect(model.matchingSuggestions.map(\.tag) == ["fiqh"])
    }

    @Test func looksInTheVideoUntilAllIsFound() async {
        let service = FakeTags(found: [
            VideoTagSuggestions(isPending: true, suggestions: [title]),
            VideoTagSuggestions(isPending: false, suggestions: [spoken, title]),
        ])
        let model = field(service)
        let context = TagContext(videoID: "v1", title: LocalizedText(en: "Patience"))
        await model.look(in: context)
        #expect(model.videoSuggestions == [title, spoken], "those already shown keep their places")
        #expect(pauses.value == [.seconds(3)])
        #expect(!model.isLooking)
        await model.look(in: context)
        #expect(await service.contexts.count == 2, "an answered video is not asked for again")
        // Another title is looked at after a pause in typing.
        await model.look(in: TagContext(videoID: "v1", title: LocalizedText(en: "Patience and")))
        #expect(await service.contexts.count == 3)
        #expect(pauses.value == [.seconds(3), .milliseconds(800)])
    }

    /// The next ones follow at the end, so nothing moves under a finger.
    @Test func showsTenTagsFromTheVideoAtATime() async {
        let all = (1...14).map { TagSuggestion(tag: "t\($0)", language: .en, source: .transcript) }
        let service = FakeTags(found: [
            VideoTagSuggestions(isPending: true, suggestions: Array(all[..<8])),
            VideoTagSuggestions(isPending: false, suggestions: Array(all.reversed())),
        ])
        let model = field(service)
        await model.look(in: TagContext(title: "Patience", description: ""))
        #expect(model.videoSuggestions.map(\.tag) == all[..<8].map(\.tag) + ["t14", "t13"])
        model.pick(all[0])
        model.dismiss(all[2])
        #expect(model.videoSuggestions.map(\.tag) == ["t2", "t4", "t5", "t6", "t7", "t8", "t14", "t13", "t12", "t11"])
    }

    @Test func tagsOfTheTextBeforeGoWhenTheNewOneBringsNone() async {
        let service = FakeTags(found: [VideoTagSuggestions(isPending: false, suggestions: [title])])
        let model = field(service)
        await model.look(in: TagContext(videoID: "v1", title: LocalizedText(en: "Patience")))
        #expect(model.videoSuggestions == [title])
        await service.refuse(.offline)
        await model.look(in: TagContext(videoID: "v1"))
        #expect(model.videoSuggestions.isEmpty)
    }

    @Test func stopsLookingAfterAMinute() async {
        let service = FakeTags(found: [VideoTagSuggestions(isPending: true, suggestions: [title])])
        let model = field(service)
        await model.look(in: TagContext(title: "Patience", description: ""))
        #expect(await service.contexts.count == 1 + TagFieldModel.maxRepeats)
        #expect(!model.isLooking)
        #expect(model.videoSuggestions == [title])
    }

    /// Closing the form cancels the task it runs in.
    @Test func closingTheFormStopsLooking() async throws {
        let service = FakeTags(found: [VideoTagSuggestions(isPending: true, suggestions: [title])])
        let model = TagFieldModel { _ in try await Task.sleep(for: .seconds(60)) }
        var services = StudioServices.fixtures(signedIn: true)
        services.tags = service
        model.use(TagSource(channelID: "c1", accountID: nil, services: services))
        let task = Task { await model.look(in: TagContext(title: "Patience", description: "")) }
        for _ in 0..<200 where !model.isLooking { try await Task.sleep(for: .milliseconds(10)) }
        #expect(model.isLooking)
        task.cancel()
        await task.value
        #expect(await service.contexts.count == 1)
        #expect(!model.isLooking)
    }

    @Test func addAllStopsAtTheLimitAndDismissedOnesStayAway() async {
        let service = FakeTags(found: [VideoTagSuggestions(isPending: false, suggestions: [title, spoken])])
        let model = field(service, tags: (1...29).map { "t\($0)" })
        await model.look(in: TagContext(title: "Patience", description: ""))
        model.pick(model.videoSuggestions)
        #expect(model.tags.last == "Patience" && model.tags.count == 30)
        #expect(model.problems == [.tooMany])
        #expect(model.videoSuggestions == [spoken])
        model.dismiss(spoken)
        model.remove("Patience")
        #expect(model.videoSuggestions == [title])
        #expect(model.problems.isEmpty)
    }

    // MARK: The other language

    @Test func offersTheOtherLanguageAndNeverAddsIt() async {
        let service = FakeTags()
        let model = field(service)
        write("Prayer, fiqh, xyz", in: model)
        model.commit()
        #expect(model.awaiting == ["Prayer", "fiqh", "xyz"])
        await model.askForCounterparts()
        #expect(model.awaiting.isEmpty)
        #expect(model.counterparts.map(\.tag) == ["صلاة", "فقه"])
        #expect(model.counterparts.allSatisfy { $0.language == .ar })
        #expect(model.tags == ["Prayer", "fiqh", "xyz"])
        model.dismiss(model.counterparts[1])
        #expect(model.counterparts.map(\.tag) == ["صلاة"])
        model.pick(model.counterparts)
        #expect(model.tags.last == "صلاة")
        #expect(model.counterparts.isEmpty)
    }

    /// With tags added before, during and right after a request.
    @Test func everyTagIsAskedForHoweverQuicklyItFollows() async throws {
        let service = FakeTags()
        let model = field(service)
        let form = Task { await model.keepAsking() }
        for wait in 0..<40 {
            write("fiqh,", in: model)
            for _ in 0..<wait { await Task.yield() }
            write("Prayer,", in: model)
            for _ in 0..<200 where model.counterparts.count < 2 { try await Task.sleep(for: .milliseconds(10)) }
            #expect(model.counterparts.map(\.tag).sorted() == ["صلاة", "فقه"], "\(wait)")
            #expect(model.awaiting.isEmpty)
            model.reset()
        }
        #expect(await service.queries.first?.isEmpty == true)
        form.cancel()
        await form.value
    }

    @Test func aFormOpenedAgainAsksForWhatWasLeft() async throws {
        let model = field()
        write("fiqh,", in: model)
        let closed = Task { await model.keepAsking() }
        closed.cancel()
        await closed.value
        write("Prayer,", in: model)
        let form = Task { await model.keepAsking() }
        for _ in 0..<200 where model.counterparts.count < 2 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(model.counterparts.count == 2)
        form.cancel()
    }

    @Test func aRemovedTagTakesItsOfferWithIt() async {
        let model = field()
        write("Prayer,", in: model)
        await model.askForCounterparts()
        #expect(model.counterparts.count == 1)
        model.remove("Prayer")
        #expect(model.counterparts.isEmpty)
    }

    // MARK: Without the server

    @Test func aServerWithoutTheRoutesIsAskedOnceAndTheFieldWorks() async {
        let service = FakeTags(refusal: .notFound)
        let model = field(service)
        await model.search()
        await model.look(in: TagContext(title: "One", description: ""))
        write("fiqh,", in: model)
        await model.askForCounterparts()
        type("sa", in: model)
        await model.search()
        await model.look(in: TagContext(title: "Two", description: ""))
        write("salah,", in: model)
        await model.askForCounterparts()
        #expect(await service.queries.count == 1)
        #expect(await service.contexts.count == 1)
        #expect(await service.asked.count == 1)
        #expect(model.tags == ["fiqh", "salah"])
        #expect(model.matchingSuggestions.isEmpty && model.videoSuggestions.isEmpty && model.counterparts.isEmpty)
    }

    // MARK: Forms

    @Test func anUploadLooksInItsOwnTitleAndABatchInWhatItShares() throws {
        let composer = UploadComposer()
        #expect(composer.tagContext(channelName: "", language: .en) == nil)
        composer.settings.titlePattern = "Patience"
        composer.settings.description = "الصبر"
        for name in ["a", "b"] {
            let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID())-\(name).mp4")
            try Data([1]).write(to: url)
            composer.add([try #require(PickedVideo.make(file: url, ownsFile: true))])
            let context = try #require(composer.tagContext(channelName: "", language: .en))
            #expect(context.title.en == (name == "a" ? "Patience" : nil))
            #expect(context.description == LocalizedText(ar: "الصبر"))
        }
        composer.tags.text = "fiqh"
        let jobs = composer.makeJobs(channel: FixtureStudioService.channels[0], accountID: "a1", language: .en)
        #expect(jobs.allSatisfy { $0.settings.tags == ["fiqh"] })
        #expect(composer.tags.tags == ["fiqh"] && composer.tags.text.isEmpty)
        for job in jobs { try? FileManager.default.removeItem(at: job.file) }
    }

    @Test func theFixtureAnswersInTheContractsFormat() async throws {
        let store = FixtureTagStore(mode: .normal)
        let context = TagContext(videoID: "v1", title: LocalizedText(en: "Patience"))
        #expect(try await store.found(in: context).isPending)
        #expect(try await !store.found(in: context).isPending)
        #expect(try await store.search("صَلاة", limit: 5).map(\.tag) == ["صلاة"])
        #expect(try await store.others(of: ["prayer"]).first?.counterpart == "صلاة")
    }
}
