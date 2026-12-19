/// The fixtures' ids, as long as real ones (AUNCoreBridge LiveFixtures.swift and Fixtures.swift).
enum FixtureIDs {
    /// A copy of the first video under an id as long as a real one, for addresses that carry it (the report page).
    /// Pages that list other videos list the first one as `firstVideo`, so open that one where they show.
    static let video = "9a4f6c20-e8d1-47b3-b5f9-0d72e6a18c34"
    /// The first video under its own id, the one the home rails, Up next and the channel page list it by.
    static let firstVideo = "fixture-7"
    /// The Friday khutbah, with two chapters to the recitation's three: the iPhone watch frames open it, whose page
    /// under the player is too short for the recitation's channel row and its first Up next card's title together.
    static let shortVideo = "fixture-1"
    static let live = "7c2e9b41-5d0f-4a86-9e13-b8f60d2a7c55"
    static let coming = "b3a91e5c-7d24-4f68-a0c7-9e15d8f2460b"
    static let premiere = "e60f4d92-38ab-4c17-b5e1-27a9c0d6f183"
    static let recording = "48d7b2f0-91ce-4a35-8f6b-c3e05a17d92e"
    static func message(_ index: Int) -> String { "lcm_3k9xw7q2mzt8v5r1b6ny4c0\(index + 10)" }
}
