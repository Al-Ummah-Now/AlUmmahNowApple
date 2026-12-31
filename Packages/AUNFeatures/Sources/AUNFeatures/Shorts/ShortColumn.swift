import SwiftUI

/// The player's buttons under each other, and in as few lines side by side as needed where the height is short, such as on
/// a phone on its side. The last button stays at the lower outer corner. The buttons keep their identity when the lines
/// change, so an open sheet stays open when the device is turned.
struct ShortColumn: Layout {
    let spacing: CGFloat

    /// How many buttons stand in each line, with these heights and this much room.
    static func rows(_ heights: [CGFloat], spacing: CGFloat, room: CGFloat) -> Int {
        guard heights.count > 1 else { return max(1, heights.count) }
        for lines in 1..<heights.count {
            let rows = (heights.count + lines - 1) / lines
            let fits = stride(from: 0, to: heights.count, by: rows).allSatisfy { start in
                let line = heights[start..<min(start + rows, heights.count)]
                return line.reduce(0, +) + spacing * CGFloat(line.count - 1) <= room
            }
            if fits { return rows }
        }
        return 1
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let lines = lines(subviews, room: proposal.height ?? .infinity)
        return CGSize(
            width: lines.map(\.width).reduce(0, +) + spacing * CGFloat(max(0, lines.count - 1)),
            height: lines.map(\.height).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for line in lines(subviews, room: bounds.height + 0.5) {
            var y = bounds.maxY - line.height
            for index in line.places {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x + line.width / 2, y: y), anchor: .top, proposal: .unspecified)
                y += size.height + spacing
            }
            x += line.width + spacing
        }
    }

    private struct Line {
        let places: Range<Int>
        let width: CGFloat
        let height: CGFloat
    }

    private func lines(_ subviews: Subviews, room: CGFloat) -> [Line] {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let rows = Self.rows(sizes.map(\.height), spacing: spacing, room: room)
        return stride(from: 0, to: sizes.count, by: rows).map { start in
            let places = start..<min(start + rows, sizes.count)
            return Line(
                places: places, width: sizes[places].map(\.width).max() ?? 0,
                height: sizes[places].map(\.height).reduce(0, +) + spacing * CGFloat(places.count - 1))
        }
    }
}
