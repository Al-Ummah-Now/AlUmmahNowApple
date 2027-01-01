import SwiftUI

/// The player's buttons under each other, and in as few lines side by side as needed where the height is short. The last
/// button stays at the lower outer corner. With a phone on its side they stand in one row. They keep their identity in
/// each form, so an open sheet stays open when the device is turned.
struct ShortColumn: Layout {
    let spacing: CGFloat
    var isRow = false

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
        let rows = isRow ? 1 : Self.rows(sizes.map(\.height), spacing: spacing, room: room)
        return stride(from: 0, to: sizes.count, by: rows).map { start in
            let places = start..<min(start + rows, sizes.count)
            return Line(
                places: places, width: sizes[places].map(\.width).max() ?? 0,
                height: sizes[places].map(\.height).reduce(0, +) + spacing * CGFloat(places.count - 1))
        }
    }
}

/// What stands over the video on a phone: the words, the buttons and the player's bar, in this order. Upright, the buttons
/// are a column beside the words. On its side they are at the top, `besideSearch` from the end.
struct ShortOverlay: Layout {
    let spacing: CGFloat
    let isOnItsSide: Bool
    let besideSearch: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 3 else { return }
        let (words, buttons, bar) = (subviews[0], subviews[1], subviews[2])
        let barSize = bar.sizeThatFits(.init(width: bounds.width, height: nil))
        bar.place(
            at: CGPoint(x: bounds.minX, y: bounds.maxY), anchor: .bottomLeading,
            proposal: .init(width: bounds.width, height: barSize.height))
        let floor = bounds.maxY - barSize.height
        let room = ProposedViewSize(width: nil, height: floor - bounds.minY)
        let size = buttons.sizeThatFits(room)
        let end = isOnItsSide ? bounds.maxX - besideSearch : bounds.maxX
        buttons.place(
            at: CGPoint(x: end, y: isOnItsSide ? bounds.minY : floor), anchor: isOnItsSide ? .topTrailing : .bottomTrailing,
            proposal: room)
        let top = isOnItsSide ? bounds.minY + size.height + spacing : bounds.minY
        let width = isOnItsSide ? bounds.width : bounds.width - size.width - spacing
        words.place(
            at: CGPoint(x: bounds.minX, y: floor), anchor: .bottomLeading,
            proposal: .init(width: max(0, width), height: max(0, floor - top)))
    }
}
