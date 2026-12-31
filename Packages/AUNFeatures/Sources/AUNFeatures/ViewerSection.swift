import AUNCoreBridge
import AUNDesign

/// A place in the phone's bar, the side menu or Apple TV's header.
struct ViewerSection: Identifiable, Equatable {
    let id: String
    let key: String
    let icon: String

    static let home = Self(id: "home", key: "home.title", icon: "house")
    static let shorts = Self(id: "shorts", key: "viewer.search.short", icon: FanousIcon.shorts)
    static let subscriptions = Self(
        id: "subscriptions", key: "viewer.more.subscriptions", icon: "play.rectangle.on.rectangle")
    static let you = Self(id: "you", key: "viewer.tab.you", icon: "person.crop.circle")
    static let explore = Self(id: "explore", key: "viewer.explore.title", icon: "safari")
    static let search = Self(id: "search", key: "viewer.search.title", icon: "magnifyingglass")
    static let more = Self(id: "more", key: "viewer.more.title", icon: "ellipsis")

    /// The phone's five buttons, for guests too: Explore is the first entry in More, and Search is in the header.
    static let phoneBar = [home, shorts, subscriptions, you, more]
    /// iPad, Mac and Apple TV, which add their own after these.
    static let menu = [home, shorts, explore, search, more]

    /// Where the page called `id` is in the layout on screen: the section to mark, and the page to open in it when the
    /// section is another. A page from the other layout (the window was resized, or an old name) never comes up empty.
    static func place(_ id: String, inPhoneBar: Bool) -> (section: String, page: ViewerDestination?) {
        switch id {
        case explore.id where inPhoneBar: (more.id, .explore)
        case search.id where inPhoneBar: (home.id, .search)
        case subscriptions.id where !inPhoneBar: (more.id, .subscriptions)
        case you.id where !inPhoneBar: (more.id, .library)
        case _ where (inPhoneBar ? phoneBar : menu).contains { $0.id == id }: (id, nil)
        default: (home.id, nil)
        }
    }
}
