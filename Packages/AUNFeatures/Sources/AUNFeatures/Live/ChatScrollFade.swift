import SwiftUI

extension View {
    /// The chat's top edge once it is scrolled away from the top: the newest message sits at the bottom, so the
    /// oldest one still in view is often only partly there. It fades out under the pinned message instead of ending
    /// in a hard cut through a line of text. At the top nothing fades, so the first message is whole and clear.
    func chatTopFade() -> some View {
        modifier(ChatTopFade())
    }
}

private struct ChatTopFade: ViewModifier {
    /// About one line of chat text: a line cut at the edge fades out within it.
    private static let height: CGFloat = 32
    @State private var isScrolled = false

    func body(content: Content) -> some View {
        if #available(iOS 18, macOS 15, tvOS 18, *) {
            content
                .onScrollGeometryChange(for: Bool.self) { geometry in
                    geometry.contentOffset.y + geometry.contentInsets.top > 1
                } action: { _, scrolled in
                    isScrolled = scrolled
                }
                .mask {
                    VStack(spacing: 0) {
                        LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                            .frame(height: isScrolled ? Self.height : 0)
                        Color.black
                    }
                }
        } else {
            content
        }
    }
}
