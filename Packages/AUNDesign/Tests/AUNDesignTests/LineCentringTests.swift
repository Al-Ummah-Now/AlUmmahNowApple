import AUNCoreBridge
import CoreText
import SwiftUI
import Testing

@testable import AUNDesign

/// `fanousFont` text sits at the centre of its line box, whose height it does not change. An exact line height alone
/// puts all the spare height under the letters (Apple #234). Each check draws the view and measures the letters.
@MainActor @Suite struct LineCentringTests {
    struct Case: CustomTestStringConvertible, Sendable {
        let theme: FanousThemeID
        let language: AppLanguage

        var arabic: Bool { language == .ar }
        /// Letters that rise and hang as most labels do.
        var word: String { arabic ? "المرئيات" : "Create" }
        var testDescription: String { "\(theme.rawValue) \(language.rawValue)" }

        static let all = FanousThemeID.allCases.flatMap { theme in
            [AppLanguage.en, .ar].map { Case(theme: theme, language: $0) }
        }
    }

    /// How far below the centre the letters may be, or above it.
    private static let tolerance: CGFloat = 1
    /// The roles of labels, fields and rows. The hero roles are for lone lines of 34 points and up.
    private static let labels: [FanousTextRole] = [.caption, .label, .body, .title, .headline, .tvBody]

    @Test(arguments: Case.all) func aLineIsCentredInItsBox(_ item: Case) throws {
        guard #available(iOS 26.0, macOS 26.0, tvOS 26.0, *) else { return }
        for role in Self.labels {
            let drawn = try #require(draw(item) { shown in Text(item.word).fanousFont(role).opacity(shown ? 1 : 0) })
            #expect(abs(drawn.offCentre) <= Self.tolerance, "\(role): \(drawn)")
            #expect(drawn.height == FanousTheme(item.theme, dark: true).lineBox(role), "\(role): \(drawn)")
        }
    }

    @Test(arguments: Case.all) func aButtonsLabelIsCentred(_ item: Case) throws {
        guard #available(iOS 26.0, macOS 26.0, tvOS 26.0, *) else { return }
        for kind in [FanousButtonStyle.Kind.primary, .secondary, .ghost] {
            let drawn = try #require(
                draw(item) { shown in
                    Button {
                    } label: {
                        Text(item.word).opacity(shown ? 1 : 0)
                    }
                    .buttonStyle(FanousButtonStyle(kind))
                })
            #expect(abs(drawn.offCentre) <= Self.tolerance, "\(kind): \(drawn)")
            #expect(drawn.height == 44, "\(kind): \(drawn)")
        }
    }

    /// An icon is level with its text in a `Label`, in a row that centres its views, and in one that aligns baselines.
    @Test(arguments: Case.all) func anIconIsLevelWithItsText(_ item: Case) throws {
        guard #available(iOS 26.0, macOS 26.0, tvOS 26.0, *) else { return }
        // A circle's middle is the middle of a capital beside it, in the system's own label.
        let icon = "circle.fill"
        let word = item.arabic ? item.word : "H"
        for role in [FanousTextRole.caption, .label, .body] {
            let rows: [(String, (_ icon: Double, _ text: Double) -> AnyView)] = [
                (
                    "button label",
                    { shownIcon, shownText in
                        AnyView(
                            Button {
                            } label: {
                                Label {
                                    Text(word).opacity(shownText)
                                } icon: {
                                    Image(systemName: icon).opacity(shownIcon)
                                }
                            }
                            .buttonStyle(FanousButtonStyle(.primary, textRole: role)))
                    }
                ),
                (
                    "label",
                    { shownIcon, shownText in
                        AnyView(
                            Label {
                                Text(word).opacity(shownText)
                            } icon: {
                                Image(systemName: icon).opacity(shownIcon)
                            }
                            .fanousFont(role))
                    }
                ),
                (
                    "label in styled text",
                    { shownIcon, shownText in
                        AnyView(
                            VStack {
                                Label {
                                    Text(word).opacity(shownText)
                                } icon: {
                                    Image(systemName: icon).opacity(shownIcon)
                                }
                                .fanousFont(role)
                            }
                            .fanousFont(.headline))
                    }
                ),
                (
                    "centred row",
                    { shownIcon, shownText in
                        AnyView(
                            HStack {
                                Image(systemName: icon).opacity(shownIcon)
                                Text(word).opacity(shownText)
                            }
                            .fanousFont(role))
                    }
                ),
                (
                    "baseline row",
                    { shownIcon, shownText in
                        AnyView(
                            HStack(alignment: .firstTextBaseline) {
                                Image(systemName: icon).opacity(shownIcon)
                                Text(word).fanousFont(role).opacity(shownText)
                            }
                            .fanousFont(role))
                    }
                ),
            ]
            for (name, row) in rows {
                let text = try #require(draw(item) { shown in row(0, shown ? 1 : 0) })
                let mark = try #require(draw(item) { shown in row(shown ? 1 : 0, 0) })
                // On one baseline Arabic hangs lower than the capital a system symbol is level with, Amiri the most.
                let apart = text.middle - mark.middle
                #expect(abs(apart) <= (item.arabic ? 2.5 : Self.tolerance), "\(name) \(role): \(text) \(mark)")
            }
        }
    }

    /// Two sizes side by side on one baseline still stand on it.
    @Test(arguments: Case.all) func alignedBaselinesStayAligned(_ item: Case) throws {
        guard #available(iOS 26.0, macOS 26.0, tvOS 26.0, *) else { return }
        func row(small: Double, large: Double) -> some View {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: "H").fanousFont(.caption).opacity(small)
                Text(verbatim: "H").fanousFont(.headline).opacity(large)
            }
        }
        let small = try #require(draw(item) { shown in row(small: shown ? 1 : 0, large: 0) })
        let large = try #require(draw(item) { shown in row(small: 0, large: shown ? 1 : 0) })
        #expect(abs(small.bottom - large.bottom) <= 0.5, "\(small) \(large)")
    }

    /// Lines stay one line box apart, and no letter or mark is cut: the deepest Arabic letters and marks are drawn whole.
    @Test(arguments: Case.all) func severalLinesKeepTheirSpacingAndTheirMarks(_ item: Case) throws {
        guard #available(iOS 26.0, macOS 26.0, tvOS 26.0, *) else { return }
        let line = item.arabic ? "حِجٍّ" : "Ágj"
        let theme = FanousTheme(item.theme, dark: true)
        let family = FanousTypeface.family(item.arabic ? theme.tokens.font.arabic : theme.tokens.font.latin)
        for role in Self.labels {
            let box = theme.lineBox(role)
            func lines(_ count: Int) throws -> Drawn {
                let text = Array(repeating: line, count: count).joined(separator: "\n")
                return try #require(
                    draw(item) { shown in Text(verbatim: text).fanousFont(role).opacity(shown ? 1 : 0).padding(30) })
            }
            let one = try lines(1)
            let three = try lines(3)
            #expect(three.height == one.height + 2 * box, "\(role): \(one) \(three)")
            #expect(abs(three.top - one.top) <= 0.5, "\(role): \(one) \(three)")
            #expect(abs(three.bottom - one.bottom - 2 * box) <= 0.5, "\(role): \(one) \(three)")
            let whole = glyphHeight(line, family: family, style: role.style(arabic: item.arabic))
            #expect(one.bottom - one.top >= whole - 1, "\(role): \(one), whole \(whole)")
        }
    }

    /// Larger text at the reader's Dynamic Type size grows its box and stays at its centre. The Mac has one size.
    @Test(arguments: Case.all) func largerTextStaysCentred(_ item: Case) throws {
        guard #available(iOS 26.0, macOS 26.0, tvOS 26.0, *) else { return }
        for size in [DynamicTypeSize.xSmall, .xxxLarge, .accessibility3] {
            let drawn = try #require(
                draw(item) { shown in Text(item.word).fanousFont(.body).opacity(shown ? 1 : 0).dynamicTypeSize(size) })
            #expect(abs(drawn.offCentre) <= 1.5, "\(size): \(drawn)")
            #if os(iOS)
                let box = FanousTheme(item.theme, dark: true).lineBox(.body)
                #expect(size == .xSmall ? drawn.height < box : drawn.height > box, "\(size): \(drawn)")
            #endif
        }
    }

    #if !os(tvOS)
        /// What is typed in a field and the placeholder before it are both at the field's centre.
        @Test(arguments: Case.all) func aFieldsTextAndPlaceholderAreCentred(_ item: Case) throws {
            guard #available(iOS 26.0, macOS 26.0, tvOS 26.0, *) else { return }
            for axis in [Axis.horizontal, .vertical] {
                func plain(_ text: String, _ prompt: String) -> some View {
                    TextField(
                        text: .constant(text), prompt: Text(verbatim: prompt).foregroundStyle(.white), axis: axis
                    ) { EmptyView() }
                    .textFieldStyle(.plain)
                }
                func field(_ text: String, _ prompt: String) -> some View {
                    plain(text, prompt)
                        .fanousFieldFont(.body, severalLines: axis == .vertical).frame(width: 200).padding(.vertical, 8)
                }
                let typed = try #require(drawHosted(item) { shown in field(shown ? item.word : " ", " ") })
                let prompt = try #require(drawHosted(item) { shown in field("", shown ? item.word : " ") })
                #expect(abs(typed.offCentre) <= 1.5, "\(axis) typed: \(typed)")
                #expect(abs(prompt.offCentre) <= 1.5, "\(axis) placeholder: \(prompt)")
                // Text around the field sets a line of its own, which the field does not take.
                let nested = try #require(
                    drawHosted(item) { shown in VStack { field("", shown ? item.word : " ") }.fanousFont(.headline) })
                #expect(abs(nested.offCentre) <= 1.5, "\(axis) in styled text: \(nested)")
                #if os(iOS)
                    // At least its line box, and no taller than with an exact line, where a field of several lines was up to
                    // 6 points taller than its box.
                    let exact = try #require(
                        drawHosted(item) { shown in
                            plain(shown ? item.word : " ", " ").fanousFont(.body).frame(width: 200).padding(.vertical, 8)
                        })
                    let box = FanousTheme(item.theme, dark: true).lineBox(.body) + 16
                    #expect(typed.height >= box - 0.5, "\(axis): \(typed), box \(box)")
                    #expect(typed.height <= exact.height + 1.5, "\(axis): \(typed), exact \(exact)")
                #endif
            }
        }
    #endif

    #if os(macOS)
        /// A label AppKit draws itself, as in a toolbar, is at its centre too. A borderless menu stands in for the toolbar.
        @Test(arguments: Case.all) func aLabelTheSystemDrawsIsCentred(_ item: Case) throws {
            guard #available(iOS 26.0, macOS 26.0, tvOS 26.0, *) else { return }
            let drawn = try #require(
                drawHosted(item) { shown in
                    Menu {
                        EmptyView()
                    } label: {
                        Text(shown ? item.word : " ").fanousToolbarFont(.label)
                    }
                    .menuStyle(.borderlessButton)
                    .frame(width: 120)
                })
            #expect(abs(drawn.offCentre) <= 1.5, "\(drawn)")
        }
    #endif

    /// The height of a line's own letters, from the font.
    private func glyphHeight(_ text: String, family: String?, style: FanousTypeStyle) -> CGFloat {
        FanousTypeface.register()
        let font =
            family.map {
                CTFontCreateWithFontDescriptor(
                    CTFontDescriptorCreateWithAttributes([kCTFontFamilyNameAttribute: $0] as CFDictionary), style.size, nil)
            } ?? CTFontCreateUIFontForLanguage(.system, style.size, nil)
        let line = CTLineCreateWithAttributedString(
            NSAttributedString(string: text, attributes: [.init(kCTFontAttributeName as String): font as Any]))
        return CTLineGetBoundsWithOptions(line, .useGlyphPathBounds).height
    }
}
