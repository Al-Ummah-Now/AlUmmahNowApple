#if os(macOS)
    import AppKit
    import SwiftUI
    import Testing

    @testable import AUNFeatures

    /// A name that fits is the one drawn, in a row as the channels under a video have it.
    @MainActor
    struct SteadyFitTests {
        private final class Drawn { var short = false }

        /// Behind the short text: placed only when that is the one drawn.
        private struct Mark: Layout {
            let drawn: Drawn

            func sizeThatFits(proposal: ProposedViewSize, subviews _: Subviews, cache _: inout ()) -> CGSize {
                proposal.replacingUnspecifiedDimensions()
            }

            func placeSubviews(in _: CGRect, proposal _: ProposedViewSize, subviews _: Subviews, cache _: inout ()) {
                MainActor.assumeIsolated { drawn.short = true }
            }
        }

        private struct Line: View {
            let name: String
            let size: CGFloat
            let drawn: Drawn

            private var names: some View {
                HStack(spacing: 10) {
                    Color.clear.frame(width: 61.2, height: 36)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: "الأمة الآن")
                        SteadyFit {
                            ViewThatFits(in: .horizontal) {
                                Text(verbatim: name).lineLimit(1)
                                Text(verbatim: "وقناة أخرى").background { Mark(drawn: drawn) { Color.clear } }
                            }
                        }
                    }
                    .font(.system(size: size))
                }
                .frame(minHeight: 44)
            }

            var body: some View {
                HStack(spacing: 10) {
                    Button {
                    } label: {
                        names
                    }
                    .buttonStyle(.plain)
                    .frame(minWidth: 0, idealWidth: 190, maxWidth: .infinity, alignment: .leading)
                    Text(verbatim: "اشترك").fixedSize()
                }
                .environment(\.layoutDirection, .rightToLeft)
            }
        }

        private func drawsShort(_ name: String, size: CGFloat, width: CGFloat) -> Bool {
            let drawn = Drawn()
            let view = NSHostingView(rootView: Line(name: name, size: size, drawn: drawn).frame(width: width))
            view.frame = NSRect(x: 0, y: 0, width: width, height: 80)
            view.layoutSubtreeIfNeeded()
            return drawn.short
        }

        @Test(arguments: ["\u{200F}و\u{2068}حلقة تدارس القرآن\u{2069}", "and Quran Study Circle"])
        func aNameThatFitsStays(name: String) {
            for size in stride(from: 10.0, through: 20.0, by: 0.25) {
                #expect(!drawsShort(name, size: size, width: 400), "at \(size)")
            }
            #expect(drawsShort(name, size: 20, width: 200))
        }
    }
#endif
