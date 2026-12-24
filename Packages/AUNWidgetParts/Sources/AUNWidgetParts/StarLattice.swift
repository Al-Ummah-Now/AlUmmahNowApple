import SwiftUI
import os

/// The lines and stars of the widgets' pattern for one size: an eight-pointed star in every cell of a square grid, its
/// lines running on into the next cells. The Android and Windows widgets draw the same tile.
public struct StarLattice: Sendable {
    public enum Place: Hashable, Sendable {
        /// Fades out of the top corner on the trailing side.
        case corner(rtl: Bool)
        /// Around a star in the middle, for the art of a video without a picture.
        case middle
    }

    /// The side of one cell. Everything else is a share of it.
    let period: CGFloat
    /// The middle of the star the grid starts from.
    let anchor: CGPoint
    /// How far from the corner the pattern is gone.
    let reach: CGFloat
    let centers: [CGPoint]
    /// The middle lines of the bands, as one path. They are never drawn themselves (`StarPattern`).
    let lines: Path
    let stars: Path

    /// A band's outer and inner width: what is between them is seen, as two fine lines.
    var band: (outer: CGFloat, inner: CGFloat) { (period * 4.6 / 104, period * 2.8 / 104) }

    init(size: CGSize, place: Place) {
        let side = min(size.width, size.height)
        let corner: CGPoint
        switch place {
        case .corner(let rtl):
            // Large widgets keep the medium one's look with more stars instead of larger ones.
            period = min(104, max(44, side * 0.464))
            // A square widget is too narrow for a second star beside the first, so the first one is whole.
            let isSquare = size.width < size.height * 1.2 && side < 200
            let inset = isSquare ? CGPoint(x: 0.54, y: 0.54) : CGPoint(x: 44.0 / 104, y: 40.0 / 104)
            anchor = CGPoint(x: rtl ? inset.x * period : size.width - inset.x * period, y: inset.y * period)
            reach = min(period * 310 / 104, max(size.width, 1))
            corner = CGPoint(x: rtl ? 0 : size.width, y: 0)
        case .middle:
            period = min(104, max(44, side * 0.6))
            anchor = CGPoint(x: size.width / 2, y: size.height / 2)
            reach = hypot(size.width, size.height)
            corner = anchor
        }
        centers = Self.centers(size: size, anchor: anchor, period: period, corner: corner, reach: reach)
        lines = Path { [centers, period] path in
            for center in centers {
                for (from, to) in Self.segments {
                    path.move(to: Self.point(from, center, period))
                    path.addLine(to: Self.point(to, center, period))
                }
            }
        }
        stars = Path { [centers, period] path in
            for center in centers {
                path.addLines(Self.star.map { Self.point($0, center, period) })
                path.closeSubpath()
            }
        }
    }

    /// The cells that can be seen: they touch the box and begin within reach of the corner.
    private static func centers(size: CGSize, anchor: CGPoint, period: CGFloat, corner: CGPoint, reach: CGFloat) -> [CGPoint] {
        guard size.width > 0, size.height > 0 else { return [] }
        // A cell's lines go up to 0.65 of the period from its middle.
        let far = period * 0.7
        func steps(_ start: CGFloat, _ length: CGFloat) -> ClosedRange<Int> {
            Int(((-far - start) / period).rounded(.up))...Int(((length + far - start) / period).rounded(.down))
        }
        return steps(anchor.x, size.width).flatMap { column in
            steps(anchor.y, size.height).map { row in
                CGPoint(x: anchor.x + CGFloat(column) * period, y: anchor.y + CGFloat(row) * period)
            }
        }
        .filter { hypot($0.x - corner.x, $0.y - corner.y) < reach + period }
    }

    private static func point(_ unit: CGPoint, _ center: CGPoint, _ period: CGFloat) -> CGPoint {
        CGPoint(x: center.x + unit.x * period, y: center.y + unit.y * period)
    }

    // MARK: The tile

    /// One cell in units of the period, around its star's middle: polygons in contact on octagons and the squares between
    /// them, with a contact angle of 67.5 degrees.
    static let segments: [(CGPoint, CGPoint)] = {
        let near = 0.07322
        let mid = 0.17678
        let edge = 0.35355
        // Each of the star's eight points sends two lines across it.
        let star: [(CGPoint, CGPoint)] = (0..<4).flatMap { turn in
            [
                ((0.5, 0), (near, mid)), ((0.5, 0), (near, -mid)), ((edge, edge), (-near, mid)), ((edge, edge), (mid, -near)),
            ].map { (from: (Double, Double), to: (Double, Double)) in (turned(from, turn), turned(to, turn)) }
        }
        // The square between four stars.
        let square: [(CGPoint, CGPoint)] = (0..<4).flatMap { turn in
            [((0.14645, 0.14645), (0, 0.08579)), ((0.14645, 0.14645), (0.08579, 0))]
                .map { (from: (Double, Double), to: (Double, Double)) in (between(from, turn), between(to, turn)) }
        }
        return star + square
    }()

    /// The outline of the eight-pointed star.
    static let star: [CGPoint] = (0..<4).flatMap { turn in
        [(0.5, 0), (0.25, 0.10355), (0.35355, 0.35355), (0.10355, 0.25)].map { turned($0, turn) }
    }

    /// Quarter turns around the cell's middle.
    private static func turned(_ point: (Double, Double), _ turns: Int) -> CGPoint {
        (0..<turns).reduce(CGPoint(x: point.0, y: point.1)) { point, _ in CGPoint(x: -point.y, y: point.x) }
    }

    private static func between(_ point: (Double, Double), _ turns: Int) -> CGPoint {
        let turned = turned(point, turns)
        return CGPoint(x: turned.x + 0.5, y: turned.y + 0.5)
    }

    // MARK: Once per size

    private struct Key: Hashable {
        let width: CGFloat
        let height: CGFloat
        let place: Place
    }

    private static let made = OSAllocatedUnfairLock(initialState: [Key: StarLattice]())

    /// A timeline draws the same few sizes again and again.
    static func of(_ size: CGSize, _ place: Place) -> StarLattice {
        made.withLock { made in
            let key = Key(width: size.width, height: size.height, place: place)
            if let lattice = made[key] { return lattice }
            let lattice = StarLattice(size: size, place: place)
            if made.count >= 24 { made.removeAll() }
            made[key] = lattice
            return lattice
        }
    }
}
