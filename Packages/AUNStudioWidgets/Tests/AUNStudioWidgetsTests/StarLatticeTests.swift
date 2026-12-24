import AUNDesign
import SwiftUI
import Testing
import WidgetKit

@testable import AUNStudioWidgets
@testable import AUNWidgetParts

/// The widgets' star pattern: one tile that runs on without gaps, in every box and both directions.
struct StarLatticeTests {
    private static let boxes: [CGSize] = [WidgetSize.small, .medium, .large].flatMap { [$0.box(), $0.box(small: true)] }

    private func close(_ a: CGPoint, _ b: CGPoint, _ limit: CGFloat = 0.0002) -> Bool { hypot(a.x - b.x, a.y - b.y) < limit }

    @Test func theTileIsTheSharedOne() {
        #expect(StarLattice.segments.count == 24)
        #expect(StarLattice.star.count == 16)
        // Two of the design's segments (tile.json), one of the star and one of the square between stars.
        for (from, to) in [
            (CGPoint(x: -0.35355, y: 0.35355), CGPoint(x: 0.07322, y: 0.17678)),
            (CGPoint(x: 0.35355, y: 0.64645), CGPoint(x: 0.41421, y: 0.5)),
        ] {
            #expect(StarLattice.segments.contains { close($0.0, from) && close($0.1, to) })
        }
        for point in [CGPoint(x: 0.5, y: 0), CGPoint(x: -0.35355, y: 0.35355), CGPoint(x: 0.10355, y: -0.25)] {
            #expect(StarLattice.star.contains { close($0, point) })
        }
    }

    /// A line that stops inside the pattern would be a gap: every end of the middle cell's lines meets another line, in its
    /// own cell or in the next.
    @Test func everyLineRunsOn() {
        let ends = (-1...1).flatMap { column in
            (-1...1).flatMap { row in
                StarLattice.segments.flatMap { [$0.0, $0.1] }.map { CGPoint(x: $0.x + CGFloat(column), y: $0.y + CGFloat(row)) }
            }
        }
        for end in StarLattice.segments.flatMap({ [$0.0, $0.1] }) {
            let meeting = ends.filter { close($0, end) }.count
            #expect(meeting >= 2 && meeting.isMultiple(of: 2), "\(end) meets \(meeting - 1)")
        }
    }

    /// Upright and level lines are what a plus is made of.
    @Test func noLineIsUprightOrLevel() {
        for (from, to) in StarLattice.segments {
            #expect(abs(from.x - to.x) > 0.05 && abs(from.y - to.y) > 0.05)
        }
    }

    @Test(arguments: boxes, [false, true])
    func theGridFillsTheBoxAndNoMore(_ box: CGSize, _ rtl: Bool) {
        let lattice = StarLattice(size: box, place: .corner(rtl: rtl))
        #expect(lattice.period >= 60 && lattice.period <= 104)
        let bounds = lattice.lines.boundingRect
        #expect(CGRect(origin: .zero, size: box).insetBy(dx: -1.4 * lattice.period, dy: -1.4 * lattice.period).contains(bounds))
        // Every cell of the grid that touches the box where the pattern can be seen is there.
        let corner = CGPoint(x: rtl ? 0 : box.width, y: 0)
        for x in stride(from: CGFloat(0), through: box.width, by: 7) {
            for y in stride(from: CGFloat(0), through: box.height, by: 7) where hypot(x - corner.x, y - corner.y) < lattice.reach
            {
                let half = lattice.period / 2 + 0.01
                #expect(lattice.centers.contains { abs($0.x - x) <= half && abs($0.y - y) <= half }, "nothing at \(x), \(y)")
            }
        }
        #expect(lattice.centers.count < 40)
    }

    @Test(arguments: boxes, [false, true])
    func aWholeStarIsInTheBox(_ box: CGSize, _ rtl: Bool) {
        let lattice = StarLattice(size: box, place: .corner(rtl: rtl))
        let inside = CGRect(origin: .zero, size: box).insetBy(dx: lattice.period / 2, dy: lattice.period / 2)
        #expect(lattice.centers.contains { inside.contains($0) })
    }

    @Test(arguments: boxes)
    func arabicIsTheMirrorImage(_ box: CGSize) {
        let left = StarLattice(size: box, place: .corner(rtl: true)).centers
        let right = StarLattice(size: box, place: .corner(rtl: false)).centers
        #expect(left.count == right.count)
        for center in right {
            #expect(left.contains { close($0, CGPoint(x: box.width - center.x, y: center.y), 0.001) })
        }
    }

    @Test func anEmptyBoxHasNoPattern() {
        #expect(StarLattice(size: .zero, place: .corner(rtl: false)).centers.isEmpty)
        #expect(StarLattice(size: .zero, place: .middle).lines.isEmpty)
    }

    @Test func onlyAPlainFullColourWidgetHasIt() {
        #expect(StarPattern.isShown(mode: .fullColor, contrast: .standard, reducesTransparency: false))
        #expect(!StarPattern.isShown(mode: .accented, contrast: .standard, reducesTransparency: false))
        #expect(!StarPattern.isShown(mode: .vibrant, contrast: .standard, reducesTransparency: false))
        #expect(!StarPattern.isShown(mode: .fullColor, contrast: .increased, reducesTransparency: false))
        #expect(!StarPattern.isShown(mode: .fullColor, contrast: .standard, reducesTransparency: true))
    }

    /// Wherever text lies the pattern gives way, and more of it with larger text.
    @Test func itIsQuieterBehindText() {
        for kind in StudioWidgetKind.allCases {
            for size in kind.sizes where !size.isAccessory {
                let quiet = PatternQuiet(kind: kind, size: size, scale: 1)
                #expect(quiet.foot >= 34)
                #expect(PatternQuiet(kind: kind, size: size, scale: 1.5).foot > quiet.foot)
            }
        }
        for kind in [StudioWidgetKind.views, .subscribers, .watchTime] {
            for size in [WidgetSize.small, .medium] {
                #expect(!PatternQuiet(kind: kind, size: size, scale: 1).areas.isEmpty)
            }
        }
    }
}
