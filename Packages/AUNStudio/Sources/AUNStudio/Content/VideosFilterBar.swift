import AUNCoreBridge
import AUNDesign
import SwiftUI

/// Names of the Videos filters and their choices, shared by the Filter menu, the chips and the phone sheet.
@MainActor
struct VideoFilterText {
    let l10n: L10n
    let model: ContentModel

    func name(_ key: VideoFilters.Key) -> String { l10n("studio.filter.\(key.rawValue)") }

    /// A list's name with its count once the summary has loaded ("Drafts (1)"); Recently deleted has none.
    func list(_ list: ContentList) -> String {
        Self.counted(name(of: list), model.count(of: list), language: l10n.language)
    }

    func name(of list: ContentList) -> String {
        switch list {
        case .all: l10n("studio.filter.any")
        case .status(let status): l10n("studio.tab.\(status.rawValue)")
        case .needsAttention: l10n("studio.tab.needs_attention")
        case .trash: l10n("studio.deleted.title")
        }
    }

    static func counted(_ name: String, _ count: Int?, language: AppLanguage) -> String {
        count.map { "\(name) (\(DisplayFormat.number($0, language)))" } ?? name
    }

    func value(_ key: VideoFilters.Key, _ value: String) -> String {
        let number = { (minutes: Int) in DisplayFormat.number(minutes, l10n.language) }
        if value.isEmpty || value == "all" { return l10n("studio.filter.any") }
        switch key {
        case .visibility: return l10n("visibility.\(value)")
        case .type: return l10n("studio.filter.type.\(value)")
        case .duration:
            switch ContentDuration(rawValue: value) {
            case .short: return l10n("studio.filter.duration.short", number(ContentDuration.mediumMinutes))
            case .medium:
                return l10n(
                    "studio.filter.duration.medium", number(ContentDuration.mediumMinutes), number(ContentDuration.longMinutes))
            default: return l10n("studio.filter.duration.long", number(ContentDuration.longMinutes))
            }
        case .uploaded: return l10n("studio.filter.uploaded.\(value)")
        case .category: return l10n("category.\(value)")
        // Each language named in its own language, as on the web.
        case .language:
            return value == "en" || value == "ar" ? l10n("language.\(value)") : l10n("studio.filter.language.\(value)")
        case .duplicates: return Self.counted(name(key), model.summary.duplicates, language: l10n.language)
        case .hasTitleSuggestion: return name(key)
        }
    }

    /// A set filter's chip: "Visibility: Private", or a yes/no filter's own name.
    func chip(_ key: VideoFilters.Key) -> String {
        VideoFilters.isToggle(key) ? name(key) : l10n("studio.filter.chip", name(key), value(key, model.filters.value(key)))
    }

    /// "Status: Drafts", without the count the menu shows.
    var statusChip: String { l10n("studio.filter.chip", l10n("studio.filter.status"), name(of: model.list)) }
}

/// Studio Videos' one filter bar (VIDEO-FILTERS.md §1, owner 2026-12-15: not crowded). iPad and Mac: one row with
/// the Filter menu, a chip for each filter that is set, Clear all while anything is, and Sort apart at the end. The
/// search is the screen's own search field. iPhone: one Filters (n) button; status, filters and sort are in its sheet,
/// and no chips show on the page.
struct VideosFilterBar<Trailing: View>: View {
    @Environment(\.l10n) private var l10n
    @Bindable var model: ContentModel
    let compact: Bool
    @Binding var showingSheet: Bool
    @ViewBuilder let trailing: () -> Trailing

    private var text: VideoFilterText { VideoFilterText(l10n: l10n, model: model) }

    var body: some View {
        HStack(alignment: .center, spacing: FanousScale.spacingSm) {
            if compact {
                filtersButton
                Spacer(minLength: 0)
            } else {
                // One line with up to three chips; past that it wraps (VIDEO-FILTERS.md §1), Sort stays at the end.
                FlowLayout(spacing: FanousScale.spacingSm) {
                    filterMenu.fixedSize()
                    chips
                    if model.hasAnythingToClear {
                        Button(l10n("studio.filter.clearAll")) { model.clearAll() }
                            .buttonStyle(.plain)
                            .foregroundStyle(Fanous.link)
                            .frame(minHeight: 36)
                            .padding(.horizontal, FanousScale.spacingSm)
                            .fixedSize()
                            .accessibilityIdentifier("filter-clear")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                sortMenu.fixedSize()
            }
            trailing()
        }
        .fanousFont(.label)
        .padding(.horizontal, FanousScale.spacingLg)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(l10n("studio.filter.bar"))
        .accessibilityIdentifier("content-filter-bar")
    }

    // MARK: iPad and Mac

    private var filterMenu: some View {
        Menu {
            statusItems
            ForEach(model.offeredFilters.filter { !VideoFilters.isToggle($0) }, id: \.self) { key in
                Menu(text.name(key)) { valueItems(key) }
                    .accessibilityIdentifier("filter-\(key.rawValue)")
            }
            Divider()
            ForEach(model.offeredFilters.filter(VideoFilters.isToggle), id: \.self) { key in
                choice(text.value(key, "true"), selected: model.filters.value(key) == "true", id: "filter-\(key.rawValue)") {
                    model.choose(key, "true")
                }
            }
        } label: {
            Label(l10n("studio.filter.add"), systemImage: "line.3.horizontal.decrease")
        }
        .menuIndicator(.hidden)
        .accessibilityLabel(l10n("studio.filter.addMore"))
        .accessibilityIdentifier("filter-menu")
    }

    private var statusItems: some View {
        Menu(l10n("studio.filter.status")) {
            ForEach(model.lists, id: \.self) { list in
                if list == .trash || list == .needsAttention { Divider() }
                choice(text.list(list), selected: model.list == list, id: "status-\(list.id)") { model.choose(list) }
            }
        }
        .accessibilityIdentifier("filter-status")
    }

    @ViewBuilder private func valueItems(_ key: VideoFilters.Key) -> some View {
        ForEach(VideoFilters.values(key), id: \.self) { value in
            choice(
                text.value(key, value), selected: model.filters.value(key) == value,
                id: "filter-\(key.rawValue)-\(value.isEmpty ? "all" : value)"
            ) { model.choose(key, value) }
        }
    }

    /// A menu item with a leading check on the chosen value; choosing it again sets the filter back to All.
    private func choice(_ title: String, selected: Bool, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if selected { Label(title, systemImage: "checkmark") } else { Text(title) }
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(id)
    }

    /// A chip per set filter: its text reopens the filter's choices, its × removes only that filter.
    @ViewBuilder private var chips: some View {
        if model.statusIsSet {
            FilterChip(
                title: text.statusChip, removeLabel: l10n("studio.filter.remove", text.statusChip), id: "chip-status",
                onRemove: { model.list = model.defaultList }
            ) { statusItems }
        }
        if model.list != .trash {
            ForEach(model.activeFilters, id: \.self) { key in
                FilterChip(
                    title: text.chip(key), removeLabel: l10n("studio.filter.remove", text.chip(key)), id: "chip-\(key.rawValue)",
                    onRemove: { model.filters.clear(key) }
                ) {
                    if !VideoFilters.isToggle(key) { valueItems(key) }
                }
            }
        }
    }

    private var sortMenu: some View {
        Menu {
            ForEach(ContentSort.allCases, id: \.self) { sort in
                choice(l10n("studio.sort.\(sort.rawValue)"), selected: model.sort == sort, id: "sort-\(sort.rawValue)") {
                    model.sort = sort
                }
            }
        } label: {
            Label(l10n("studio.sort.\(model.sort.rawValue)"), systemImage: "arrow.up.arrow.down")
                .foregroundStyle(Fanous.textSecondary)
        }
        .menuIndicator(.hidden)
        .accessibilityLabel(l10n("studio.content.sort"))
        .accessibilityValue(l10n("studio.sort.\(model.sort.rawValue)"))
        .accessibilityIdentifier("content-sort")
    }

    // MARK: iPhone

    private var filtersButton: some View {
        let count = model.setCount
        let title =
            count > 0
            ? l10n("studio.filter.expandActive", DisplayFormat.number(count, l10n.language)) : l10n("studio.filter.expand")
        return Button {
            showingSheet = true
        } label: {
            Label(title, systemImage: "line.3.horizontal.decrease")
                .lineLimit(1)
                .fixedSize()
                .fontWeight(count > 0 ? .semibold : .regular)
                .foregroundStyle(Fanous.textPrimary)
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background { FilterSetBackground(isSet: count > 0) }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("content-filters")
    }
}

/// The look of a set filter (VIDEO-FILTERS.md "Selected state"): the control surface with a 2-point primary edge and
/// a light primary tint; unset, a plain outline.
struct FilterSetBackground: View {
    let isSet: Bool

    var body: some View {
        if isSet {
            Capsule().fill(Fanous.primary.opacity(0.14))
                .overlay(Capsule().strokeBorder(Fanous.primary, lineWidth: 2))
        } else {
            Capsule().strokeBorder(Fanous.outline, lineWidth: 1)
        }
    }
}

/// A set filter: its name and value reopen its choices, × removes it.
struct FilterChip<Choices: View>: View {
    let title: String
    let removeLabel: String
    let id: String
    let onRemove: () -> Void
    @ViewBuilder let choices: () -> Choices

    var body: some View {
        HStack(spacing: 2) {
            Menu {
                choices()
            } label: {
                Text(title).fontWeight(.semibold).foregroundStyle(Fanous.textPrimary).lineLimit(1)
                    .padding(.leading, 12)
            }
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
            .fixedSize()
            Button(action: onRemove) {
                Image(systemName: "xmark").font(.caption.weight(.semibold)).foregroundStyle(Fanous.textPrimary)
                    .frame(width: 30, height: 30)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(removeLabel)
            .accessibilityIdentifier("\(id)-remove")
            .padding(.trailing, 4)
        }
        .frame(minHeight: 36)
        .background { FilterSetBackground(isSet: true) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(id)
    }
}

/// The phone's one Filters sheet (VIDEO-FILTERS.md §6): Status with counts, each filter, the yes/no filters, then
/// Sort. Each choice is a pill that applies at once, chosen pills filled; tapping a chosen one sets it back to All.
struct VideosFilterSheet: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.dismiss) private var dismiss
    @Bindable var model: ContentModel

    private var text: VideoFilterText { VideoFilterText(l10n: l10n, model: model) }

    var body: some View {
        // Its own title in the theme's text colour: a navigation bar title in a sheet took the header's colour.
        VStack(spacing: 0) {
            Text(title).fanousFont(.title).fontWeight(.semibold).foregroundStyle(Fanous.textPrimary)
                .frame(maxWidth: .infinity)
                .padding(.top, FanousScale.spacingLg)
                .padding(.bottom, FanousScale.spacingSm)
                .accessibilityAddTraits(.isHeader)
            ScrollView {
                VStack(alignment: .leading, spacing: FanousScale.spacingLg) {
                    group(l10n("studio.filter.status"), id: "status") {
                        ForEach(model.lists, id: \.self) { list in
                            StatusChip(title: text.list(list), selected: model.list == list) { model.choose(list) }
                                .accessibilityIdentifier("sheet-status-\(list.id)")
                        }
                    }
                    if model.list != .trash {
                        ForEach(model.offeredFilters.filter { !VideoFilters.isToggle($0) }, id: \.self) { key in
                            group(text.name(key), id: key.rawValue) {
                                ForEach(VideoFilters.values(key), id: \.self) { value in
                                    StatusChip(title: text.value(key, value), selected: model.filters.value(key) == value) {
                                        model.choose(key, value)
                                    }
                                    .accessibilityIdentifier("sheet-\(key.rawValue)-\(value.isEmpty ? "all" : value)")
                                }
                            }
                        }
                        FlowLayout {
                            ForEach(model.offeredFilters.filter(VideoFilters.isToggle), id: \.self) { key in
                                StatusChip(title: text.value(key, "true"), selected: model.filters.value(key) == "true") {
                                    model.choose(key, "true")
                                }
                                .accessibilityIdentifier("sheet-\(key.rawValue)")
                            }
                        }
                        group(l10n("studio.content.sort"), id: "sort") {
                            ForEach(ContentSort.allCases, id: \.self) { sort in
                                // Sort always has a value: choosing the chosen one leaves it.
                                StatusChip(title: l10n("studio.sort.\(sort.rawValue)"), selected: model.sort == sort) {
                                    model.sort = sort
                                }
                                .accessibilityIdentifier("sheet-sort-\(sort.rawValue)")
                            }
                        }
                    }
                }
                .padding(FanousScale.spacingLg)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .safeAreaInset(edge: .bottom) {
                HStack {
                    Button(l10n("studio.filter.clearAll")) { model.clearAll() }
                        .buttonStyle(FanousButtonStyle(.ghost))
                        .disabled(!model.hasAnythingToClear)
                        .accessibilityIdentifier("sheet-clear")
                    Spacer()
                    Button(l10n("studio.filter.done")) { dismiss() }
                        .buttonStyle(FanousButtonStyle(.primary))
                        .accessibilityIdentifier("sheet-done")
                }
                .padding(FanousScale.spacingLg)
                .background(Fanous.surfaceRaised)
            }
        }
        .fanousPage()
        // A container: an identifier on a plain stack would replace its buttons' own.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("content-filter-sheet")
    }

    private var title: String {
        model.setCount > 0
            ? "\(l10n("studio.filter.expand")) (\(DisplayFormat.number(model.setCount, l10n.language)))"
            : l10n("studio.filter.expand")
    }

    private func group<Content: View>(_ title: String, id: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
            Text(title).fanousFont(.label).fontWeight(.semibold).foregroundStyle(Fanous.textPrimary)
                .accessibilityAddTraits(.isHeader)
            FlowLayout { content() }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sheet-group-\(id)")
    }
}

/// A row's Needs attention reasons, most blocking first: each a small chip that opens where it is fixed.
struct AttentionChips: View {
    @Environment(\.l10n) private var l10n
    let video: StudioVideo
    let open: (StudioAttentionReason) -> Void

    var body: some View {
        // A plain row: a row has a few reasons at most, and a flow layout inside a list row gets too little width.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: FanousScale.spacingXs) { reasons }
            VStack(alignment: .leading, spacing: FanousScale.spacingXs) { reasons }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(l10n("studio.attention.label"))
    }

    @ViewBuilder private var reasons: some View {
        ForEach(video.attention, id: \.self) { reason in
            Button {
                open(reason)
            } label: {
                // Not a Label: inside a list row a Label takes the row's icon layout and squeezes its title.
                HStack(spacing: 4) {
                    Image(systemName: icon(reason)).accessibilityHidden(true)
                    Text(l10n("studio.attention.\(reason.rawValue)"))
                }
                .fanousFont(.caption)
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(blocking(reason) ? Fanous.errorText : Fanous.textPrimary)
                .padding(.horizontal, 10)
                .frame(minHeight: 28)
                .background(Capsule().strokeBorder(Fanous.outline, lineWidth: 1))
                .contentShape(Capsule())
            }
            .buttonStyle(.borderless)
            .accessibilityHint(l10n("studio.attention.opens"))
            .accessibilityIdentifier("attention-\(video.id)-\(reason.rawValue)")
        }
    }

    /// Reasons that keep the video from playing: in the error colour.
    private func blocking(_ reason: StudioAttentionReason) -> Bool {
        [.failed, .notApproved, .stuck, .delivery].contains(reason)
    }

    private func icon(_ reason: StudioAttentionReason) -> String {
        switch reason {
        case .failed, .stuck, .delivery: "exclamationmark.triangle"
        case .notApproved: "hand.raised"
        case .captionFailed: "captions.bubble"
        case .placeholderTitle: "character.cursor.ibeam"
        case .missingThumbnail, .thumbnailMismatch: "photo"
        case .duplicate: "square.on.square"
        }
    }
}
