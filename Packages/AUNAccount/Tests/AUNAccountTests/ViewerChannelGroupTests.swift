import AUNCoreBridge
import Testing

@testable import AUNAccount

struct ViewerChannelGroupTests {
    @Test func groupsAsTheWebsitesMenuDoes() {
        let groups = ViewerChannelGroup.groups([
            StudioChannel(id: "mod", name: "Amal", role: .moderator), StudioChannel(id: "b", name: "Bilal"),
            StudioChannel(id: "ed", name: "Zad", role: .editor), StudioChannel(id: "a", name: "amina"),
            StudioChannel(id: "main", name: "Zakat", isMain: true), StudioChannel(id: "ad", name: "Zuhr", role: .admin),
        ])
        #expect(groups.map(\.title) == ["viewer.account.yourChannels", "viewer.account.managedChannels"])
        #expect(groups[0].channels.map(\.id) == ["main", "a", "b"])
        #expect(groups[1].channels.map(\.id) == ["ad", "ed", "mod"])
    }

    @Test func anEmptyGroupIsLeftOut() {
        #expect(ViewerChannelGroup.groups([]).isEmpty)
        #expect(
            ViewerChannelGroup.groups([StudioChannel(id: "e", name: "E", role: .editor)]).map(\.title)
                == ["viewer.account.managedChannels"])
    }
}
