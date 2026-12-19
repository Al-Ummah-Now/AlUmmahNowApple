#if os(iOS) || os(macOS)
    import AUNCoreBridge
    import AUNDesign
    import SwiftUI

    /// The chapters card: each row starts with its time (the leading edge, the right in Arabic) and seeks there.
    struct ChapterList: View {
        @Environment(\.l10n) private var l10n
        @Environment(\.fanous) private var theme
        let chapters: [Chapter]
        let seek: (Chapter) -> Void

        private var widestStart: String {
            chapters.map { DisplayFormat.duration($0.startTime, l10n.language) }.max { $0.count < $1.count } ?? ""
        }

        var body: some View {
            VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                Text(l10n("watch.chapters")).fanousFont(.label).fontWeight(.bold).foregroundStyle(Fanous.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                VStack(spacing: 0) {
                    ForEach(Array(chapters.enumerated()), id: \.element.id) { index, chapter in
                        if index > 0 { Rectangle().fill(Fanous.divider).frame(height: 1).padding(.horizontal, 12) }
                        Button {
                            seek(chapter)
                        } label: {
                            HStack(spacing: FanousScale.spacingMd) {
                                // Every badge is as wide as the longest start time, so the titles form one column.
                                ZStack {
                                    Text(widestStart).hidden()
                                    Text(DisplayFormat.duration(chapter.startTime, l10n.language))
                                }
                                .fanousFont(.caption)
                                .monospacedDigit()
                                .fontWeight(.semibold)
                                .foregroundStyle(Fanous.link)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .fanousMaterial(.control) { .rounded($0.sm) }
                                Text(chapter.displayTitle(l10n.language)).fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(ChapterRowStyle())
                        .accessibilityIdentifier("chapter-\(chapter.id)")
                    }
                }
                .clipShape(FanousShape.rounded(theme.radius.lg))
                .fanousMaterial(.card) { .rounded($0.lg) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// A chapter row takes the hover material while pressed.
    private struct ChapterRowStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label.background { if configuration.isPressed { FanousSurfaceKind(kind: .hover, shape: .rect) } }
        }
    }
#endif
