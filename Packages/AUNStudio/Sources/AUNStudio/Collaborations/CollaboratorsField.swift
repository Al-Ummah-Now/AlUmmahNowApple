import AUNAccount
import AUNCoreBridge
import AUNDesign
import SwiftUI

#if os(iOS)
    import UIKit
#else
    import AppKit
#endif

/// The channels named on a video, as rows of a form: search, then each channel with its state, who sees the analytics and
/// its order. Nothing is sent before the page's own Save.
struct CollaboratorsField: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.collaboratorsScroll) private var scroll
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var model: CollaboratorsModel
    /// A video made for kids names its channels without links.
    var isForKids = false
    /// Two buttons may ask first; a form row holds no sheet of its own.
    @State private var removing: CollaboratorRow?

    var body: some View {
        Section {
            heading.id(CollaboratorsAnchor.field(ObjectIdentifier(model)))
            switch model.phase {
            case .loading: TeamLoading(text: l10n("common.loading"))
            case .failed: TeamLoadFailure(key: "studio.collab.loadFailed") { Task { await model.load() } }
            case .hidden: EmptyView()
            case .ready:
                if let notice = model.notice {
                    TeamNotice(text: l10n(notice.key), isError: notice.isError, identifier: "collab-message")
                }
                picker
                ForEach(model.rows) { row in
                    CollaboratorRowView(model: model, row: row) { remove(row) }
                }
                if !notes.isEmpty {
                    VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
                        ForEach(notes, id: \.self) { Text(l10n($0)) }
                    }
                    .fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                }
            }
        }
        .studioRows()
        .sheet(item: $removing) { row in
            ConfirmSheet(
                title: l10n("studio.collab.removeTitle", DisplayFormat.isolate(row.channel.displayName(l10n.language))),
                message: l10n("studio.collab.removeBody"), actionTitle: l10n("studio.collab.remove")
            ) { model.remove(row.id) }
        }
    }

    private var notes: [String] {
        var notes: [String] = []
        if model.rows.count > 1 { notes.append("studio.collab.orderHelp") }
        if isForKids, !model.rows.isEmpty { notes.append("studio.collab.fieldKids") }
        return notes
    }

    /// Only a channel viewers already see needs a question; the rest is undone by adding it again.
    private func remove(_ row: CollaboratorRow) {
        if row.state == .accepted { removing = row } else { model.remove(row.id) }
    }

    private func number(_ value: Int) -> String { DisplayFormat.number(value, l10n.language) }

    private var heading: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
            HStack(alignment: .firstTextBaseline) {
                Text(l10n("studio.collab.field")).fanousFont(.title).foregroundStyle(Fanous.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("collab-field")
                Spacer(minLength: FanousScale.spacingSm)
                if model.phase == .ready {
                    Text(l10n("studio.collab.count", number(model.used), number(model.limit))).fanousFont(.label)
                        .foregroundStyle(Fanous.textSecondary)
                        .accessibilityIdentifier("collab-count")
                }
            }
            Text(l10n("studio.collab.fieldHelp")).fanousFont(.label).foregroundStyle(Fanous.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Search

    @ViewBuilder private var picker: some View {
        if model.isFull {
            Text(l10n("studio.collab.limitReached", number(model.limit))).fanousFont(.body)
                .foregroundStyle(Fanous.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("collab-full")
        } else {
            HStack(spacing: FanousScale.spacingSm) {
                Image(systemName: "magnifyingglass").foregroundStyle(Fanous.textSecondary).accessibilityHidden(true)
                TextField(l10n("studio.collab.search"), text: $model.query, prompt: fanousPrompt(l10n("studio.collab.search")))
                    .textFieldStyle(.plain)
                    .autocorrectionDisabled()
                    #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .fanousFieldAlignment()
                    #else
                        // A Mac form writes a field's label beside it and its text at the far end
                        .labelsHidden()
                        .multilineTextAlignment(.leading)
                    #endif
                    .accessibilityIdentifier("collab-search")
            }
            .padding(.horizontal, FanousScale.spacingMd)
            .frame(minHeight: 44)
            .background(Fanous.part(\.formInputBg), in: FanousShape.rounded(10))
            .task(id: model.query) { await model.find() }
            .id(CollaboratorsAnchor.search(ObjectIdentifier(model)))
            #if os(iOS)
                // The keyboard covers what is under the field it was opened for: the answer needs that room.
                .onChange(of: model.search) { _, search in
                    guard search != .idle, search != .searching else { return }
                    withAnimation(reduceMotion ? nil : .default) {
                        scroll?.scrollTo(CollaboratorsAnchor.search(ObjectIdentifier(model)), anchor: .top)
                    }
                }
            #endif
            switch model.search {
            case .idle: EmptyView()
            case .searching: TeamLoading(text: l10n("common.loading"))
            case .failed: note("studio.collab.searchFailed")
            case .found(let channels):
                if channels.isEmpty { note("studio.collab.nobodyFound") }
                ForEach(channels) { found($0) }
            }
        }
    }

    private func note(_ key: String) -> some View {
        Text(l10n(key)).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("collab-search-note")
    }

    private func found(_ channel: CollaborationChannel) -> some View {
        let isAdded = model.isAdded(channel)
        return Button {
            model.add(channel)
        } label: {
            HStack(spacing: FanousScale.spacingMd) {
                CollaboratorIdentity(channel: channel, isFaded: isAdded)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if isAdded {
                    Text(l10n("studio.collab.alreadyAdded")).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                } else {
                    Image(systemName: "plus.circle").foregroundStyle(Fanous.link).accessibilityHidden(true)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isAdded)
        .accessibilityIdentifier("collab-found-\(channel.id)")
    }
}

/// Where a page scrolls to for its Collaborators field.
private enum CollaboratorsAnchor: Hashable {
    case field(ObjectIdentifier)
    case search(ObjectIdentifier)
}

extension EnvironmentValues {
    /// Scrolls the page that holds a Collaborators field.
    @Entry fileprivate var collaboratorsScroll: ScrollViewProxy?
}

extension View {
    /// For the scroll view or form around a Collaborators field, so that what the field answers comes into view.
    func scrollsToCollaborators() -> some View {
        ScrollViewReader { page in environment(\.collaboratorsScroll, page) }
    }

    /// For the page with the Save: one that left something to look at scrolls to the field and is read out.
    func showsProblems(of model: CollaboratorsModel?) -> some View { modifier(CollaboratorProblems(model: model)) }
}

private struct CollaboratorProblems: ViewModifier {
    @Environment(\.l10n) private var l10n
    @Environment(\.collaboratorsScroll) private var scroll
    let model: CollaboratorsModel?

    func body(content: Content) -> some View {
        content.onChange(of: model?.problems) { _, _ in
            guard let model, let notice = model.notice, notice.isError else { return }
            scroll?.scrollTo(CollaboratorsAnchor.field(ObjectIdentifier(model)), anchor: .top)
            AccessibilityNotification.Announcement(l10n(notice.key)).post()
        }
    }
}

/// A channel's picture, name and handle.
struct CollaboratorIdentity: View {
    @Environment(\.l10n) private var l10n
    let channel: CollaborationChannel
    var isFaded = false

    var body: some View {
        let name = channel.displayName(l10n.language)
        HStack(spacing: FanousScale.spacingMd) {
            AvatarView(name: name, url: channel.avatarURL, size: 40).opacity(isFaded ? 0.6 : 1)
            VStack(alignment: .leading, spacing: 0) {
                Text(DisplayFormat.isolate(name)).fanousFont(.body).fontWeight(.medium).foregroundStyle(Fanous.textPrimary)
                    .lineLimit(3).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                if let handle = channel.handle {
                    // Isolated left to right, so the @ stays in front in Arabic.
                    Text(verbatim: "\u{2066}@\(handle)\u{2069}").fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                        .lineLimit(1)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct CollaboratorRowView: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Bindable var model: CollaboratorsModel
    let row: CollaboratorRow
    let remove: () -> Void

    private var name: String { row.channel.displayName(l10n.language) }
    private var index: Int? { model.rows.firstIndex { $0.id == row.id } }

    var body: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
            if dynamicTypeSize.isAccessibilitySize {
                twoLines
            } else {
                // By the room there is, not the size class: an iPad's upload page has two narrow columns.
                ViewThatFits(in: .horizontal) {
                    oneLine
                    twoLines
                }
            }
            if row.state == .refused || row.state.canInviteAgain {
                Text(l10n("studio.collab.stateHelp.\(row.state.rawValue)")).fanousFont(.caption)
                    .foregroundStyle(
                        row.state == .refused ? AnyShapeStyle(Fanous.errorText) : AnyShapeStyle(Fanous.textSecondary)
                    )
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 24 + FanousScale.spacingSm)
            }
        }
        .contentShape(Rectangle())
        .dropDestination(for: String.self) { ids, _ in ids.first.map { model.move($0, onto: row.id) } ?? false }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("collab-row-\(row.id)")
    }

    /// The name's ideal width is fixed, so every row of one page takes the same form whatever its name.
    private var oneLine: some View {
        HStack(spacing: FanousScale.spacingSm) {
            handle
            CollaboratorIdentity(channel: row.channel, isFaded: !row.state.holdsPlace)
                .frame(minWidth: 240, idealWidth: 240, maxWidth: .infinity, alignment: .leading)
            HStack(spacing: FanousScale.spacingMd) { state }.fixedSize()
            menu
        }
    }

    private var twoLines: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
            HStack(spacing: FanousScale.spacingSm) {
                handle
                CollaboratorIdentity(channel: row.channel, isFaded: !row.state.holdsPlace)
                    .frame(maxWidth: .infinity, alignment: .leading)
                menu
            }
            // The chip and the switch wrap as two items, each whole: together they were measured short and cut.
            FlowLayout(spacing: FanousScale.spacingMd, lineSpacing: FanousScale.spacingSm) { state }
                .padding(.leading, 24 + FanousScale.spacingSm)
        }
    }

    private var handle: some View {
        Image(systemName: "line.3.horizontal")
            .foregroundStyle(Fanous.textSecondary)
            .frame(width: 24, height: 44)
            .contentShape(Rectangle())
            .draggable(row.id)
            .accessibilityLabel(l10n("studio.collab.dragToReorder", name))
            .accessibilityAction(named: l10n("studio.collab.moveUp")) { model.move(row.id, by: -1) }
            .accessibilityAction(named: l10n("studio.collab.moveDown")) { model.move(row.id, by: 1) }
    }

    @ViewBuilder private var state: some View {
        let whole = !dynamicTypeSize.isAccessibilitySize
        Group {
            CollaboratorStateChip(state: row.state)
            if row.state.holdsPlace {
                HStack(spacing: FanousScale.spacingSm) {
                    Text(l10n("studio.analytics.title")).fanousFont(.label).foregroundStyle(Fanous.textSecondary)
                        .accessibilityHidden(true)
                    Toggle(
                        l10n("studio.collab.shareAnalytics"),
                        isOn: Binding(get: { row.analytics }, set: { model.setAnalytics($0, for: row.id) })
                    )
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .tint(Fanous.primary)
                    .accessibilityLabel(DisplayFormat.meta([l10n("studio.collab.shareAnalytics"), name], l10n.language))
                    .accessibilityIdentifier("collab-analytics-\(row.id)")
                }
            } else if row.state.canInviteAgain {
                Button(l10n("studio.collab.inviteAgain")) { model.inviteAgain(row.id) }
                    .buttonStyle(FanousButtonStyle(.secondary))
                    .disabled(model.isFull)
                    .accessibilityIdentifier("collab-again-\(row.id)")
            } else {
                Button(l10n("studio.collab.remove"), action: remove)
                    .buttonStyle(FanousButtonStyle(.secondary))
                    .accessibilityIdentifier("collab-remove-\(row.id)")
            }
        }
        .fixedSize(horizontal: whole, vertical: true)
    }

    private var menu: some View {
        Menu {
            Button(l10n("studio.collab.moveUp"), systemImage: "arrow.up") { model.move(row.id, by: -1) }
                .disabled(index == 0)
            Button(l10n("studio.collab.moveDown"), systemImage: "arrow.down") { model.move(row.id, by: 1) }
                .disabled(index == model.rows.count - 1)
            if row.state == .waiting, let link = row.link {
                Button(l10n("studio.collab.copyLink"), systemImage: "link") { copy(link) }
            }
            Divider()
            Button(
                l10n(row.state == .waiting ? "studio.collab.cancelInvite" : "studio.collab.remove"), systemImage: "xmark",
                role: .destructive, action: remove)
        } label: {
            Image(systemName: "ellipsis").foregroundStyle(Fanous.textPrimary).frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(l10n("studio.collab.options", DisplayFormat.isolate(name)))
        .accessibilityIdentifier("collab-menu-\(row.id)")
    }

    private func copy(_ link: URL) {
        #if os(iOS)
            UIPasteboard.general.url = link
        #else
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(link.absoluteString, forType: .string)
        #endif
        model.notice = ("studio.collab.copied", false)
    }
}

/// The field on a recording's page, which has no other Save.
struct RecordingCollaborators: View {
    @Environment(\.l10n) private var l10n
    @State private var model: CollaboratorsModel
    @State private var saving = false

    init(streamID: String, channelID: String, services: StudioServices, accountID: String?) {
        _model = State(
            initialValue: CollaboratorsModel(
                item: .stream(streamID), channelID: channelID, accountID: accountID, service: services.collaborations))
    }

    var body: some View {
        if model.phase != .hidden {
            FanousCard {
                VStack(alignment: .leading, spacing: FanousScale.spacingMd) { CollaboratorsField(model: model) }
            } actions: {
                Button(l10n("studio.edit.save")) {
                    saving = true
                    Task {
                        _ = await model.save()
                        saving = false
                    }
                }
                .buttonStyle(FanousButtonStyle(.primary))
                .disabled(!model.hasChanges || saving)
                .accessibilityIdentifier("collab-save")
            }
            .showsProblems(of: model)
            .task { await model.load() }
        }
    }
}
