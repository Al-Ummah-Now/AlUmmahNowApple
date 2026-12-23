import XCTest

/// The review rule "every frame ends on whole content", checked on the accessibility tree of the frame just taken.
/// A frame has a top edge (the bottom of the navigation bar or window toolbar, or of the iPhone watch page's pinned
/// player) and a bottom edge (the top of the tab bar, else the bottom of the screen or window). No text may cross either
/// edge, and the last line above the bottom edge keeps a clear gap. A video card may run past the bottom of an iPhone or iPad screen or under the tab bar, as a
/// scrolling page does, but never through the title on its art or the title and meta under it. On the Mac the window
/// bottom is a crop, so a video card is in the frame whole or not at all, and a Studio content card whole with its
/// border and shadow. The daily chart draws its axis labels inside one element, so the whole chart counts as text.
enum FrameEdges {
    /// The clear gap above the bottom edge, in points.
    static let gap: CGFloat = 8

    /// A Studio content card (`content-card-*`, its row and Edit button): the card is drawn 6 points beyond the
    /// element at the top and bottom (the list row's inset less the card's own), and its shadow reaches 10 points below.
    static let cardOutset: CGFloat = 6
    static let cardShadow: CGFloat = 10

    /// The daily chart's blank band above its top value label.
    static let chartTopPadding: CGFloat = 12

    /// The blank padding above and below a Mac sidebar row's line (FanousSidebarRow), which is part of the button.
    static let sidebarRowPadding: CGFloat = 6

    struct Reading {
        var cuts: [String] = []
        var layout: [String] = []
    }

    @MainActor
    static func read(_ app: XCUIApplication) -> Reading {
        #if os(tvOS)
            return Reading()
        #else
            // The frame is the front window on the Mac (StoreScreenshot captures only it), the screen elsewhere.
            #if os(macOS)
                let source: XCUIElement = app.windows.firstMatch
                let crop = true
            #else
                let source: XCUIElement = app
                let crop = false
            #endif
            guard let root = try? source.snapshot() else { return Reading(cuts: [], layout: ["no snapshot"]) }
            let window = root.frame
            var top = window.minY
            var bottom = window.maxY
            var items: [XCUIElementSnapshot] = []
            collect(root, into: &items, top: &top, bottom: &bottom, window: window)
            var reading = Reading()
            reading.layout.append("window \(text(window)) top \(Int(top)) bottom \(Int(bottom))")
            for item in items {
                let frame = item.frame
                guard frame.width >= 1, frame.height >= 1, frame.maxX > window.minX + 1, frame.minX < window.maxX - 1
                else { continue }
                // The layout lists the page beyond the edges too: what an edge would cut at another height or offset.
                let what = "\(item.elementType.rawValue) \(item.identifier.isEmpty ? "-" : item.identifier) «\(item.label)»"
                reading.layout.append("\(text(frame)) \(what)")
                guard frame.maxY > top, frame.minY < bottom else { continue }
                for edge in crossings(item, top: top, bottom: bottom, crop: crop) {
                    reading.cuts.append("\(edge) edge: \(what) at \(text(frame))")
                }
            }
            return reading
        #endif
    }

    /// Which edges the element is cut by.
    private static func crossings(_ item: XCUIElementSnapshot, top: CGFloat, bottom: CGFloat, crop: Bool) -> [String] {
        if item.identifier.hasPrefix("content-card-") {
            // Only the Mac crops a card; on iPhone and iPad it scrolls under the tab bar, and its lines are checked.
            return crop ? contentCard(item.frame, top: top, bottom: bottom) : []
        }
        if item.identifier == "analytics-chart" { return chart(item.frame, top: top, bottom: bottom) }
        if isVideoCard(item) { return videoCard(item.frame, top: top, bottom: bottom, crop: crop) }
        // A tall button that is not a card is a picture (the player): only its own text would count, and it has none.
        if item.elementType == .button, item.frame.height > 60 { return [] }
        // A row whose lines are their own elements is checked line by line, through them.
        if item.children.contains(where: { isText($0.elementType) }) { return [] }
        // A Mac sidebar row is a button with padding round its line: only the line shows text, so only it can be cut.
        let isSidebarRow = crop && item.identifier.hasPrefix("section-")
        let frame = isSidebarRow ? item.frame.insetBy(dx: 0, dy: sidebarRowPadding) : item.frame
        return line(frame, top: top, bottom: bottom, crop: crop)
    }

    /// A Studio content card on the Mac: whole with its border and shadow, or not at all.
    private static func contentCard(_ frame: CGRect, top: CGFloat, bottom: CGFloat) -> [String] {
        let card = (top: frame.minY - cardOutset, bottom: frame.maxY + cardOutset)
        var edges: [String] = []
        if card.top < top, card.bottom > top + 3 { edges.append("top") }
        if card.top < bottom, card.bottom + cardShadow > bottom { edges.append("bottom") }
        return edges
    }

    /// The daily chart, with axis labels at its top and bottom: on screen whole, with the gap, or not at all.
    private static func chart(_ frame: CGRect, top: CGFloat, bottom: CGFloat) -> [String] {
        var edges: [String] = []
        if frame.minY + chartTopPadding < top, frame.maxY > top + 3 { edges.append("top") }
        if frame.minY < bottom, frame.maxY > bottom - gap { edges.append("bottom") }
        return edges
    }

    /// Text on a video card: the title drawn on the art (measured on the fixture art: its glyphs, Arabic marks
    /// included, sit between 5% and 33% of the art's height), the duration badge at the art's bottom, and the title and
    /// meta under the art. Elsewhere the art is picture only, which may pass under a bar.
    private static func videoCard(_ frame: CGRect, top: CGFloat, bottom: CGFloat, crop: Bool) -> [String] {
        let art = min(frame.width * 9 / 16, frame.height)
        let bands = [(frame.minY + art * 0.05, frame.minY + art * 0.33), (frame.minY + art * 0.85, frame.maxY)]
        var edges: [String] = []
        if bands.contains(where: { $0.0 < top && $0.1 > top + 3 }) { edges.append("top") }
        if crop {
            if frame.minY < bottom, frame.maxY > bottom - gap { edges.append("bottom") }
        } else if bands.contains(where: { $0.0 < bottom && $0.1 > bottom - gap }) {
            edges.append("bottom")
        }
        return edges
    }

    /// One line of text. A line box takes in its leading, about a fifth of one line's height (at most 6 points) at
    /// each end, and the leading shows no glyph: a line wholly under the tab bar but for its leading is hidden, not
    /// cut, and the gap above the bottom edge is measured from the last glyphs. On the Mac the bottom edge is a crop,
    /// not a bar: Arabic marks (the tanween of «صوتًا») reach into the leading, so a line whose box starts above the
    /// crop shows and is cut.
    static func line(_ frame: CGRect, top: CGFloat, bottom: CGFloat, crop: Bool) -> [String] {
        let leading = max(3, min(frame.height, 30) * 0.2)
        var edges: [String] = []
        if frame.minY < top, frame.maxY > top + 3 { edges.append("top") }
        if frame.minY < bottom - (crop ? 0 : leading), frame.maxY - leading > bottom - gap { edges.append("bottom") }
        return edges
    }

    #if !os(tvOS)
        /// Text-bearing elements of the page, and the edges the bars set. Bars (and everything in them) are not page
        /// content: a navigation bar or toolbar at the top sets the top edge, a tab bar at the bottom the bottom edge.
        /// `clip` is the band the enclosing scroll views show: text scrolled wholly out of it (under a fixed player
        /// above the scroll view, say) is not drawn, so it cannot be cut, though the tree still reports its frame.
        private static func collect(
            _ node: XCUIElementSnapshot, into items: inout [XCUIElementSnapshot], top: inout CGFloat,
            bottom: inout CGFloat, window: CGRect, clip: CGRect = .infinite
        ) {
            if setsEdge(node, top: &top, bottom: &bottom, window: window) { return }
            let shown = node.frame.maxY > clip.minY && node.frame.minY < clip.maxY
            switch node.elementType {
            case let type where isText(type):
                if shown { items.append(node) }
                if isVideoCard(node) { return }
            default:
                // A content card is checked whole, then line by line through its children; the chart has none.
                if node.identifier.hasPrefix("content-card-"), shown { items.append(node) }
                if node.identifier == "analytics-chart" {
                    if shown { items.append(node) }
                    return
                }
            }
            var inner = clip
            if node.elementType == .scrollView, node.frame.height > 0 { inner = clip.intersection(node.frame) }
            for child in node.children {
                collect(child, into: &items, top: &top, bottom: &bottom, window: window, clip: inner)
            }
        }

        /// Bars and what stands for one: they set the page's top or bottom edge and are not page content. True for those.
        private static func setsEdge(
            _ node: XCUIElementSnapshot, top: inout CGFloat, bottom: inout CGFloat, window: CGRect
        ) -> Bool {
            switch node.elementType {
            case .navigationBar, .toolbar:
                // Only a bar on screen at the top: other tabs keep their (hidden) navigation bars in the tree.
                let bar = node.frame
                if bar.minY < window.minY + 120, bar.maxY < window.midY, bar.height > 0 { top = max(top, bar.maxY) }
            case _ where node.elementType == .keyboard || node.identifier == "SystemInputAssistantView":
                // Content ends at the keyboard while typing. Its keys are system controls drawn above the tab bar.
                if node.frame.height > 0, node.frame.minY > window.minY {
                    bottom = min(bottom, node.frame.minY)
                }
            case _ where node.identifier == "watch-pinned-player":
                // The iPhone watch page's player and controls stay at the top while the page scrolls under them.
                if node.frame.minY < window.minY + 120, node.frame.height > 0 { top = max(top, node.frame.maxY) }
            case .tabBar:
                if node.frame.minY > window.midY { bottom = min(bottom, node.frame.minY) }
            case .statusBar, .menuBar, .scrollBar:
                break
            default:
                return false
            }
            return true
        }
    #endif

    /// Elements that draw text of their own.
    private static func isText(_ type: XCUIElement.ElementType) -> Bool {
        [.staticText, .button, .link, .textField, .searchField, .checkBox, .popUpButton, .slider].contains(type)
    }

    /// A video card (a rail's or Up next's: art with its title on it, then the title and meta under it), or the home
    /// hero's art.
    private static func isVideoCard(_ node: XCUIElementSnapshot) -> Bool {
        node.identifier.hasPrefix("video-card-") || node.identifier.hasPrefix("up-next-")
            || (node.identifier == "home-hero" && node.elementType == .button)
    }

    private static func text(_ rect: CGRect) -> String {
        "y \(Int(rect.minY.rounded()))–\(Int(rect.maxY.rounded())) x \(Int(rect.minX.rounded()))–\(Int(rect.maxX.rounded()))"
    }
}
