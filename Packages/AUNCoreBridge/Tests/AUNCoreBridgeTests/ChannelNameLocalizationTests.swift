import Foundation
import Testing

@testable import AUNCoreBridge

@Suite struct ChannelNameLocalizationTests {
    @Test func fixtureVideosNameTheChannelInArabic() {
        for video in FixtureCatalogService.videos {
            #expect(video.displayChannelName(.ar) == "الأمة الآن")
            #expect(video.displayChannelName(.en) == "Al Ummah Now")
        }
    }

    @Test func localizedChannelNameFallsBackToThePlainName() throws {
        let plainOnly = try JSONDecoder().decode(Video.self, from: Data(#"{"id":"a","channelName":"Chan"}"#.utf8))
        #expect(plainOnly.displayChannelName(.ar) == "Chan")

        let json = #"{"id":"b","channelName":"Chan","channelNameLocalized":{"en":"Chan","ar":" "}}"#
        let blankArabic = try JSONDecoder().decode(Video.self, from: Data(json.utf8))
        #expect(blankArabic.displayChannelName(.ar) == "Chan")

        let localizedOnly = Video(id: "c", title: "", channelNameLocalized: LocalizedText(ar: "قناة"))
        #expect(localizedOnly.displayChannelName(.ar) == "قناة")
        #expect(localizedOnly.displayChannelName(.en) == nil)
        #expect(Video(id: "d", title: "").displayChannelName(.ar) == nil)
    }

    /// The watch page response (`GET /api/videos/{id}`) names the channel in both languages and carries its logo.
    @Test func videoDetailCarriesTheArabicNameAndTheLogo() throws {
        let json = #"""
            {"id":"03a59e6b","title":"إحياء منهاج النبوة","channelId":"14a9efbb","channelName":"Ahmad Al-Sayed",
             "channelNameLocalized":{"en":"Ahmad Al-Sayed","ar":"أحمد السيد"},
             "channelAvatarUrl":"https://images.alummahnow.net/avatar.jpeg","views":0}
            """#
        let video = try JSONDecoder().decode(Video.self, from: Data(json.utf8))
        #expect(video.displayChannelName(.ar) == "أحمد السيد")
        #expect(video.displayChannelName(.en) == "Ahmad Al-Sayed")
        #expect(video.channelAvatarURL == URL(string: "https://images.alummahnow.net/avatar.jpeg"))
        let noLogo = try JSONDecoder().decode(Video.self, from: Data(#"{"id":"x","channelAvatarUrl":null}"#.utf8))
        #expect(noLogo.channelAvatarURL == nil)
    }

    @Test func fixtureVideosCarryTheChannelLogo() {
        for video in FixtureCatalogService.videos { #expect(video.channelAvatarURL != nil) }
    }

    @Test func localizedTextReturnsOnlyANonEmptyVariant() {
        let text = LocalizedText(en: " Chan ", ar: "  ")
        #expect(text.text(for: .en) == "Chan")
        #expect(text.text(for: .ar) == nil)
        #expect(text.value(for: .ar, fallback: "Chan") == "Chan")
    }
}
