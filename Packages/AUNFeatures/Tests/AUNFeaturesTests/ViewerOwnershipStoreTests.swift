import AUNCoreBridge
import Foundation
import Observation
import Testing

@testable import AUNFeatures

@MainActor
@Suite("ViewerOwnershipStoreTests")
struct ViewerOwnershipStoreTests {
    @Test func subscriptionUsesChannelAccessRegardlessOfUploaderOrActingIdentity() throws {
        let store = ViewerOwnershipStore()
        let payload = Data(#"{"id":"import","userId":"importer","channelId":"owned"}"#.utf8)
        let video = try JSONDecoder().decode(Video.self, from: payload)
        store.set(ViewerOwnership(userID: "me", channelIDs: ["owned", "managed"]))
        #expect(!store.canSubscribe(to: video.channelID, viewerID: "me"))
        #expect(!store.canSubscribe(to: "managed", viewerID: "me", ownerID: "another"))
        #expect(!store.canSubscribe(to: "profile", viewerID: "me", ownerID: "me"))
        #expect(store.canSubscribe(to: "other", viewerID: "me"))
        #expect(store.canSubscribe(to: "owned", viewerID: nil))
    }

    @Test func subscriptionWaitsForTheCurrentAccountAndFollowsLateAccess() async {
        let store = ViewerOwnershipStore()
        #expect(!store.canSubscribe(to: "channel", viewerID: "me"))
        store.set(ViewerOwnership(userID: "me"))
        await confirmation("The visible control observes channel access") { changed in
            let visible = withObservationTracking {
                store.canSubscribe(to: "channel", viewerID: "me")
            } onChange: {
                changed()
            }
            #expect(visible)
            store.set(ViewerOwnership(userID: "me", channelIDs: ["channel"]))
        }
        #expect(!store.canSubscribe(to: "channel", viewerID: "me"))
        #expect(!store.canSubscribe(to: "other", viewerID: "next"))
        store.set(ViewerOwnership(userID: "next"))
        #expect(store.canSubscribe(to: "channel", viewerID: "next"))
    }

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
