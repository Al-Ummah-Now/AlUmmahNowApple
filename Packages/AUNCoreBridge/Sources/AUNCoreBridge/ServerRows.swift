import AUNBrand
import Foundation

/// One row of a list from the server. A row this version cannot read is left out of the list and logged, so it never
/// takes the other rows with it. Only for rows nobody saves back or decides on: leaving a caption line out of a draft,
/// or a finding out of a review, would be worse than an error.
protocol ServerRow: Decodable {}

/// Hears about every answer, or part of one, that could not be read: the names of the fields on the way to it, never a
/// value. Nobody listens in the apps; the check against QA does, so a reader that falls back or leaves a row out cannot
/// hide a mismatch from it.
enum UnreadableAnswers {
    @TaskLocal static var report: (@Sendable (String) -> Void)?

    static func note(_ type: Any.Type, _ error: any Error) {
        guard let report else { return }
        var reason = "\(Swift.type(of: error))"
        if let error = error as? DecodingError {
            let (kind, context, last): (String, DecodingError.Context, String?) =
                switch error {
                case .keyNotFound(let key, let context): ("missing", context, key.stringValue)
                case .valueNotFound(_, let context): ("null", context, nil)
                case .typeMismatch(let type, let context): ("not \(type)", context, nil)
                case .dataCorrupted(let context): ("invalid", context, nil)
                @unknown default: ("unreadable", DecodingError.Context(codingPath: [], debugDescription: ""), nil)
                }
            let path = context.codingPath.map { $0.intValue == nil ? $0.stringValue : "[]" } + [last].compactMap { $0 }
            reason = "\(path.joined(separator: ".")) \(kind)"
        }
        report("\(type): \(reason)")
    }
}

private struct Attempt<Row: Decodable>: Decodable {
    let result: Result<Row, any Error>

    init(from decoder: any Decoder) throws { result = Result { try Row(from: decoder) } }
}

extension KeyedDecodingContainer {
    /// Chosen over the standard one for every list of ``ServerRow``, in written and in synthesized decoders. When there
    /// are several rows and none can be read, the list itself is not what we expect, and that is an error.
    func decode<Row: ServerRow>(_ type: [Row].Type, forKey key: Key) throws -> [Row] {
        let attempts = try decode([Attempt<Row>].self, forKey: key).map(\.result)
        let rows = attempts.compactMap { try? $0.get() }
        guard rows.count < attempts.count else { return rows }
        for case .failure(let error) in attempts { UnreadableAnswers.note(Row.self, error) }
        if attempts.count > 1, rows.isEmpty { _ = try attempts[0].get() }
        AUNLog.network.error("Left out \(attempts.count - rows.count) of \(attempts.count) \(String(describing: Row.self)) rows")
        return rows
    }

    func decodeIfPresent<Row: ServerRow>(_ type: [Row].Type, forKey key: Key) throws -> [Row]? {
        guard contains(key), try !decodeNil(forKey: key) else { return nil }
        return try decode(type, forKey: key)
    }

    /// An address the server may leave blank: `""` is stored for a video or channel without a picture, and is sent as
    /// it is. It means "none", where the standard decoding fails the whole answer.
    func decodeIfPresent(_ type: URL.Type, forKey key: Key) throws -> URL? {
        try decodeIfPresent(String.self, forKey: key).flatMap { URL(string: $0) }
    }
}

extension Video: ServerRow {}
extension SubtitleTrack: ServerRow {}
extension Chapter: ServerRow {}
extension LiveChatMessage: ServerRow {}
extension CalendarEvent: ServerRow {}

extension ViewerExplorePage.Category: ServerRow {}
extension ViewerExplorePage.Channel: ServerRow {}
extension ViewerExplorePage.Rail: ServerRow {}
extension ViewerExplorePage.Entry: ServerRow {}
extension ViewerCollectionEntry: ServerRow {}
extension ViewerChannelSection: ServerRow {}
extension ViewerSearchItem: ServerRow {}
extension ViewerShortComment: ServerRow {}
extension ViewerPlaylist: ServerRow {}
extension HistoryEntry: ServerRow {}
extension ChannelSummary: ServerRow {}
extension Collaboration: ServerRow {}
extension CollaborationPreview.Caption: ServerRow {}

extension StudioPlaylist: ServerRow {}
extension StudioVideo: ServerRow {}
extension DeletedVideo: ServerRow {}
extension HeldComment: ServerRow {}
extension VideoStats: ServerRow {}
extension TeamMember: ServerRow {}
extension TeamInvite: ServerRow {}
extension TeamActivity: ServerRow {}
extension MyChannelInvite: ServerRow {}
extension CaptionDraftSummary: ServerRow {}
extension CaptionJob: ServerRow {}
extension StudioAsset: ServerRow {}

extension ReviewItem: ServerRow {}
extension ReviewHistoryEntry: ServerRow {}
