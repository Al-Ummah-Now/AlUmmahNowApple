import Foundation

/// A channel or a person the viewer chose not to see, as the account keeps it (wiki AUN-VIEWER-BLOCKS).
public struct ViewerBlock: Hashable, Codable, Sendable {
    public enum Kind: String, Codable, Sendable { case channel, user }

    public let kind: Kind
    public let id: String
    public var displayName: String?

    public init(kind: Kind, id: String, displayName: String? = nil) {
        self.kind = kind
        self.id = id
        self.displayName = displayName
    }
}

/// The signed-in viewer's blocks, the same on every device of the account.
public protocol ViewerBlocksServing: Sendable {
    /// The whole list, newest first, with names.
    func blocks() async throws -> [ViewerBlock]
    /// Blocks one. A channel also loses the viewer's subscriptions. `own_channel` or `self` for the viewer's own, and
    /// `limit_reached` when the account's list is full (`ViewerBlockRefusal`).
    func block(_ block: ViewerBlock) async throws
    func unblock(_ block: ViewerBlock) async throws
    /// Adds what a signed-out device kept, at sign-in. What cannot be blocked is left out without an error.
    func merge(_ blocks: [ViewerBlock]) async throws
}

/// Why the server does not keep a block. Anything else is worth another try.
public enum ViewerBlockRefusal: String, Sendable {
    case ownChannel = "own_channel"
    case ownAccount = "self"
    case limitReached = "limit_reached"

    public init?(_ error: any Error) {
        switch error as? CoreError {
        case .refused(let refusal)?: self.init(rawValue: refusal.code)
        case .conflict(let code, _)?: self.init(rawValue: code)
        default: return nil
        }
    }
}

public struct NativeViewerBlocks: ViewerBlocksServing {
    /// The most the server takes in one merge, which is also the most an account keeps.
    public static let limit = 500
    private let http: ViewerHTTP

    public init(baseURL: URL, auth: any AuthSessionProviding, session: URLSession = .shared) {
        http = ViewerHTTP(baseURL: baseURL, auth: auth, session: session)
    }

    private struct Item: Encodable {
        let kind: ViewerBlock.Kind
        let id: String

        init(_ block: ViewerBlock) { (kind, id) = (block.kind, block.id) }
    }

    private struct Items: Encodable { let items: [Item] }
    private struct List: Decodable { let items: [ViewerBlock] }

    public func blocks() async throws -> [ViewerBlock] {
        let list: List = try await http.get(
            "/api/blocked-channels", query: [URLQueryItem(name: "details", value: "true")], signedIn: true)
        return list.items
    }

    public func block(_ block: ViewerBlock) async throws {
        try await http.perform("POST", "/api/blocked-channels", body: Item(block))
    }

    public func unblock(_ block: ViewerBlock) async throws {
        guard SafeInput.isSafePathSegment(block.id) else { throw CoreError.notFound }
        try await http.perform("DELETE", "/api/blocked-channels/\(block.kind.rawValue)/\(block.id)")
    }

    public func merge(_ blocks: [ViewerBlock]) async throws {
        guard !blocks.isEmpty else { return }
        try await http.perform(
            "POST", "/api/blocked-channels/merge", body: Items(items: blocks.prefix(Self.limit).map(Item.init)))
    }
}
