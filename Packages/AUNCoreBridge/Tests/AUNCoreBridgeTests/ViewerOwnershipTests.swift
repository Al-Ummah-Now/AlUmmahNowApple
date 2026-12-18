import Testing

@testable import AUNCoreBridge

/// The website's rule: the viewer's own content (written by the account, or by a channel it manages) never offers
/// Report or Block; someone else's does.
@Suite("ViewerOwnershipTests")
struct ViewerOwnershipTests {
    private let salma = ViewerOwnership(userID: "u-salma", channelIDs: ["ch-noor", "ch-huda"])

    @Test func ownCommentIsOwnWhicheverIdentityItWasWrittenAs() {
        #expect(salma.wrote(userID: "u-salma"))
        #expect(salma.wrote(userID: "u-salma", channelID: "ch-elsewhere"))
    }

    @Test func someoneElsesCommentIsNotOwn() {
        #expect(!salma.wrote(userID: "u-yusuf"))
        #expect(!salma.wrote(userID: "u-yusuf", channelID: "ch-elsewhere"))
    }

    @Test func commentByAChannelTheViewerManagesIsOwn() {
        // Another manager of Noor wrote it as Noor, not the identity Salma acts as now
        #expect(salma.wrote(userID: "u-yusuf", channelID: "ch-noor"))
        #expect(salma.ownsChannel("ch-huda"))
        #expect(salma.ownsChannel(" ch-noor "))
        #expect(!salma.ownsChannel("ch-elsewhere"))
        #expect(!salma.ownsChannel(nil))
    }

    @Test func signedOutNothingIsOwn() {
        #expect(!ViewerOwnership.none.wrote(userID: "u-salma", channelID: "ch-noor"))
        #expect(!ViewerOwnership(userID: nil, channelIDs: ["ch-noor"]).ownsChannel("ch-noor"))
        #expect(!ViewerOwnership(userID: "u-salma").wrote(userID: nil))
    }
}
