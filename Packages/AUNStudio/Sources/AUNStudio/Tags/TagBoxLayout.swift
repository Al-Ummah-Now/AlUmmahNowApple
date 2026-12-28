import AUNDesign
import SwiftUI

/// Chips over as many lines as they need, then the text field beside the last one. The field takes the rest of that line,
/// and a line of its own once its text does not fit there. The last subview is that text, hidden, to measure it.
struct TagBoxLayout: Layout {
    /// The least room for typing beside a chip.
    private static let leastField: CGFloat = 96
    /// The caret, and what a text field keeps free around its text.
    private static let slack: CGFloat = 24
    private let spacing = FanousScale.spacingSm

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 320
        return CGSize(width: width, height: frames(subviews, width: width).map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, frame) in zip(subviews, frames(subviews, width: bounds.width)) {
            subview.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), anchor: .topLeading,
                proposal: ProposedViewSize(frame.size))
        }
        subviews.last?.place(at: bounds.origin, anchor: .topLeading, proposal: .unspecified)
    }

    /// Where the chips and the field go; not the measured text.
    private func frames(_ subviews: Subviews, width: CGFloat) -> [CGRect] {
        guard subviews.count > 1 else { return [] }
        let field = subviews[subviews.count - 2]
        let text = subviews[subviews.count - 1].sizeThatFits(.unspecified).width + Self.slack
        var frames: [CGRect] = []
        var next = CGPoint.zero
        var lineHeight: CGFloat = 0

        func startLine() {
            next = CGPoint(x: 0, y: next.y + lineHeight + spacing)
            lineHeight = 0
        }

        for chip in subviews.dropLast(2) {
            var size = chip.sizeThatFits(.unspecified)
            // A longer one ends in "…".
            if size.width > width { size = chip.sizeThatFits(ProposedViewSize(width: width, height: nil)) }
            size.width = min(size.width, width)
            if next.x > 0, next.x + size.width > width { startLine() }
            frames.append(CGRect(origin: next, size: size))
            next.x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
        if next.x > 0, width - next.x < max(Self.leastField, text) { startLine() }
        let room = width - next.x
        let height = field.sizeThatFits(ProposedViewSize(width: room, height: nil)).height
        frames.append(CGRect(origin: next, size: CGSize(width: room, height: height)))
        return frames
    }
}
