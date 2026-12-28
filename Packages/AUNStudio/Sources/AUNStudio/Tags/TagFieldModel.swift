import AUNCoreBridge
import Foundation
import Observation

/// Whose suggestions a tag field shows.
struct TagSource {
    struct Owner: Hashable {
        var channelID: String
        var accountID: String?
    }

    var id: Owner
    var service: any TagSuggesting

    init(channelID: String, accountID: String?, services: StudioServices) {
        id = Owner(channelID: channelID, accountID: accountID)
        service = services.tags
    }
}

/// One tag field: its tags, what is still in the box, and what it offers. Every form has its own.
@MainActor @Observable
final class TagFieldModel {
    private static let typingPause = Duration.milliseconds(250)
    private static let contextPause = Duration.milliseconds(800)
    private static let pollPause = Duration.seconds(3)
    /// Every 3 seconds, for at most a minute.
    static let maxRepeats = 20
    static let shownMatches = 8
    /// Tags from the video at a time; the next ones follow as these are added or dismissed.
    static let shownFound = 10

    private(set) var tags: [String]
    /// What is typed and not a tag yet.
    var text = "" { didSet { changes?.yield() } }
    /// Counts the times the field must come into view, because what is in it cannot be saved.
    private(set) var focusRequests = 0
    /// The last of them is not answered yet: the field's row was scrolled out of the form, or its part was closed.
    private var isFocusAwaited = false
    /// The last tags added together, to be read out.
    private(set) var lastAdded: (count: Int, tags: [String]) = (0, [])
    /// Tags found in the video are still being looked for.
    private(set) var isLooking = false

    private let pause: @Sendable (Duration) async throws -> Void
    /// Removing takes tags from videos, so only the channel's own are of use.
    private let offersOnlyChannelTags: Bool
    private var source: TagSource?
    /// The text as it was after the last change.
    private var lastText = ""
    private var isFull = false
    private var dismissed: Set<String> = []

    private var foundInVideo: [TagSuggestion] = []
    private var context: TagContext?
    private var contextTags: [String] = []
    private var isAnswered = false
    private var repeats = 0
    private var lookups = 0
    private var offersVideoTags = true

    private var popular: [TagSuggestion]?
    private var matches: [TagSuggestion] = []
    private var matchedQuery: String?
    private var offersMatches = true

    /// Tags whose word in the other language is still to be asked for.
    private(set) var awaiting: [String] = [] { didSet { changes?.yield() } }
    private var isAsking = false
    /// Each with the tag it is the other word of.
    private var others: [(origin: String, suggestion: TagSuggestion)] = []
    private var offersOthers = true
    /// Tells `keepAsking` of every change.
    @ObservationIgnored private var changes: AsyncStream<Void>.Continuation?

    init(
        tags: [String] = [], onlyChannelTags: Bool = false,
        pause: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.tags = tags
        offersOnlyChannelTags = onlyChannelTags
        self.pause = pause
    }

    // MARK: Typing

    /// Tags in the box, or tags that will be there once it is committed.
    var hasTags: Bool { !tags.isEmpty || !TagRules.parse(text).isEmpty }

    /// What keeps the text in the box from being a tag; it goes away as soon as the text is right.
    var problems: Set<TagRules.Problem> {
        var problems = TagRules.adding(TagRules.parse(text), to: tags).problems
        if isFull { problems.insert(.tooMany) }
        return problems
    }

    /// The box changed: a new separator or hash makes tags of what is before it, a pasted list becomes tags at once.
    /// Returns what stays in the box. The same text again changes nothing.
    @discardableResult
    func write(_ new: String) -> String {
        let old = lastText
        guard new != old else { return text }
        text = new
        lastText = new
        isFull = false
        makeTags(from: old, to: new)
        return text
    }

    private func makeTags(from old: String, to new: String) {
        guard TagRules.boundaries(in: new) > TagRules.boundaries(in: old) else { return }
        let before = Array(old.unicodeScalars)
        let after = Array(new.unicodeScalars)
        let same = zip(before, after).prefix { $0 == $1 }.count
        if after.count == before.count + 1, TagRules.isHash(after[same]) {
            // The hash that was typed starts the next tag: it stays, with what follows it.
            func string(_ scalars: ArraySlice<Unicode.Scalar>) -> String {
                String(String.UnicodeScalarView(scalars))
            }
            let left = add(TagRules.parse(string(after[..<same])))
            setText((left.isEmpty ? "" : left + " ") + string(after[same...]))
        } else if !commit(), after.last.map(TagRules.isSeparator) == true {
            // The next tag must not run into the text that stayed.
            setText(text + ", ")
        }
    }

    /// Makes tags of what is in the box. False when some of it cannot be one: that stays in the box.
    @discardableResult
    func commit() -> Bool {
        let parsed = TagRules.parse(text)
        guard !parsed.isEmpty else {
            if !text.isEmpty { setText("") }
            return true
        }
        let left = add(parsed)
        setText(left)
        return left.isEmpty
    }

    /// `commit` for a form's Save: what cannot be saved brings the field back into view with its message.
    func commitToSave() -> Bool {
        guard commit() else {
            isFocusAwaited = true
            focusRequests += 1
            return false
        }
        return true
    }

    /// True once for a request, for the field that answers it.
    func takeFocusRequest() -> Bool {
        defer { isFocusAwaited = false }
        return isFocusAwaited
    }

    func removeLast() {
        if let last = tags.last { remove(last) }
    }

    func remove(_ tag: String) {
        tags.removeAll { $0 == tag }
        awaiting.removeAll { $0 == tag }
        isFull = false
    }

    /// Another item in the same form.
    func reset(tags: [String] = [], text: String = "") {
        self.tags = tags
        setText(text)
        forgetSuggestions()
    }

    /// Dismissed suggestions stay away for one form only.
    func forgetSuggestions() {
        isFull = false
        dismissed = []
        awaiting = []
        others = []
        foundInVideo = []
        context = nil
        isAnswered = false
        isLooking = false
        lookups += 1
    }

    private func setText(_ value: String) {
        lastText = value
        text = value
    }

    /// Returns what could not be added, as the box shows it.
    private func add(_ new: [String]) -> String {
        let result = TagRules.adding(new, to: tags)
        tags = result.tags
        if !result.added.isEmpty {
            lastAdded = (lastAdded.count + 1, result.added)
            if offersOthers { awaiting += result.added }
        }
        return result.left.joined(separator: ", ")
    }

    // MARK: Picking

    private var query: String {
        let parsed = TagRules.parse(text)
        return parsed.count == 1 && !TagRules.isTooLong(parsed[0]) ? parsed[0] : ""
    }
    private var isTyping: Bool { !TagRules.parse(text).isEmpty }

    private func isOffered(_ suggestion: TagSuggestion, known: Set<String>) -> Bool {
        let key = TagRules.key(suggestion.tag)
        return !known.contains(key) && !dismissed.contains(key)
    }

    private func isMatch(_ suggestion: TagSuggestion) -> Bool {
        guard isTyping else { return true }
        return !query.isEmpty && TagRules.key(suggestion.tag).contains(TagRules.key(query))
    }

    /// Tags found in this video, those that match while typing.
    var videoSuggestions: [TagSuggestion] {
        let known = Set(tags.map(TagRules.key))
        return Array(foundInVideo.filter { isOffered($0, known: known) && isMatch($0) }.prefix(Self.shownFound))
    }

    /// The words in the other language of tags that were just added.
    var counterparts: [TagSuggestion] {
        let onItem = Set(tags.map(TagRules.key))
        let known = onItem.union(videoSuggestions.map { TagRules.key($0.tag) })
        return others.filter { onItem.contains($0.origin) && isOffered($0.suggestion, known: known) }.map(\.suggestion)
    }

    /// The channel's tags, then the glossary's.
    var matchingSuggestions: [TagSuggestion] {
        guard !isTyping || !query.isEmpty else { return [] }
        let known = Set((tags + counterparts.map(\.tag) + videoSuggestions.map(\.tag)).map(TagRules.key))
        // Until the server has answered for these letters, the ones it gave before are filtered here.
        let pool = matchedQuery == query ? matches : (matches + (popular ?? [])).filter(isMatch)
        var seen = known
        return Array(
            pool.filter { isOffered($0, known: known) && seen.insert(TagRules.key($0.tag)).inserted }
                .prefix(Self.shownMatches))
    }

    /// Adds a suggestion. The letters typed to find it go away; other text stays in the box.
    func pick(_ suggestion: TagSuggestion) {
        let isAnswer = isTyping && isMatch(suggestion)
        pick([suggestion])
        if isAnswer, tags.contains(suggestion.tag) { setText("") }
    }

    /// Adds as many as fit; the others stay suggestions.
    func pick(_ suggestions: [TagSuggestion]) {
        let result = TagRules.adding(suggestions.map(\.tag), to: tags)
        _ = add(result.added)
        isFull = result.problems.contains(.tooMany)
    }

    func dismiss(_ suggestion: TagSuggestion) { dismissed.insert(TagRules.key(suggestion.tag)) }

    // MARK: Asking the server

    func use(_ source: TagSource) {
        if let old = self.source?.id, old != source.id {
            forgetSuggestions()
            popular = nil
            matches = []
            matchedQuery = nil
            (offersVideoTags, offersMatches, offersOthers) = (true, true, true)
        }
        self.source = source
    }

    /// Searches for what is typed and asks for the other language's words, for as long as the form is open. It follows
    /// the changes itself: of two in one frame SwiftUI tells a view's task only the first, and a tag typed quickly
    /// after another was never asked for.
    func keepAsking() async {
        let (stream, changes) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        self.changes = changes
        changes.yield()
        var searched: String?
        var search: Task<Void, Never>?
        var asking: Task<Void, Never>?
        for await _ in stream {
            if searched != searchKey {
                searched = searchKey
                search?.cancel()
                search = Task { await self.search() }
            }
            if !isAsking, !awaiting.isEmpty {
                asking = Task { await self.askForCounterparts() }
            }
        }
        search?.cancel()
        asking?.cancel()
    }

    /// What the search below depends on. Empty: the most used tags.
    var searchKey: String { query }

    /// The channel's and glossary's tags for what is typed, after a pause in typing.
    func search() async {
        let query = searchKey
        guard let source, offersMatches, query != matchedQuery else { return }
        if query.isEmpty, let popular {
            (matches, matchedQuery) = (popular, "")
            return
        }
        do {
            if !query.isEmpty { try await pause(Self.typingPause) }
            let answer = try await source.service.tagSuggestions(
                channelID: source.id.channelID, query: query, limit: 50, accountID: source.id.accountID)
            guard !Task.isCancelled, query == self.query else { return }
            matches = Self.usable(answer).filter { !offersOnlyChannelTags || $0.source == .channel }
            matchedQuery = query
            if query.isEmpty { popular = matches }
        } catch {
            if Self.isMissing(error) { offersMatches = false }
        }
    }

    /// Looks for tags in the video itself, again when its title or description changed, and until all are found.
    func look(in new: TagContext) async {
        guard let source, offersVideoTags else { return }
        let isChange = context != nil && context != new
        if context != new {
            context = new
            contextTags = tags
            isAnswered = false
            repeats = 0
        }
        lookups += 1
        let lookup = lookups
        guard !new.isEmpty else {
            foundInVideo = []
            isLooking = false
            return
        }
        guard !isAnswered else { return }
        defer { if lookup == lookups { isLooking = false } }
        do {
            if isChange { try await pause(Self.contextPause) }
            guard try await poll(new, source, lookup) else { return }
            isAnswered = true
        } catch {
            if !Task.isCancelled, lookup == lookups { stopLooking(after: error) }
        }
    }

    private func stopLooking(after error: any Error) {
        if Self.isMissing(error) { offersVideoTags = false }
        // Nothing came for this text: what is there is from the one before it.
        if repeats == 0 { foundInVideo = [] }
        isAnswered = true
    }

    /// Asks until the server has no more to come, or a minute is over. False when another lookup took its place.
    private func poll(_ context: TagContext, _ source: TagSource, _ lookup: Int) async throws -> Bool {
        let started = ContinuousClock.now
        var isFirst = repeats == 0
        while true {
            let answer = try await source.service.tagSuggestions(
                channelID: source.id.channelID, for: context, tags: contextTags, accountID: source.id.accountID)
            guard !Task.isCancelled, lookup == lookups else { return false }
            show(Self.usable(answer.suggestions), replacing: isFirst)
            isFirst = false
            guard answer.isPending, repeats < Self.maxRepeats, started.duration(to: .now) < .seconds(57) else { return true }
            isLooking = true
            repeats += 1
            try await pause(Self.pollPause)
        }
    }

    /// While more come in, those already shown keep their places.
    private func show(_ found: [TagSuggestion], replacing: Bool) {
        guard !replacing else {
            foundInVideo = found
            return
        }
        let shown = Set(foundInVideo.map { TagRules.key($0.tag) })
        foundInVideo += found.filter { !shown.contains(TagRules.key($0.tag)) }
    }

    /// Asks for the other language's words of the tags that were just added.
    func askForCounterparts() async {
        guard let source, offersOthers, !isAsking, !awaiting.isEmpty else { return }
        isAsking = true
        defer {
            isAsking = false
            // For tags added meanwhile, and for those a closed form left.
            changes?.yield()
        }
        let asked = Array(awaiting.prefix(TagRules.maxCount))
        do {
            let answer = try await source.service.tagCounterparts(
                channelID: source.id.channelID, tags: asked, accountID: source.id.accountID)
            guard !Task.isCancelled else { return }
            for item in answer {
                guard let tag = item.counterpart.flatMap(TagRules.single) else { continue }
                // One word can be the other word of two tags: it is offered once.
                others.removeAll { TagRules.key($0.suggestion.tag) == TagRules.key(tag) }
                others.append((TagRules.key(item.tag), TagSuggestion(tag: tag, language: item.counterpartLanguage)))
            }
        } catch {
            guard !Task.isCancelled else { return }
            if Self.isMissing(error) { offersOthers = false }
        }
        awaiting.removeAll(where: asked.contains)
    }

    private static func usable(_ suggestions: [TagSuggestion]) -> [TagSuggestion] {
        var seen: Set<String> = []
        return suggestions.compactMap { suggestion in
            guard let tag = TagRules.single(suggestion.tag), seen.insert(TagRules.key(tag)).inserted else { return nil }
            var suggestion = suggestion
            suggestion.tag = tag
            return suggestion
        }
    }

    /// The server has no such route: it is not asked again.
    private static func isMissing(_ error: any Error) -> Bool {
        switch error as? CoreError {
        case .notFound, .featureOff: true
        default: false
        }
    }
}
