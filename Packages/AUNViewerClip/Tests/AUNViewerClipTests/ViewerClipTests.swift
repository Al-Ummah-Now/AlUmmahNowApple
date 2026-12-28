import Foundation
import Testing

@testable import AUNViewerClip

struct ViewerClipTests {
    @Test func resolvesVideoAndShortInvocationsFromWebAndShortLinks() {
        let shortLink = ClipInvocation.resolve(URL(string: "https://alummahnow.link/v/vid_10?t=45&lang=ar")!)
        #expect(shortLink == ClipInvocation(videoID: "vid_10", startSeconds: 45, language: .ar))

        let qaShort = ClipInvocation.resolve(URL(string: "https://qa.alummahnow.link/s/sh_99")!)
        #expect(qaShort == ClipInvocation(videoID: "sh_99", startSeconds: nil, language: nil))

        let webLink = ClipInvocation.resolve(URL(string: "https://videos.alummahnow.net/en/video/vid_77?t=12")!)
        #expect(webLink == ClipInvocation(videoID: "vid_77", startSeconds: 12, language: .en))

        // Playlists, channels, and Studio URLs are outside App Clip playback scope.
        #expect(ClipInvocation.resolve(URL(string: "https://alummahnow.link/l/pl_1")!) == nil)
        #expect(ClipInvocation.resolve(URL(string: "https://videos.alummahnow.net/en/studio")!) == nil)
    }

    @Test func thePathsLanguageWinsAsInTheApp() {
        #expect(ClipInvocation.resolve(URL(string: "https://videos.alummahnow.net/ar/shorts/s1?lang=en")!)?.language == .ar)
        #expect(ClipInvocation.resolve(URL(string: "https://videos.alummahnow.net/shorts/s1?lang=ar")!)?.language == .ar)
    }

    /// The shape `GET /api/videos/:id` answers with (`VideoView` in the site's API).
    @Test func readsTheVideoTheSiteAnswersWith() async throws {
        let answer = """
            {"id":"v1","title":"A title","titleLocalized":{"ar":"عنوان"},"channelName":"A channel",
             "channelNameLocalized":{"en":"A channel","ar":"قناة"},"category":"news","views":3,"isLive":false,
             "collaborators":[{"id":"b","name":"Bee","nameLocalized":{"en":"Bee","ar":"نحلة"},"handle":"bee","isVerified":false}],
             "playUrl":"https://media.example/v1/master.m3u8",
             "sources":[{"provider":"r2","src":"https://media.example/v1/master.m3u8","type":"application/x-mpegURL"}]}
            """
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubbedAnswer.self]
        StubbedAnswer.body = Data(answer.utf8)
        let loader = ClipVideoLoader(
            apiBaseURL: URL(string: "https://api.example")!, session: URLSession(configuration: configuration))
        let video = try await loader.load(videoID: "v1")
        #expect(video.playURL == URL(string: "https://media.example/v1/master.m3u8"))
        #expect(video.collaborators == [ClipChannel(name: "Bee", nameLocalized: ["en": "Bee", "ar": "نحلة"])])
        #expect(video.displayTitle(isArabic: true) == "عنوان")
        #expect(video.displayChannelName(isArabic: true) == "قناة")
        #expect(video.displayChannelName(isArabic: false) == "A channel")
        #expect(ClipVideo(id: "v", title: "t", channelName: "Plain").displayChannelName(isArabic: true) == "Plain")
        #expect(ClipVideo(id: "v", title: "t", channelName: "").displayChannelName(isArabic: true) == nil)
    }

    /// The names of a video with credited channels, in words that say how many there are.
    @Test func namesTheCreditedChannels() {
        func line(_ others: [ClipChannel], _ isArabic: Bool) -> String? {
            var video = ClipVideo(id: "v1", title: "T", channelName: "Ay", channelNameLocalized: ["ar": "نور"])
            video.collaborators = others
            // Without the marks that keep each name's own direction.
            return video.creditLine(isArabic: isArabic).map {
                String(
                    String.UnicodeScalarView(
                        $0.unicodeScalars.filter { !(0x2066...0x2069).contains($0.value) && $0.value != 0x200F }))
            }
        }
        let bee = ClipChannel(name: "Bee", nameLocalized: ["ar": "نحلة"])
        #expect(line([], false) == "Ay")
        #expect(line([bee], false) == "Ay and Bee")
        #expect(line([bee], true) == "نور ونحلة")
        #expect(line([ClipChannel(name: "Bee")], true) == "نور و Bee")
        #expect(line([bee, ClipChannel(name: "Sea")], false) == "Ay and 2 more")
        #expect(line([bee, ClipChannel(name: "Sea")], true) == "نور وقناتان أخريان")
    }

    @Test func enforcesFifteenMegabytePayloadCapAndBilingualCopy() {
        #expect(ClipInvocation.maxPayloadBytes == 15 * 1024 * 1024)
        let video = ClipVideo(id: "v1", title: "Tafsir", titleAr: "تفسير", category: "quran_tafsir")
        #expect(video.displayTitle(isArabic: true) == "تفسير")
        #expect(video.displayTitle(isArabic: false) == "Tafsir")

        let arCopy = ClipCopy.resolve(isArabic: true)
        let enCopy = ClipCopy.resolve(isArabic: false)
        #expect(arCopy.openPrompt.contains("مرئي"))
        #expect(!arCopy.openPrompt.contains("فيديو"))
        #expect(!arCopy.loadError.contains("فيديو"))
        #expect(!enCopy.getFullApp.isEmpty)
    }
}

/// Answers every request with one body, so the tests never use the network.
private final class StubbedAnswer: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var body = Data()

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let url = request.url,
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)
        else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.body)
        client?.urlProtocolDidFinishLoading(self)
    }
}
