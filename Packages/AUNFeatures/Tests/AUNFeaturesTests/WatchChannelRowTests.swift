import AUNCoreBridge
import Foundation
import Testing

@testable import AUNFeatures

@Suite struct WatchChannelRowTests {
    private func profile(name: String?, arabic: String?) throws -> ViewerChannelProfile {
        var json: [String: Any] = ["subscribersCount": 3]
        if let name { json["name"] = name }
        if let arabic { json["nameLocalized"] = ["en": name ?? "", "ar": arabic] }
        return try JSONDecoder().decode(ViewerChannelProfile.self, from: JSONSerialization.data(withJSONObject: json))
    }

    /// The owner's report: an Arabic page named the channel in English although it has an Arabic name.
    @Test func arabicPageUsesTheChannelsArabicName() {
        let video = Video(
            id: "v", title: "", channelID: "c", channelName: "Ahmad Al-Sayed",
            channelNameLocalized: LocalizedText(en: "Ahmad Al-Sayed", ar: "أحمد السيد"))
        #expect(ChannelLabel.name(video, .ar) == "أحمد السيد")
        #expect(ChannelLabel.name(video, .en) == "Ahmad Al-Sayed")
    }

    @Test func profileNameFillsInWhenTheVideoHasNoArabicName() throws {
        let video = Video(id: "v", title: "", channelID: "c", channelName: "Ahmad Al-Sayed")
        let arabic = try profile(name: "Ahmad Al-Sayed", arabic: "أحمد السيد")
        #expect(ChannelLabel.name(video, profile: arabic, .ar) == "أحمد السيد")
        #expect(ChannelLabel.name(video, profile: nil, .ar) == "Ahmad Al-Sayed")
        #expect(ChannelLabel.name(Video(id: "v", title: ""), profile: try profile(name: " Chan ", arabic: nil), .ar) == "Chan")
        #expect(ChannelLabel.name(Video(id: "v", title: ""), .ar).isEmpty)
    }

    @Test func initialIsTheFirstCharacter() {
        #expect(ChannelLabel.initial("أحمد السيد") == "أ")
        #expect(ChannelLabel.initial("al ummah") == "A")
        #expect(ChannelLabel.initial("") == "?")
    }
}
