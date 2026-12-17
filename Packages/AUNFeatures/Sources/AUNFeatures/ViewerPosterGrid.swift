import AUNCoreBridge
import AUNDesign
import SwiftUI

struct ViewerPosterGrid<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        #if os(tvOS)
            let minimum: CGFloat = 330
        #else
            let minimum: CGFloat = 220
        #endif
        LazyVGrid(columns: [GridItem(.adaptive(minimum: minimum), spacing: 16)], alignment: .leading, spacing: 20) {
            content()
        }
        .padding(.vertical, 8)
    }
}

struct ViewerPosterButton: View {
    let video: Video
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VideoCardContent(video: video)
        }
        #if os(tvOS)
            .buttonStyle(.card)
        #else
            .buttonStyle(VideoCardButtonStyle())
        #endif
        .accessibilityIdentifier("video-card-\(video.id)")
    }
}
