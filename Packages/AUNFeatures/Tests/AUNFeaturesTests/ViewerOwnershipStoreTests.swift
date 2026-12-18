import AUNCoreBridge
import Foundation
import Testing

@testable import AUNFeatures

@MainActor
@Suite("ViewerOwnershipStoreTests")
struct ViewerOwnershipStoreTests {
    @Test func signedOutClearsAndSignedInKeepsTheAccount() async {
        let store = ViewerOwnershipStore()
        store.set(ViewerOwnership(userID: "u-salma", channelIDs: ["ch-noor"]))
        #expect(store.ownership.ownsChannel("ch-noor"))
        await store.load(core: .fixtures(), userID: nil)
        #expect(store.ownership == .none)
        await store.load(core: .fixtures(), userID: "u-salma")
        #expect(store.ownership.userID == "u-salma")
        #expect(store.ownership.wrote(userID: "u-salma"))
        #expect(!store.ownership.wrote(userID: "u-yusuf"))
    }
}
