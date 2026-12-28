import AUNCoreBridge
import AUNDesign
import SwiftUI

/// The channel of a video in the viewer's language: the video's own name in that language, else the channel
/// profile's, else the default name (the web's `channelLabel`). An English default never shows over an Arabic name.
enum ChannelLabel {
    static func name(_ video: Video, profile: ViewerChannelProfile? = nil, _ language: AppLanguage) -> String {
        if let own = video.channelNameLocalized?.text(for: language) { return own }
        if let own = profile?.nameLocalized?.text(for: language) { return own }
        let fallback = video.displayChannelName(language)?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let fallback, !fallback.isEmpty { return fallback }
        return profile?.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    /// The first character of the name, for a channel without a logo; "?" when it has no name.
    static func initial(_ name: String) -> String {
        name.first.map { String($0).uppercased() } ?? "?"
    }
}

/// The channel's logo in a circle, or its initial when it has none (never a stock silhouette).
struct ChannelAvatar: View {
    let url: URL?
    let name: String
    var size: CGFloat = 40
    /// How much of its leading side another picture lies over: the letter stands in the part that shows.
    var covered: CGFloat = 0

    var body: some View {
        Group {
            if let url {
                ThumbnailImage(url: url, corners: 0, aspectRatio: 1)
            } else {
                Text(ChannelLabel.initial(name))
                    .font(.system(size: size * 0.45, weight: .semibold))
                    .foregroundStyle(Fanous.textSecondary)
                    .padding(.leading, covered)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Fanous.initialFill)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }
}
