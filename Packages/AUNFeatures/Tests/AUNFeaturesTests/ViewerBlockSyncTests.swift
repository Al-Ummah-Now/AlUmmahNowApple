import AUNCoreBridge
import AUNDesign
import Foundation
import Testing

@testable import AUNFeatures

/// The account's list on the server; `down` answers nothing, `refusal` refuses every new block.
private actor BlocksServer: ViewerBlocksServing {
    private(set) var list: [ViewerBlock]
    private(set) var calls: [String] = []
    private var down = false
    private var refusal: CoreError?

    init(_ list: [ViewerBlock] = []) { self.list = list }

    func set(down: Bool) { self.down = down }
    func refuse(_ error: CoreError?) { refusal = error }

    private func answer(_ call: String) throws {
        calls.append(call)
        if down { throw CoreError.offline }
    }

    func blocks() throws -> [ViewerBlock] {
        try answer("list")
        return list
    }

    func block(_ block: ViewerBlock) throws {
        try answer("block \(block.id)")
        if let refusal { throw refusal }
        list.insert(block, at: 0)
    }

    func unblock(_ block: ViewerBlock) throws {
        try answer("unblock \(block.id)")
        list.removeAll { $0.kind == block.kind && $0.id == block.id }
    }

    func merge(_ blocks: [ViewerBlock]) async throws {
        try answer("merge \(blocks.map(\.id).joined(separator: ","))")
        // Long enough for changes of before to be sent meanwhile, which must wait.
        try await Task.sleep(for: .milliseconds(50))
        list += blocks.filter { !list.contains($0) }
    }
}

@MainActor @Suite struct ViewerBlockSyncTests {
    private let defaults = UserDefaults(suiteName: "AUNBlockSync.\(UUID().uuidString)")!

    private func until(_ done: () async -> Bool) async throws {
        for _ in 0..<200 {
            if await done() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("It never happened")
    }

    @Test func aGuestsListJoinsTheAccountAndSigningOutTakesItOffTheDevice() async {
        let server = BlocksServer([.init(kind: .channel, id: "far", displayName: "Far")])
        let store = ViewerBlockStore(defaults: defaults)
        store.blockChannel(id: "c1", name: "One")
        store.blockPerson(id: "u1", name: "Person")
        store.blockChannel(id: nil, name: "By name")
        await store.follow(server, account: "me")
        #expect(await server.calls == ["merge u1,c1", "list"])
        #expect(store.isChannelBlocked(id: "far", name: nil))
        #expect(store.isChannelBlocked(id: "c1", name: nil))
        #expect(store.isPersonBlocked(id: "u1"))
        #expect(store.entries.first { $0.id == "channel:id:far" }?.name == "Far")
        // A channel known by name alone cannot be sent and stays here.
        #expect(store.entries.contains { $0.id == "channel:name:by name" })
        #expect(store.pending.isEmpty)

        await store.follow(server, account: nil)
        #expect(store.entries.map(\.id) == ["channel:name:by name"])
    }

    @Test func anotherAccountDoesNotGetTheFirstOnesList() async {
        let store = ViewerBlockStore(defaults: defaults)
        await store.follow(BlocksServer([.init(kind: .channel, id: "c1")]), account: "first")
        let second = BlocksServer()
        await store.follow(second, account: "second")
        #expect(await second.calls == ["list"])
        #expect(store.entries.isEmpty)
    }

    /// Without a way to read the account's list, the device's copy stays. Only signing out takes it away.
    @Test func aListThatCannotBeReadStays() async {
        let store = ViewerBlockStore(defaults: defaults)
        let server = BlocksServer([.init(kind: .channel, id: "c1")])
        await store.follow(server, account: "me")
        await store.follow(nil, account: "me")
        #expect(store.isChannelBlocked(id: "c1", name: nil))
        await server.set(down: true)
        await store.follow(server, account: "me")
        #expect(store.isChannelBlocked(id: "c1", name: nil))
        await store.follow(nil, account: nil)
        #expect(store.entries.isEmpty)
    }

    /// A guest's blocks are this device's; an account's are everywhere, and end its subscription.
    @Test func theTextsSayWhereTheBlocksHold() async {
        let store = ViewerBlockStore(defaults: defaults)
        let message = "safety.block.channelMessage"
        #expect(store.text(message) == message)
        await store.follow(BlocksServer(), account: "me")
        for (language, device, ends) in [(AppLanguage.en, "this device", "subscri"), (.ar, "هذا الجهاز", "اشتراك")] {
            let l10n = L10n(language)
            #expect(l10n(message).contains(device))
            #expect(!l10n(store.text(message)).contains(device))
            #expect(l10n(store.text(message)).contains(ends), "\(l10n(store.text(message)))")
            #expect(!l10n(store.text("safety.blocked.channelBanner"), "x").contains(device))
        }
    }

    @Test func eachChangeIsSent() async throws {
        let server = BlocksServer()
        let store = ViewerBlockStore(defaults: defaults)
        await store.follow(server, account: "me")
        store.blockChannel(id: "c1", name: "One")
        try await until { await server.list.map(\.id) == ["c1"] }
        store.unblockChannel(id: "c1", name: "One")
        try await until { await server.list.isEmpty }
        try await until { store.pending.isEmpty }
    }

    @Test func aBlockMadeOfflineStaysAndIsSentAtTheNextStart() async throws {
        let server = BlocksServer([.init(kind: .channel, id: "old")])
        let store = ViewerBlockStore(defaults: defaults)
        await store.follow(server, account: "me")
        await server.set(down: true)
        store.blockChannel(id: "c1", name: "One")
        store.unblock(id: "channel:id:old")
        try await until {
            let calls = await server.calls
            return calls.contains("unblock old") && calls.contains("block c1")
        }

        let next = ViewerBlockStore(defaults: defaults)
        await next.follow(server, account: "me")
        #expect(next.entries.map(\.id) == ["channel:id:c1"])
        await server.set(down: false)
        await next.follow(server, account: "me")
        #expect(await server.list.map(\.id) == ["c1"])
        #expect(next.entries.map(\.id) == ["channel:id:c1"])
        #expect(next.pending.isEmpty)
    }

    @Test func theViewersOwnChannelIsNotKept() async throws {
        let server = BlocksServer()
        await server.refuse(.refused(Refusal(code: "own_channel")))
        let store = ViewerBlockStore(defaults: defaults)
        await store.follow(server, account: "me")
        store.blockChannel(id: "mine", name: "Mine")
        #expect(store.isChannelBlocked(id: "mine", name: nil))
        try await until { store.entries.isEmpty }
        #expect(store.notice == "safety.block.own")
    }

    @Test func aGuestKeepsFifty() {
        let store = ViewerBlockStore(defaults: defaults)
        for number in 1...50 { #expect(store.blockChannel(id: "c\(number)", name: "")) }
        #expect(store.notice == nil)
        #expect(!store.blockChannel(id: "c51", name: ""))
        #expect(store.entries.count == 50)
        #expect(store.notice == "safety.block.fullGuest")
        // One that is blocked already is no new one.
        #expect(store.blockChannel(id: "c1", name: ""))
    }
}
