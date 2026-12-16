#if os(iOS) || os(macOS)
    import AUNCoreBridge
    import AUNDesign
    import SwiftUI

    /// Toolbar ShareLink button sharing `alummahnow.link/v/<id>` (`AlUmmahNowApple#31`).
    public struct WatchShareButton: View {
        @Environment(\.l10n) private var l10n
        let url: URL

        public init(url: URL) {
            self.url = url
        }

        public init(environment: AppEnvironment, videoID: String, startSeconds: Int? = nil, language: AppLanguage = .en) {
            let fallback = environment.webBaseURL
                .appending(path: "/\(language.rawValue)/video")
                .appending(component: videoID)
            self.url =
                ShortLinks.shareURL(
                    for: .video(videoID), siteOrigin: environment.apiBaseURL, fallback: fallback,
                    language: language, isPrivate: false, startSeconds: startSeconds) ?? fallback
        }

        public var body: some View {
            ShareLink(item: url) {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Fanous.part(\.navIcon))
                    .accessibilityLabel(l10n("common.share"))
            }
            .accessibilityIdentifier("watch-share")
        }
    }

    public typealias NotificationBellButton = AUNDesign.NotificationBellButton
    public typealias NotificationsSheetView = AUNDesign.NotificationsSheetView
#endif
