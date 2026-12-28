import AUNBrand
import AVKit
import CoreMedia
import Foundation
import SwiftUI

#if os(iOS)
    import StoreKit
#endif

/// Language tag resolved from an App Clip invocation URL (`?lang=en|ar` or `/en/...`, `/ar/...`).
public enum ClipLanguage: String, Equatable, Sendable {
    case en
    case ar
}

/// Minimal public video payload decoded directly in the App Clip (`GET /api/videos/:id`)
/// without linking `AUNCoreBridge` or `AunCore` (`E22-D8`: keeps thinned clip well under 15 MB).
public struct ClipVideo: Equatable, Sendable {
    public var id: String
    public var title: String
    public var titleAr: String?
    public var channelName: String?
    public var channelNameLocalized: [String: String]
    public var category: String?
    public var playURL: URL?
    /// The other channels credited on it, in its own channel's order.
    public var collaborators: [ClipChannel] = []

    public init(
        id: String, title: String, titleAr: String? = nil, channelName: String? = nil,
        channelNameLocalized: [String: String] = [:], category: String? = nil, playURL: URL? = nil
    ) {
        self.id = id
        self.title = title
        self.titleAr = titleAr
        self.channelName = channelName
        self.channelNameLocalized = channelNameLocalized
        self.category = category
        self.playURL = playURL
    }

    public func displayTitle(isArabic: Bool) -> String {
        if isArabic, let ar = titleAr, !ar.isEmpty { return ar }
        return title
    }

    /// The channel's name in the page's language, else its plain name, as the app and the site show it.
    public func displayChannelName(isArabic: Bool) -> String? {
        [channelNameLocalized[isArabic ? "ar" : "en"], channelName].compactMap(\.self).first { !$0.isEmpty }
    }

    /// "A", "A and B" or "A and 3 more", as the app writes it (`CreditText`, whose package the clip does not link).
    public func creditLine(isArabic: Bool) -> String? {
        guard let owner = displayChannelName(isArabic: isArabic) else { return nil }
        guard let second = collaborators.first?.displayName(isArabic: isArabic) else { return owner }
        func isolated(_ name: String) -> String { "\u{2068}\(name)\u{2069}" }
        let others = collaborators.count
        let rest: String
        if isArabic {
            // swiftlint:disable:next display_format - the clip links no design package
            let number = others.formatted(.number.locale(Locale(identifier: "ar@numbers=arab")).grouping(.never))
            switch (others, others % 100) {
            case (1, _):
                let joins = second.unicodeScalars.first { $0.properties.isAlphabetic }.map {
                    (0x0600...0x06FF).contains($0.value)
                }
                rest = (joins == true ? "و" : "و ") + isolated(second)
            case (2, _): rest = "وقناتان أخريان"
            case (_, 3...10): rest = "و\(number) قنوات أخرى"
            default: rest = "و\(number) قناة أخرى"
            }
            return "\u{200F}" + isolated(owner) + " " + rest
        }
        rest = others == 1 ? "and " + isolated(second) : "and \(others) more"
        return isolated(owner) + " " + rest
    }
}

public struct ClipChannel: Decodable, Equatable, Sendable {
    public var name: String
    public var nameLocalized: [String: String]?

    public init(name: String, nameLocalized: [String: String]? = nil) {
        self.name = name
        self.nameLocalized = nameLocalized
    }

    func displayName(isArabic: Bool) -> String {
        nameLocalized?[isArabic ? "ar" : "en"].flatMap { $0.isEmpty ? nil : $0 } ?? name
    }
}

/// The `collaborators` of an answer. What can't be read is no credit, and never the end of the video it came with.
private struct ClipCredits: Decodable {
    let channels: [ClipChannel]
    init(from decoder: any Decoder) {
        channels = (try? decoder.singleValueContainer().decode([ClipChannel].self)) ?? []
    }
}

/// Fetches public video playback metadata over `URLSession` (`GET /api/videos/:id`).
public struct ClipVideoLoader: Sendable {
    public var apiBaseURL: URL
    private let session: URLSession

    public init(apiBaseURL: URL, session: URLSession = .shared) {
        self.apiBaseURL = apiBaseURL
        self.session = session
    }

    public static func fromMainBundle(_ bundle: Bundle = .main, session: URLSession = .shared) -> ClipVideoLoader {
        let qa = URL(string: "https://\(AppBrand.current.environments.qa.hosts.api)")!
        let url = (bundle.infoDictionary?["AUNAPIBaseURL"] as? String).flatMap(URL.init(string:)) ?? qa
        return ClipVideoLoader(apiBaseURL: url, session: session)
    }

    private struct Envelope: Decodable {
        var data: RawVideo?
        var video: RawVideo?
        var id: String?
        var title: String?
        var titleLocalized: [String: String]?
        var channelName: String?
        var channelNameLocalized: [String: String]?
        var category: String?
        var playUrl: String?
        var hlsUrl: String?
        var collaborators: ClipCredits?
    }

    private struct RawVideo: Decodable {
        var id: String
        var title: String?
        var titleLocalized: [String: String]?
        var channelName: String?
        var channelNameLocalized: [String: String]?
        var category: String?
        var playUrl: String?
        var hlsUrl: String?
        var collaborators: ClipCredits?
    }

    public func load(videoID: String) async throws -> ClipVideo {
        let url = apiBaseURL.appending(path: "/api/videos/\(videoID)")
        var req = URLRequest(url: url)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        let env = try JSONDecoder().decode(Envelope.self, from: data)
        if let raw = env.data ?? env.video {
            let play = (raw.playUrl ?? raw.hlsUrl).flatMap(URL.init(string:))
            var video = ClipVideo(
                id: raw.id, title: raw.title ?? "", titleAr: raw.titleLocalized?["ar"],
                channelName: raw.channelName, channelNameLocalized: raw.channelNameLocalized ?? [:], category: raw.category,
                playURL: play)
            video.collaborators = raw.collaborators?.channels ?? []
            return video
        }
        let play = (env.playUrl ?? env.hlsUrl).flatMap(URL.init(string:))
        var video = ClipVideo(
            id: env.id ?? videoID, title: env.title ?? "", titleAr: env.titleLocalized?["ar"],
            channelName: env.channelName, channelNameLocalized: env.channelNameLocalized ?? [:], category: env.category,
            playURL: play)
        video.collaborators = env.collaborators?.channels ?? []
        return video
    }
}

/// Resolved invocation target for the iOS App Clip (`E22-D8`: unauthenticated HLS video/Short playback
/// with optional `?t=` timestamp, zero tracking, and `SKOverlay` full-app install prompt).
public struct ClipInvocation: Equatable, Sendable {
    /// Maximum thinned App Clip payload budget enforced in CI (15 MB per Apple App Clip physical/QR limit).
    public static let maxPayloadBytes = 15 * 1024 * 1024

    private static let sites = [AppBrand.current.environments.production, AppBrand.current.environments.qa]
    private static let shortHosts = Set(sites.map(\.hosts.shortLinks))
    private static let allowedHosts = shortHosts.union(sites.map(\.hosts.web))

    public var videoID: String
    public var startSeconds: Int?
    public var language: ClipLanguage?

    public init(videoID: String, startSeconds: Int? = nil, language: ClipLanguage? = nil) {
        self.videoID = videoID
        self.startSeconds = startSeconds
        self.language = language
    }

    public static func resolve(_ url: URL) -> ClipInvocation? {
        guard url.scheme?.lowercased() == "https",
            let host = url.host(percentEncoded: false)?.lowercased(),
            allowedHosts.contains(host)
        else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let queryLang = items.first(where: { $0.name == "lang" })?.value.flatMap(ClipLanguage.init(rawValue:))
        let start = items.first(where: { $0.name == "t" })?.value.flatMap(Int.init).flatMap { $0 >= 1 ? $0 : nil }

        if shortHosts.contains(host) {
            guard parts.count == 2, ["v", "s"].contains(parts[0]), isSafeID(parts[1]) else { return nil }
            return ClipInvocation(videoID: parts[1], startSeconds: start, language: queryLang)
        }
        var rest = parts[...]
        var pathLang: ClipLanguage?
        if let first = rest.first, let parsed = ClipLanguage(rawValue: first) {
            pathLang = parsed
            rest = rest.dropFirst()
        }
        let segs = Array(rest)
        guard segs.count == 2, ["video", "watch", "shorts"].contains(segs[0]), isSafeID(segs[1]) else { return nil }
        return ClipInvocation(videoID: segs[1], startSeconds: start, language: pathLang ?? queryLang)
    }

    private static func isSafeID(_ raw: String) -> Bool {
        guard !raw.isEmpty, raw.count <= 64 else { return false }
        return raw.unicodeScalars.allSatisfy { scalar in
            CharacterSet.alphanumerics.contains(scalar) || scalar == "-" || scalar == "_"
        }
    }
}

/// Bilingual App Clip UI strings (`en` / `ar`) kept self-contained so the App Clip links zero Rust FFI.
public struct ClipCopy: Equatable, Sendable {
    public var openPrompt: String
    public var loadError: String
    public var getFullApp: String

    public static func resolve(isArabic: Bool) -> ClipCopy {
        let brand = AppBrand.current.name(arabic: isArabic)
        if isArabic {
            return ClipCopy(
                openPrompt: "افتح رابط مرئي مشترك من \(brand) للمشاهدة فورًا.",
                loadError: "تعذّر تحميل هذا المرئي.",
                getFullApp: "احصل على التطبيق الكامل"
            )
        }
        return ClipCopy(
            openPrompt: "Open a shared \(brand) video link to watch instantly.",
            loadError: "Could not load this video.",
            getFullApp: "Get the full app"
        )
    }
}

/// Lightweight App Clip root view (`<= 15 MB` budget).
public struct ViewerClipRootView: View {
    private static let accent: Color = {
        let rgb = Int(AppBrand.current.clipAccent.dropFirst(), radix: 16) ?? 0
        return Color(red: Double(rgb >> 16 & 0xFF) / 255, green: Double(rgb >> 8 & 0xFF) / 255, blue: Double(rgb & 0xFF) / 255)
    }()

    private let loader: ClipVideoLoader
    @State private var invocation: ClipInvocation?
    @State private var loadedVideo: ClipVideo?
    @State private var failed = false
    @State private var showAppOverlay = false
    @State private var avPlayer = AVPlayer()
    /// The link that was opened. iOS can end a clip and start it again from the App Switcher without its link.
    @SceneStorage("clip.link") private var openedLink: URL?

    public init(loader: ClipVideoLoader = .fromMainBundle(), initialURL: URL? = nil) {
        self.loader = loader
        _invocation = State(initialValue: initialURL.flatMap(ClipInvocation.resolve))
    }

    private var isArabic: Bool {
        if let lang = invocation?.language { return lang == .ar }
        return DeviceLanguage.isArabic()
    }

    private var copy: ClipCopy { ClipCopy.resolve(isArabic: isArabic) }

    public var body: some View {
        VStack(spacing: 16) {
            if let video = loadedVideo {
                VideoPlayer(player: avPlayer)
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .accessibilityIdentifier("clip-player")
                VStack(alignment: .leading, spacing: 8) {
                    Text(video.displayTitle(isArabic: isArabic))
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.primary)
                        .accessibilityIdentifier("clip-title")
                    if let channelName = video.creditLine(isArabic: isArabic) {
                        Text(channelName)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal)

                Button {
                    showAppOverlay = true
                } label: {
                    Text(copy.getFullApp)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(RoundedRectangle(cornerRadius: 12).fill(Self.accent))
                }
                .padding(.horizontal)
                .accessibilityIdentifier("clip-get-full-app")
                Spacer(minLength: 0)
            } else if failed {
                Text(copy.loadError)
                    .font(.body)
                    .foregroundStyle(.red)
                    .padding()
            } else if invocation != nil {
                ProgressView()
                    .padding()
            } else {
                Text(copy.openPrompt)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.layoutDirection, isArabic ? .rightToLeft : .leftToRight)
        .task(id: invocation) { await loadInvocation() }
        .onAppear { if invocation == nil, let openedLink { open(openedLink) } }
        .onDisappear { avPlayer.pause() }
        .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
            if let url = activity.webpageURL { open(url) }
        }
        .onOpenURL { url in open(url) }
        #if os(iOS)
            .appStoreOverlay(isPresented: $showAppOverlay) {
                SKOverlay.AppClipConfiguration(position: .bottom)
            }
        #endif
    }

    private func open(_ url: URL) {
        guard let resolved = ClipInvocation.resolve(url) else { return }
        openedLink = url
        invocation = resolved
    }

    private func loadInvocation() async {
        guard let invocation else { return }
        failed = false
        loadedVideo = nil
        avPlayer.replaceCurrentItem(with: nil)
        do {
            let video = try await loader.load(videoID: invocation.videoID)
            try Task.checkCancellation()
            guard let playURL = video.playURL else { throw URLError(.resourceUnavailable) }
            loadedVideo = video
            #if os(iOS)
                // Heard with the silent switch on, as in the app. Without it the video still plays.
                try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            #endif
            avPlayer.replaceCurrentItem(with: AVPlayerItem(url: playURL))
            if let start = invocation.startSeconds {
                await avPlayer.seek(to: CMTime(seconds: Double(start), preferredTimescale: 600))
            }
            avPlayer.play()
        } catch {
            // Another link opened meanwhile: its own load decides what is shown.
            if !Task.isCancelled { failed = true }
        }
    }
}
