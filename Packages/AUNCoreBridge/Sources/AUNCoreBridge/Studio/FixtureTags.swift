import Foundation

/// Tag answers for tests and pictures, in the server's own JSON and read by the app's own decoder.
/// `-AUNFixtureTags off` plays a server without these routes; `pending` one that never finishes looking.
actor FixtureTagStore {
    enum Mode: String { case normal, off, pending }

    static var launchMode: Mode {
        UserDefaults.standard.string(forKey: "AUNFixtureTags").flatMap(Mode.init(rawValue:)) ?? .normal
    }

    private let mode: Mode
    private var asked: Set<TagContext> = []

    init(mode: Mode = launchMode) { self.mode = mode }

    static let known = #"""
        {"success":true,"data":{"suggestions":[
        {"tag":"tafsir","language":"en","source":"channel"},
        {"tag":"خطبة الجمعة","language":"ar","source":"channel"},
        {"tag":"Seerah","language":"en","source":"channel"},
        {"tag":"رمضان","language":"ar","source":"channel"},
        {"tag":"fiqh","language":"en","source":"channel"},
        {"tag":"Prayer","language":"en","source":"glossary"},
        {"tag":"صلاة","language":"ar","source":"glossary"},
        {"tag":"Hadith","language":"en","source":"glossary"}]}}
        """#

    static let quick = #"""
        {"success":true,"data":{"status":"pending","suggestions":[
        {"tag":"Patience","language":"en","source":"title"},
        {"tag":"الصبر","language":"ar","source":"title"},
        {"tag":"Friday khutbah","language":"en","source":"description"}]}}
        """#

    static let full = #"""
        {"success":true,"data":{"status":"done","suggestions":[
        {"tag":"Patience","language":"en","source":"title"},
        {"tag":"الصبر","language":"ar","source":"title"},
        {"tag":"Friday khutbah","language":"en","source":"description"},
        {"tag":"Gratitude in ease and patience through hardship","language":"en","source":"transcript"},
        {"tag":"الشكر","language":"ar","source":"translation"},
        {"tag":"Trust in Allah","language":"en","source":"transcript"}]}}
        """#

    static let counterparts = #"""
        {"success":true,"data":{"counterparts":[
        {"tag":"Prayer","language":"en","counterpart":"صلاة","counterpartLanguage":"ar","source":"glossary"},
        {"tag":"صلاة","language":"ar","counterpart":"Prayer","counterpartLanguage":"en","source":"glossary"},
        {"tag":"fiqh","language":"en","counterpart":"فقه","counterpartLanguage":"ar","source":"glossary"},
        {"tag":"فقه","language":"ar","counterpart":"fiqh","counterpartLanguage":"en","source":"glossary"},
        {"tag":"Friday sermon","language":"en","counterpart":"خطبة الجمعة","counterpartLanguage":"ar","source":"machine"}]}}
        """#

    static func read<T: Decodable>(_ json: String, as type: T.Type) throws -> T {
        try StudioHTTPClient.decoder.decode(TagAnswer<T>.self, from: Data(json.utf8)).data
    }

    func search(_ query: String, limit: Int) throws -> [TagSuggestion] {
        guard mode != .off else { throw CoreError.notFound }
        let key = TagRules.key(query)
        let all = try Self.read(Self.known, as: TagSuggestionList.self).suggestions
        // Nothing typed: the channel's own, most used first.
        return Array(all.filter { key.isEmpty ? $0.source == .channel : TagRules.key($0.tag).contains(key) }.prefix(limit))
    }

    /// The first answer has the quick matches; asked again, it is complete. Without a video there are no captions.
    func found(in context: TagContext) throws -> VideoTagSuggestions {
        guard mode != .off else { throw CoreError.notFound }
        let isFirst = asked.insert(context).inserted
        guard context.videoID != nil else {
            var answer = try Self.read(Self.quick, as: VideoTagSuggestions.self)
            answer.isPending = mode == .pending
            return answer
        }
        return try Self.read(isFirst || mode == .pending ? Self.quick : Self.full, as: VideoTagSuggestions.self)
    }

    func others(of tags: [String]) throws -> [TagCounterpart] {
        guard mode != .off else { throw CoreError.notFound }
        let known = try Self.read(Self.counterparts, as: TagCounterpartList.self).counterparts
        return tags.map { tag in
            var answer = known.first { TagRules.key($0.tag) == TagRules.key(tag) }
            answer?.tag = tag
            return answer ?? TagCounterpart(tag: tag, counterpart: nil, counterpartLanguage: nil)
        }
    }
}

extension FixtureStudioService: TagSuggesting {
    public func tagSuggestions(
        channelID: String, query: String, limit: Int, accountID: String?
    ) async throws -> [TagSuggestion] { try await tagStore.search(query, limit: limit) }

    public func tagSuggestions(
        channelID: String, for context: TagContext, tags: [String], accountID: String?
    ) async throws -> VideoTagSuggestions { try await tagStore.found(in: context) }

    public func tagCounterparts(channelID: String, tags: [String], accountID: String?) async throws -> [TagCounterpart] {
        try await tagStore.others(of: tags)
    }
}
