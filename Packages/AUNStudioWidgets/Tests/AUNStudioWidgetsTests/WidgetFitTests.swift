import AUNCoreBridge
import AUNDesign
import SwiftUI
import Testing

@testable import AUNStudioWidgets
@testable import AUNWidgetParts

/// Larger text takes lines out of a widget; it never makes text smaller than it is at the default size, and never leaves
/// the box.
struct WidgetFitTests {
    @Test(arguments: WidgetTextRole.allCases, [1.0, 1.12, 1.35, 1.65])
    func textNeverGetsSmallerThanAtTheDefaultSize(_ role: WidgetTextRole, _ scale: Double) {
        #expect(role.size(scale) >= role.size)
        guard scale > 1 else { return }
        for smallest in [0.5, 0.6, 0.8, 0.85] {
            #expect(role.size(scale) * role.shrink(smallest, scale) >= role.size - 0.001)
        }
    }

    @Test func fewerCountriesStillAddUp() {
        func row(_ key: String, _ views: Int) -> AudienceStats.Row { .init(key: key, views: views, share: Double(views) / 100) }
        let audience = WidgetAudience(
            readAt: testNow, totalViews: 100,
            countries: [row("EG", 40), row("SA", 25), row("GB", 15), row("ID", 12), row("other", 8)], devices: [])
        #expect(audience.topCountries(6) == audience.countries)
        for count in 1...4 {
            let rows = audience.topCountries(count)
            #expect(rows.count == count)
            #expect(rows.last?.key == AudienceStats.otherKey)
            #expect(rows.reduce(0) { $0 + $1.views } == 100)
            #expect(abs(rows.reduce(0) { $0 + $1.share } - 1) < 0.001)
        }
        #expect(audience.topCountries(3).map(\.views) == [40, 25, 35])
        let few = WidgetAudience(readAt: testNow, totalViews: 65, countries: [row("EG", 40), row("SA", 25)], devices: [])
        #expect(few.topCountries(3) == few.countries)
    }

    /// Every piece of text is copied several times while a widget is built, on a stack that is 1 MB on an iPhone.
    @MainActor @Test func aPieceOfTextIsSmall() {
        #expect(MemoryLayout.size(ofValue: Text(verbatim: "1").widgetText(.note)) < 512)
        #expect(MemoryLayout<WidgetFigure>.size < 2048)
        #expect(MemoryLayout<WidgetChart>.size < 512)
    }

    @MainActor @Test(arguments: AppLanguage.allCases, [1.0, 1.12, 1.35, 1.65])
    func everyWidgetStaysInItsBox(_ language: AppLanguage, _ scale: Double) {
        let snapshot = WidgetSamples.snapshot(language: language, several: true, now: testNow)
        for kind in StudioWidgetKind.allCases {
            for size in kind.sizes where !size.isAccessory {
                for small in [false, true] {
                    let box = CGSize(width: size.box(small: small).width - 32, height: size.box(small: small).height - 32)
                    var widget = StudioWidgetView(need: WidgetNeed(kind: kind), size: size, snapshot: snapshot, now: testNow) {
                        _ in
                        nil
                    }
                    widget.textScale = scale
                    let renderer = ImageRenderer(content: widget.environment(\.hasWidgetLinks, false))
                    renderer.proposedSize = ProposedViewSize(box)
                    var drawn = CGSize.zero
                    renderer.render { size, _ in drawn = size }
                    // The system's margin around the box is 16 points, and the smallest iPhone may use 4 of them.
                    #expect(
                        drawn.width <= box.width + 4 && drawn.height <= box.height + 4,
                        "\(kind.name) \(size.rawValue)\(small ? ", smallest iPhone" : ""): \(drawn) in \(box)")
                }
            }
        }
    }
}
