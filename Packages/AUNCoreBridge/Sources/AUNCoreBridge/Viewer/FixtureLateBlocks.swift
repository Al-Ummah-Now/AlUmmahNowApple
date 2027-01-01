import Foundation

/// `-AUNFixtureBlocks late`: an account's block list that answers only after a while, with the channel of the sample Shorts.
public struct FixtureLateBlocks: ViewerBlocksServing {
    public init() {}

    public func blocks() async throws -> [ViewerBlock] {
        try await Task.sleep(for: .seconds(20))
        return [ViewerBlock(kind: .channel, id: "fixture-channel", displayName: FixtureLibrary.channelName.en)]
    }

    public func block(_: ViewerBlock) async throws {}
    public func unblock(_: ViewerBlock) async throws {}
    public func merge(_: [ViewerBlock]) async throws {}
}
