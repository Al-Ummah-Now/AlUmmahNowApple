import AUNCoreBridge
import SwiftUI

// Studio screens; tvOS has no Studio.
#if !os(tvOS)
    /// A checkbox row: thumbnail with its duration, number, title and badges. The whole row toggles.
    public struct SuggestionMemberRow: View {
        @Environment(\.l10n) private var l10n
        let member: SuggestionMember
        let ticked: Bool
        let number: Int?
        let detail: String?
        let toggle: () -> Void

        public init(member: SuggestionMember, ticked: Bool, number: Int?, detail: String?, toggle: @escaping () -> Void) {
            self.member = member
            self.ticked = ticked
            self.number = number
            self.detail = detail
            self.toggle = toggle
        }

        public var body: some View {
            Button(action: toggle) {
                HStack(alignment: .top, spacing: FanousScale.spacingSm) {
                    Image(systemName: ticked ? "checkmark.square.fill" : "square")
                        .font(.title3)
                        .foregroundStyle(ticked ? Fanous.primary : Fanous.textSecondary)
                    ThumbnailImage(url: member.thumbnailURL)
                        .frame(width: 96)
                        .overlay(alignment: .bottomTrailing) {
                            if let seconds = member.durationSeconds {
                                DurationBadge(DisplayFormat.duration(seconds, l10n.language)).padding(4)
                            }
                        }
                    VStack(alignment: .leading, spacing: 2) {
                        if let line = topLine {
                            Text(line).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                        }
                        Text(verbatim: title)
                            .fanousFont(.body)
                            .foregroundStyle(Fanous.textPrimary)
                            .lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                        badges
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(FanousScale.spacingSm)
                // Fills its grid cell, so the cards of one row are the same height.
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Fanous.surfaceRaised.opacity(0.6), in: RoundedRectangle(cornerRadius: 12))
                .overlay(alignment: .leading) {
                    if ticked { Rectangle().fill(Fanous.primary).frame(width: 3) }
                }
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(l10n(ticked ? "playlistSuggest.removeVideo" : "playlistSuggest.addVideo", title))
            .accessibilityValue(DisplayFormat.meta([topLine], l10n.language))
            .accessibilityAddTraits(ticked ? .isSelected : [])
            .accessibilityIdentifier("suggest.member.\(member.id)")
        }

        private var title: String {
            let other = l10n.language == .ar ? member.title.en : member.title.ar
            return member.title.value(for: l10n.language, fallback: other ?? "")
        }

        private var topLine: String? {
            let numberText = number.map {
                l10n("playlistSuggest.number", DisplayFormat.number($0, l10n.language, grouping: false))
            }
            let parts = [numberText, detail].compactMap { $0 }
            return parts.isEmpty ? nil : DisplayFormat.meta(parts, l10n.language)
        }

        @ViewBuilder private var badges: some View {
            let labels = badgeLabels
            if !labels.isEmpty {
                FlowRow(spacing: 4) {
                    ForEach(labels, id: \.self) { label in
                        Text(verbatim: label)
                            .fanousFont(.caption)
                            .foregroundStyle(Fanous.textSecondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Fanous.surface, in: RoundedRectangle(cornerRadius: 6))
                    }
                }
            }
        }

        private var badgeLabels: [String] {
            var labels: [String] = []
            switch member.visibility {
            case .private: labels.append(l10n("playlistSuggest.privateBadge"))
            case .unlisted: labels.append(l10n("playlistSuggest.unlistedBadge"))
            case .public: break
            }
            if member.isDraft { labels.append(l10n("playlistSuggest.draftBadge")) }
            if member.scheduledPublishAt != nil { labels.append(l10n("playlistSuggest.scheduledBadge")) }
            if member.isShort { labels.append(l10n("playlistSuggest.shortBadge")) }
            labels += member.playlists.map { l10n("playlistSuggest.inPlaylist", $0.title) }
            return labels
        }
    }

    /// Badges that wrap onto the next line instead of squeezing.
    struct FlowRow: Layout {
        var spacing: CGFloat

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            let rows = arrange(subviews, width: proposal.width ?? .infinity)
            let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
            let width = rows.map(\.width).max() ?? 0
            return CGSize(width: proposal.width ?? width, height: height)
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            var y = bounds.minY
            for row in arrange(subviews, width: bounds.width) {
                var x = bounds.minX
                for index in row.indices {
                    let size = subviews[index].sizeThatFits(.unspecified)
                    subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                    x += size.width + spacing
                }
                y += row.height + spacing
            }
        }

        private struct Row {
            var indices: [Int] = []
            var width: CGFloat = 0
            var height: CGFloat = 0
        }

        private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
            var rows: [Row] = [Row()]
            for index in subviews.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                let needed = rows[rows.count - 1].indices.isEmpty ? size.width : rows[rows.count - 1].width + spacing + size.width
                if needed > width, !rows[rows.count - 1].indices.isEmpty {
                    rows.append(Row())
                }
                var row = rows[rows.count - 1]
                row.width = row.indices.isEmpty ? size.width : row.width + spacing + size.width
                row.height = max(row.height, size.height)
                row.indices.append(index)
                rows[rows.count - 1] = row
            }
            return rows
        }
    }

    /// The Suggested rows at the top of Choose videos (D14). Hidden when there is nothing to suggest.
    public struct SuggestedVideosSection: View {
        @Environment(\.l10n) private var l10n
        private let model: SuggestedVideosModel
        private let selected: Set<String>
        private let toggle: (SuggestionMember) -> Void

        public init(model: SuggestedVideosModel, selected: Set<String>, toggle: @escaping (SuggestionMember) -> Void) {
            self.model = model
            self.selected = selected
            self.toggle = toggle
        }

        public var body: some View {
            // A stack, not a Group: a Group with no rows has no child to run the load on.
            VStack(alignment: .leading, spacing: 0) {
                if !model.items.isEmpty {
                    VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                        Label(l10n("playlistSuggest.pickerSuggested"), systemImage: "sparkles")
                            .fanousFont(.label).fontWeight(.semibold)
                            .foregroundStyle(Fanous.textPrimary)
                            .accessibilityAddTraits(.isHeader)
                        Text(l10n("playlistSuggest.pickerHelp"))
                            .fanousFont(.caption)
                            .foregroundStyle(Fanous.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        ForEach(model.items) { item in
                            SuggestionMemberRow(
                                member: item.video, ticked: selected.contains(item.id), number: item.number,
                                detail: reason(item.reason)
                            ) { toggle(item.video) }
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("suggest.picker")
                }
            }
            .task { await model.load() }
        }

        private func reason(_ reason: SuggestedVideoReason) -> String {
            switch reason {
            case .nextInSeries: l10n("playlistSuggest.reasonNext")
            case .missingInSeries: l10n("playlistSuggest.reasonMissing")
            case .related: l10n("playlistSuggest.reasonRelated")
            }
        }
    }
#endif
