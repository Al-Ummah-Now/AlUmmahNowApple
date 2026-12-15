import AUNCoreBridge
import SwiftUI

// Studio screens; tvOS has no Studio.
#if !os(tvOS)
    /// Studio › Playlists › Suggested: one card per suggestion, reviewed and created in place.
    public struct PlaylistSuggestionsView: View {
        @Environment(\.l10n) private var l10n
        @Environment(\.dismiss) private var dismiss
        @State private var model: PlaylistSuggestionsModel
        @State private var width: CGFloat = 0
        private let showsClose: Bool
        private let openPlaylist: ((CreatedPlaylist) -> Void)?

        public init(
            model: PlaylistSuggestionsModel, showsClose: Bool = true, openPlaylist: ((CreatedPlaylist) -> Void)? = nil
        ) {
            _model = State(initialValue: model)
            self.showsClose = showsClose
            self.openPlaylist = openPlaylist
        }

        private var wide: Bool { width >= 640 }

        public var body: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: FanousScale.spacingMd) {
                    header
                    filter
                    notices
                    content
                }
                .padding(FanousScale.spacingLg)
                .frame(maxWidth: 1000, alignment: .leading)
                .frame(maxWidth: .infinity)
                .onGeometryChange(for: CGFloat.self) {
                    $0.size.width
                } action: {
                    width = $0
                }
            }
            .fanousPage()
            .navigationTitle(text("title"))
            .fanousHeaderBar()
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                if showsClose {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(text("close")) { dismiss() }.accessibilityIdentifier("suggest.close")
                    }
                }
            }
            .task { await model.load() }
            .task(id: model.job?.id) { await model.observeJob() }
            .environment(\.layoutDirection, l10n.language.isRTL ? .rightToLeft : .leftToRight)
        }

        // MARK: Header

        private var header: some View {
            let layout =
                wide
                ? AnyLayout(HStackLayout(alignment: .top, spacing: FanousScale.spacingMd))
                : AnyLayout(VStackLayout(alignment: .leading, spacing: FanousScale.spacingSm))
            return layout {
                VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
                    Text(text("intro"))
                        .fanousFont(.body)
                        .foregroundStyle(Fanous.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(lastChecked)
                        .fanousFont(.caption)
                        .foregroundStyle(Fanous.textSecondary)
                        .accessibilityIdentifier("suggest.lastChecked")
                }
                .frame(maxWidth: wide ? 620 : .infinity, alignment: .leading)
                if wide { Spacer(minLength: 0) }
                findButton
            }
        }

        private var lastChecked: String {
            guard let date = model.lastScannedAt else { return text("neverChecked") }
            // A scan that finished a moment ago never reads as "in 0 seconds".
            let now = Date.now
            return l10n("playlistSuggest.lastChecked", DisplayFormat.relative(min(date, now), to: now, l10n.language))
        }

        @ViewBuilder private var findButton: some View {
            if model.isScanning {
                HStack(spacing: FanousScale.spacingSm) {
                    ProgressView().controlSize(.small)
                    Text(text("searching")).fanousFont(.label).foregroundStyle(Fanous.textPrimary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.updatesFrequently)
                .accessibilityIdentifier("suggest.searching")
                .frame(minHeight: 44)
            } else {
                Button {
                    Task { await model.scan() }
                } label: {
                    Label(text("find"), systemImage: "arrow.triangle.2.circlepath")
                }
                .buttonStyle(FanousButtonStyle(.secondary))
                .disabled(model.isWorking)
                .accessibilityIdentifier("suggest.find")
            }
        }

        private var filter: some View {
            Picker(
                text("filterLabel"),
                selection: Binding(
                    get: { model.status },
                    set: { status in Task { await model.load(status: status) } })
            ) {
                Text(text("open")).tag(PlaylistSuggestionStatus.open)
                Text(text("dismissed")).tag(PlaylistSuggestionStatus.dismissed)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 320, alignment: .leading)
            .accessibilityIdentifier("suggest.filter")
        }

        // MARK: Notices and states

        @ViewBuilder private var notices: some View {
            if let created = model.created {
                FanousCard {
                    Text(l10n("playlistSuggest.created", displayTitle(created.title, fallback: "")))
                        .fanousFont(.body)
                        .foregroundStyle(Fanous.successText)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("suggest.created")
                } actions: {
                    if let openPlaylist {
                        Button(text("openPlaylist")) { openPlaylist(created) }
                            .buttonStyle(FanousButtonStyle(.secondary))
                            .accessibilityIdentifier("suggest.openPlaylist")
                    }
                }
            }
            if model.scanFailed {
                notice(text("scanFailed"), id: "suggest.scanFailed") { Task { await model.scan() } }
            }
            if model.errorCode == "stale_revision" {
                notice(text("stale"), id: "suggest.stale", retry: nil)
            } else if model.errorCode != nil, !model.items.isEmpty {
                notice(text("loadFailed"), id: "suggest.actionFailed") { Task { await model.load() } }
            }
        }

        private func notice(_ message: String, id: String, retry: (() -> Void)?) -> some View {
            FanousCard {
                Text(message)
                    .fanousFont(.body)
                    .foregroundStyle(Fanous.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(id)
            } actions: {
                if let retry {
                    Button(text("tryAgain"), action: retry).buttonStyle(FanousButtonStyle(.secondary))
                }
            }
        }

        @ViewBuilder private var content: some View {
            if model.isLoading && model.items.isEmpty {
                ForEach(0..<3, id: \.self) { _ in skeleton }
            } else if model.errorCode != nil && model.errorCode != "stale_revision" && model.items.isEmpty {
                FanousCard {
                    Text(text("loadFailed")).fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                        .accessibilityIdentifier("suggest.loadFailed")
                } actions: {
                    Button(text("tryAgain")) { Task { await model.load() } }
                        .buttonStyle(FanousButtonStyle(.primary))
                        .accessibilityIdentifier("suggest.retry")
                }
            } else if model.items.isEmpty {
                FanousCard {
                    if model.status == .open {
                        EmptyStateView(title: text("emptyTitle"), message: text("emptyBody"))
                    } else {
                        EmptyStateView(title: text("emptyDismissed"))
                    }
                }
                .accessibilityIdentifier("suggest.empty")
            } else {
                ForEach(model.items) { card($0) }
                if model.nextCursor != nil {
                    Button(text("loadMore")) { Task { await model.loadMore() } }
                        .buttonStyle(FanousButtonStyle(.secondary))
                        .disabled(model.isWorking)
                        .frame(maxWidth: .infinity)
                }
            }
        }

        private var skeleton: some View {
            FanousCard {
                HStack(alignment: .top, spacing: FanousScale.spacingMd) {
                    RoundedRectangle(cornerRadius: 12).fill(Fanous.surfaceRaised).frame(width: 120, height: 68)
                    VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                        RoundedRectangle(cornerRadius: 6).fill(Fanous.surfaceRaised).frame(width: 90, height: 14)
                        RoundedRectangle(cornerRadius: 6).fill(Fanous.surfaceRaised).frame(height: 18)
                    }
                }
            }
            .accessibilityHidden(true)
        }

        // MARK: Card

        private func card(_ summary: PlaylistSuggestionSummary) -> some View {
            let reviewing = model.reviewingID == summary.id
            return VStack(alignment: .leading, spacing: FanousScale.spacingMd) {
                let layout =
                    wide
                    ? AnyLayout(HStackLayout(alignment: .top, spacing: FanousScale.spacingMd))
                    : AnyLayout(VStackLayout(alignment: .leading, spacing: FanousScale.spacingSm))
                layout {
                    previews(summary)
                    VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
                        HStack(spacing: FanousScale.spacingSm) {
                            badge(text(summary.kind == .series ? "kindSeries" : "kindTopic"), strong: summary.kind == .series)
                            Text(meta(summary)).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                        }
                        titles(summary.title, fallback: summary.fallbackTitle)
                        cardActions(summary, reviewing: reviewing).padding(.top, FanousScale.spacingXs)
                    }
                }
                if reviewing {
                    if let draft = model.draft, draft.suggestion.id == summary.id {
                        DraftEditor(model: model, wide: wide)
                    } else {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                }
            }
            .padding(FanousScale.spacingLg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fanousMaterial(.card) { .rounded($0.xl) }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("suggest.card.\(summary.id)")
        }

        private func previews(_ summary: PlaylistSuggestionSummary) -> some View {
            let thumbs = Array(summary.previews.prefix(4))
            return Group {
                if wide {
                    LazyVGrid(columns: [GridItem(.fixed(84), spacing: 6), GridItem(.fixed(84), spacing: 6)], spacing: 6) {
                        ForEach(thumbs) { ThumbnailImage(url: $0.thumbnailURL) }
                    }
                    .frame(width: 174)
                } else {
                    HStack(spacing: 6) {
                        ForEach(thumbs) { ThumbnailImage(url: $0.thumbnailURL).frame(maxWidth: 96) }
                    }
                }
            }
            .accessibilityHidden(true)
        }

        private func meta(_ summary: PlaylistSuggestionSummary) -> String {
            let range = summary.numbers.map {
                l10n(
                    "playlistSuggest.numberRange", DisplayFormat.number($0.lowerBound, l10n.language),
                    DisplayFormat.number($0.upperBound, l10n.language))
            }
            return DisplayFormat.meta(
                [DisplayFormat.counted(summary.memberCount, "playlistSuggest.videos", l10n), range], l10n.language)
        }

        /// The title in the app's language, and the other language on its own line.
        @ViewBuilder private func titles(_ title: LocalizedText, fallback: String) -> some View {
            let primary = displayTitle(title, fallback: fallback)
            let other = l10n.language == .ar ? title.en : title.ar
            Text(verbatim: primary)
                .fanousFont(.title)
                .foregroundStyle(Fanous.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            if let other, !other.isEmpty, other != primary {
                Text(verbatim: other)
                    .fanousFont(.caption)
                    .foregroundStyle(Fanous.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }

        @ViewBuilder private func cardActions(_ summary: PlaylistSuggestionSummary, reviewing: Bool) -> some View {
            HStack(spacing: FanousScale.spacingSm) {
                if summary.dismissed || model.status == .dismissed {
                    Button(text("showAgain")) { Task { await model.restore(summary) } }
                        .buttonStyle(FanousButtonStyle(.secondary))
                        .accessibilityIdentifier("suggest.showAgain.\(summary.id)")
                } else {
                    Button(text(reviewing ? "hide" : "review")) { Task { await model.review(summary) } }
                        .buttonStyle(FanousButtonStyle(.primary))
                        .accessibilityIdentifier("suggest.review.\(summary.id)")
                    Button(text("notNow")) { Task { await model.dismiss(summary) } }
                        .buttonStyle(FanousButtonStyle(.ghost))
                        .accessibilityIdentifier("suggest.notNow.\(summary.id)")
                }
            }
            .disabled(model.isWorking)
        }

        private func displayTitle(_ title: LocalizedText, fallback: String) -> String {
            let other = l10n.language == .ar ? title.en : title.ar
            return title.value(for: l10n.language, fallback: other ?? fallback)
        }

        private func text(_ key: String) -> String { l10n("playlistSuggest." + key) }
    }

    @MainActor func suggestBadge(_ label: String, strong: Bool = false) -> some View {
        Text(label)
            .fanousFont(.caption)
            .fontWeight(.semibold)
            .foregroundStyle(strong ? Fanous.onPrimary : Fanous.textPrimary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(strong ? Fanous.primary : Fanous.surfaceRaised, in: Capsule())
            .overlay { Capsule().strokeBorder(Fanous.outline.opacity(strong ? 0 : 0.6), lineWidth: 1) }
    }

    extension PlaylistSuggestionsView {
        fileprivate func badge(_ label: String, strong: Bool) -> some View { suggestBadge(label, strong: strong) }
    }

    /// The review of one suggestion: names, visibility, the ordered members with their ticks, and Create playlist.
    private struct DraftEditor: View {
        @Environment(\.l10n) private var l10n
        @Bindable var model: PlaylistSuggestionsModel
        let wide: Bool

        var body: some View {
            if let draft = model.draft {
                VStack(alignment: .leading, spacing: FanousScale.spacingMd) {
                    Rectangle().fill(Fanous.divider).frame(height: 1).accessibilityHidden(true)
                    names
                    visibility
                    HStack {
                        Text(text("videosHeading")).fanousFont(.label).fontWeight(.semibold)
                            .foregroundStyle(Fanous.textPrimary)
                            .accessibilityAddTraits(.isHeader)
                        Spacer(minLength: FanousScale.spacingSm)
                        Button {
                            model.toggleAll()
                        } label: {
                            Label(text("selectAll"), systemImage: draft.allTicked ? "checkmark.square.fill" : "square")
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Fanous.textPrimary)
                        .accessibilityAddTraits(draft.allTicked ? .isSelected : [])
                        .accessibilityIdentifier("suggest.selectAll")
                    }
                    // A grid of rows, so both cards of a row take the taller one's height and line up at the top.
                    Grid(alignment: .topLeading, horizontalSpacing: FanousScale.spacingSm, verticalSpacing: FanousScale.spacingSm)
                    {
                        ForEach(rows(draft.suggestion.members), id: \.self) { pair in
                            GridRow(alignment: .top) {
                                ForEach(pair, id: \.self) { index in
                                    let member = draft.suggestion.members[index]
                                    SuggestionMemberRow(
                                        member: member, ticked: draft.ticked.contains(member.id), number: member.number,
                                        detail: nil
                                    ) { model.toggle(member) }
                                }
                                if pair.count < columns { Color.clear.gridCellUnsizedAxes([.horizontal, .vertical]) }
                            }
                        }
                    }
                    if draft.suggestion.moreCount > 0 {
                        Text(l10n("playlistSuggest.more", DisplayFormat.count(draft.suggestion.moreCount, l10n.language)))
                            .fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                    }
                    footer(draft)
                }
            }
        }

        private var names: some View {
            let layout =
                wide
                ? AnyLayout(HStackLayout(alignment: .top, spacing: FanousScale.spacingMd))
                : AnyLayout(VStackLayout(alignment: .leading, spacing: FanousScale.spacingSm))
            return layout {
                field(
                    "titleEn", text: Binding(get: { model.draft?.titleEN ?? "" }, set: { model.draft?.titleEN = $0 }),
                    arabic: false)
                field(
                    "titleAr", text: Binding(get: { model.draft?.titleAR ?? "" }, set: { model.draft?.titleAR = $0 }),
                    arabic: true)
            }
        }

        private func field(_ key: String, text value: Binding<String>, arabic: Bool) -> some View {
            VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
                Text(text(key)).fanousFont(.label).fontWeight(.semibold).foregroundStyle(Fanous.textPrimary)
                TextField(text(key), text: value, prompt: fanousPrompt(text(key)))
                    .textFieldStyle(.roundedBorder)
                    // The Arabic name reads right to left and the English one left to right, whatever the app's language.
                    .multilineTextAlignment(arabic ? .trailing : .leading)
                    .environment(\.layoutDirection, .leftToRight)
                    .accessibilityIdentifier("suggest.\(key)")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }

        private var columns: Int { wide ? 2 : 1 }

        /// Member indexes in rows of `columns`, in series order.
        private func rows(_ members: [SuggestionMember]) -> [[Int]] {
            stride(from: 0, to: members.count, by: columns).map { Array($0..<min($0 + columns, members.count)) }
        }

        private var visibility: some View {
            VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
                Text(text("visibility")).fanousFont(.label).fontWeight(.semibold).foregroundStyle(Fanous.textPrimary)
                Picker(
                    text("visibility"),
                    selection: Binding(get: { model.draft?.visibility ?? .public }, set: { model.draft?.visibility = $0 })
                ) {
                    ForEach(PlaylistVisibility.allCases, id: \.self) { Text(text($0.rawValue)).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 360, alignment: .leading)
                .accessibilityIdentifier("suggest.visibility")
            }
        }

        @ViewBuilder private func footer(_ draft: PlaylistSuggestionsModel.Draft) -> some View {
            VStack(alignment: .trailing, spacing: FanousScale.spacingXs) {
                if let problem = draft.problem {
                    Text(text(problem)).fanousFont(.caption).foregroundStyle(Fanous.errorText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("suggest.problem")
                }
                if model.createFailed {
                    Text(text("createFailed")).fanousFont(.caption).foregroundStyle(Fanous.errorText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("suggest.createFailed")
                }
                Button(
                    model.isWorking
                        ? text("creating")
                        : l10n("playlistSuggest.createCount", DisplayFormat.number(draft.ticked.count, l10n.language))
                ) {
                    Task { await model.create() }
                }
                .buttonStyle(FanousButtonStyle(.primary))
                .disabled(model.isWorking)
                .accessibilityIdentifier("suggest.create")
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }

        private func text(_ key: String) -> String { l10n("playlistSuggest." + key) }
    }
#endif
