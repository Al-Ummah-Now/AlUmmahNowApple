import AUNAccount
import AUNCoreBridge
import AUNDesign
import SwiftUI

/// Studio's Content page: the channel's own videos, and with collaborations on, the invitations and joined videos beside
/// them. With the feature off it is the list of videos alone.
struct ContentTabs: View {
    private enum Tab: Hashable { case videos, collaborations }

    @Environment(\.l10n) private var l10n
    @Environment(StudioWindowState.self) private var window
    let session: StudioSession
    let channelID: String
    @State private var tab = Tab.videos
    @State private var model: CollaborationsModel

    init(session: StudioSession, channelID: String) {
        self.session = session
        self.channelID = channelID
        _model = State(
            initialValue: CollaborationsModel(
                channelID: channelID, accountID: session.account?.id, service: session.services.collaborations,
                onFeatureOff: { [weak session] in Task { await session?.refreshFeatures() } }))
    }

    var body: some View {
        if session.shows(.collaborations) {
            VStack(spacing: 0) {
                tabs
                switch tab {
                case .videos: ContentView(session: session, channelID: channelID)
                case .collaborations: CollaborationsView(session: session, model: model)
                }
            }
            .fanousPage()
            .task(id: window.linkSerial) {
                if let id = window.takeCollaboration(for: channelID) {
                    tab = .collaborations
                    await model.open(id)
                } else {
                    if window.linkedContent != nil { tab = .videos }
                    if tab == .videos { await model.count() }
                }
            }
        } else {
            ContentView(session: session, channelID: channelID)
        }
    }

    private var tabs: some View {
        HStack(spacing: FanousScale.spacingSm) {
            button(.videos, l10n("studio.upload.files"), "content-tab-videos")
            button(.collaborations, l10n("studio.collab.tab"), "content-tab-collaborations", count: model.waiting)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, FanousScale.spacingLg)
        .padding(.vertical, FanousScale.spacingSm)
    }

    private func button(_ target: Tab, _ title: String, _ identifier: String, count: Int = 0) -> some View {
        let isSelected = tab == target
        return Button {
            tab = target
        } label: {
            HStack(spacing: FanousScale.spacingXs) {
                Text(title).fanousFont(.body).fontWeight(isSelected ? .semibold : .medium).lineLimit(1)
                if count > 0, !isSelected { CollaborationCount(count: count) }
            }
            .foregroundStyle(isSelected ? AnyShapeStyle(Fanous.accent) : AnyShapeStyle(Fanous.textPrimary))
            .padding(.horizontal, FanousScale.spacingLg)
            .frame(minHeight: 44)
            .background {
                if isSelected {
                    Capsule().fill(Fanous.surfaceRaised).overlay(Capsule().strokeBorder(Fanous.accent, lineWidth: 1))
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(count > 0 ? "\(title), \(DisplayFormat.number(count, l10n.language))" : title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }
}

struct CollaborationsView: View {
    enum Sheet: Identifiable {
        case preview(Collaboration), decline(Collaboration), leave(Collaboration), analytics(Collaboration)

        var id: String {
            switch self {
            case .preview(let row): "preview-\(row.id)"
            case .decline(let row): "decline-\(row.id)"
            case .leave(let row): "leave-\(row.id)"
            case .analytics(let row): "analytics-\(row.id)"
            }
        }
    }

    @Environment(\.l10n) private var l10n
    @Environment(StudioWindowState.self) private var window
    let session: StudioSession
    @Bindable var model: CollaborationsModel
    @State private var sheet: Sheet?
    /// Decline pressed in the preview: its question opens once the preview has closed.
    @State private var next: Sheet?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FanousScale.spacingLg) {
                FlowLayout(spacing: FanousScale.spacingSm) {
                    pill(.invitations, "studio.collab.invitations", count: model.waiting)
                    pill(.joined, "studio.collab.joined")
                    if session.showsCollaborationSettings {
                        Button {
                            window.teamSheet = .collaborationSettings
                        } label: {
                            Label(l10n("common.settings"), systemImage: "gearshape")
                        }
                        .buttonStyle(FanousButtonStyle(.ghost))
                        .accessibilityIdentifier("collab-settings")
                    }
                }
                if let notice = model.notice {
                    FanousCard {
                        TeamNotice(text: text(notice), isError: notice.isError, identifier: "collab-message")
                    }
                }
                content
            }
            .padding(FanousScale.spacingLg)
            .frame(maxWidth: 900, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .refreshable { await model.load() }
        .task { await model.load() }
        .sheet(
            item: $sheet,
            onDismiss: {
                sheet = next
                next = nil
            }
        ) { sheet in
            Group {
                switch sheet {
                case .preview(let row):
                    CollaborationPreviewView(model: model, row: row) {
                        next = .decline(row)
                        self.sheet = nil
                    }
                case .decline(let row): DeclineCollaborationSheet(model: model, row: row)
                case .analytics(let row): analytics(row)
                case .leave(let row):
                    ConfirmSheet(
                        title: l10n("studio.collab.leaveTitle"),
                        message: l10n(
                            "studio.collab.leaveBody", DisplayFormat.isolate(title(row)),
                            DisplayFormat.isolate(row.ownerChannel.displayName(l10n.language))),
                        actionTitle: l10n("studio.collab.leave")
                    ) { Task { await model.answer(row, .withdraw, title: title(row)) } }
                }
            }
            .environment(\.layoutDirection, l10n.language.isRTL ? .rightToLeft : .leftToRight)
        }
    }

    private func title(_ row: Collaboration) -> String { row.item?.displayTitle(l10n.language) ?? "" }

    /// The page a video has in Analytics, with the numbers its channel shares.
    private func analytics(_ row: Collaboration) -> some View {
        NavigationStack {
            VideoDeepDiveView(
                services: session.services,
                video: VideoStats(
                    videoID: row.item?.id ?? row.id, title: row.item?.title ?? "", views: 0,
                    titleLocalized: row.item?.titleLocalized),
                period: .preset(.days28)
            ) { [model] period in try await model.analytics(row, period) }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(l10n("common.dismiss")) { sheet = nil }.accessibilityIdentifier("collab-analytics-done")
                }
            }
        }
        #if os(macOS)
            .frame(minWidth: 640, minHeight: 560)
        #endif
    }

    private func text(_ notice: CollaborationsModel.Notice) -> String {
        switch notice {
        case .accepted(let title): l10n("studio.collab.acceptedNotice", DisplayFormat.isolate(title))
        case .left(let title): l10n("studio.collab.leftNotice", DisplayFormat.isolate(title))
        case .declined: l10n("studio.collab.declinedNotice")
        case .failed(let key): l10n(key)
        }
    }

    private func pill(_ view: CollaborationView, _ key: String, count: Int = 0) -> some View {
        let isSelected = model.view == view
        return Button {
            Task { await model.show(view) }
        } label: {
            HStack(spacing: FanousScale.spacingSm) {
                Text(l10n(key))
                if count > 0 { CollaborationCount(count: count) }
            }
        }
        .buttonStyle(FanousButtonStyle(isSelected ? .primary : .secondary))
        .accessibilityLabel(count > 0 ? "\(l10n(key)), \(DisplayFormat.number(count, l10n.language))" : l10n(key))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("collab-view-\(view.rawValue)")
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .loading: TeamLoading(text: l10n("common.loading"))
        case .failed:
            FanousCard { TeamLoadFailure(key: "studio.collab.loadFailed") { Task { await model.load() } } }
        case .ready:
            if model.rows.isEmpty {
                empty
            } else {
                if model.view == .invitations {
                    Text(l10n("studio.collab.invitationsHelp")).fanousFont(.label).foregroundStyle(Fanous.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                LazyVStack(spacing: FanousScale.spacingLg) {
                    ForEach(model.rows) { CollaborationCard(session: session, model: model, row: $0, open: $sheet) }
                }
                if model.hasMore {
                    Button(l10n("studio.collab.loadMore")) { Task { await model.loadMore() } }
                        .buttonStyle(FanousButtonStyle(.secondary))
                        .disabled(model.isLoadingMore)
                        .accessibilityIdentifier("collab-more")
                }
            }
        }
    }

    private var empty: some View {
        let key = model.view == .invitations ? "studio.collab.noInvitations" : "studio.collab.noJoined"
        return FanousCard {
            VStack(spacing: FanousScale.spacingSm) {
                Image(systemName: "person.2").font(.largeTitle).foregroundStyle(Fanous.textSecondary)
                    .accessibilityHidden(true)
                Text(l10n(key)).fanousFont(.title).foregroundStyle(Fanous.textPrimary)
                Text(l10n("\(key)Help")).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
            .padding(.vertical, FanousScale.spacingLg)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("collab-empty")
        }
    }
}

/// An invitation with its answer, or a joined video with the way out.
private struct CollaborationCard: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    #if os(iOS)
        @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif
    let session: StudioSession
    let model: CollaborationsModel
    let row: Collaboration
    @Binding var open: CollaborationsView.Sheet?

    private var isInvitation: Bool { row.state == .waiting }
    private var title: String { row.item?.displayTitle(l10n.language) ?? "" }
    private var duration: Double? { row.item?.duration ?? model.previews[row.id]?.duration }

    private var isWide: Bool {
        guard !dynamicTypeSize.isAccessibilitySize else { return false }
        #if os(iOS)
            return horizontalSizeClass == .regular
        #else
            return true
        #endif
    }

    var body: some View {
        FanousCard {
            if isWide {
                HStack(alignment: .top, spacing: FanousScale.spacingLg) {
                    picture.frame(width: 240)
                    details
                }
            } else {
                VStack(alignment: .leading, spacing: FanousScale.spacingMd) {
                    picture
                    details
                }
            }
        }
        .disabled(model.busy != nil)
        .task(id: row.id) { if isInvitation, row.item?.duration == nil { await model.preview(row) } }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("collaboration-\(row.id)")
    }

    @ViewBuilder private var picture: some View {
        if let item = row.item {
            Button {
                if isInvitation { open = .preview(row) } else { watch(item) }
            } label: {
                ThumbnailImage(url: item.thumbnailUrl)
                    .overlay(alignment: .bottomTrailing) {
                        if let duration, duration > 0 {
                            DurationBadge(DisplayFormat.duration(duration, l10n.language)).padding(FanousScale.spacingSm)
                        }
                    }
                    .overlay(alignment: .bottomLeading) {
                        if isInvitation {
                            Label(l10n("studio.collab.watchFirst"), systemImage: "play.fill")
                                .fanousFont(.label).fontWeight(.semibold)
                                .foregroundStyle(Fanous.part(\.badgeDurationText))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Fanous.part(\.badgeDurationBg), in: Capsule())
                                .padding(FanousScale.spacingSm)
                        }
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isInvitation ? "\(l10n("studio.collab.preview")): \(title)" : title)
            .accessibilityIdentifier("collab-preview-\(row.id)")
        } else {
            FanousShape.rounded(12).fill(Fanous.surfaceRaised)
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay {
                    Image(systemName: "video.slash").font(.title2).foregroundStyle(Fanous.textSecondary)
                }
                .accessibilityHidden(true)
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
            if row.item != nil {
                Text(title).fanousFont(.title).foregroundStyle(Fanous.textPrimary).lineLimit(3)
                    .accessibilityAddTraits(.isHeader)
            } else {
                Text(l10n("studio.collab.noItem")).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
            }
            CollaborationChannelLine(
                channel: row.ownerChannel, key: isInvitation ? "studio.collab.invitedBy" : "studio.collab.ownedBy")
            if let premiere = row.item?.scheduledFor, premiere > .now {
                Text(l10n("studio.collab.premieres", DisplayFormat.dateTime(premiere, l10n.language)))
                    .fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
            }
            if isInvitation, let expires = row.expiresAt {
                Label(TeamText.expires(expires, l10n), systemImage: "clock").fanousFont(.caption)
                    .foregroundStyle(Fanous.textSecondary)
            }
            buttons.padding(.top, FanousScale.spacingXs)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var buttons: some View {
        if !row.canAnswer {
            if isInvitation {
                Text(l10n("studio.collab.ownerDecides")).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
            }
        } else if isInvitation {
            CollaborationAnswerButtons(
                title: title, isWide: isWide, canAccept: row.item != nil,
                decline: { open = .decline(row) },
                accept: { Task { await model.answer(row, .accept, title: title) } })
        } else {
            let line =
                dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: FanousScale.spacingSm))
                : AnyLayout(HStackLayout(spacing: FanousScale.spacingMd))
            line {
                if isWide { Spacer(minLength: 0) }
                if row.opensAnalytics {
                    Button {
                        open = .analytics(row)
                    } label: {
                        Label(l10n("studio.collab.analytics"), systemImage: "chart.bar")
                    }
                    .buttonStyle(FanousButtonStyle(.secondary))
                    .accessibilityLabel("\(l10n("studio.collab.analytics")), \(title)")
                    .accessibilityIdentifier("collab-analytics-\(row.id)")
                }
                Button {
                    open = .leave(row)
                } label: {
                    Label(l10n("studio.collab.leave"), systemImage: "rectangle.portrait.and.arrow.right")
                }
                .buttonStyle(FanousButtonStyle(.secondary))
                .accessibilityLabel("\(l10n("studio.collab.leave")), \(title)")
                .accessibilityIdentifier("collab-leave-\(row.id)")
            }
        }
    }

    /// A joined video is another channel's: it is watched on the site, not edited here.
    private func watch(_ item: Collaboration.Item) {
        openURL(
            session.environment.webBaseURL.appending(path: l10n.language.rawValue)
                .appending(path: item.kind == .stream ? "live" : "video").appending(component: item.id))
    }
}

/// Decline and Accept: side by side and equally wide on a phone, at the trailing end where there is room.
struct CollaborationAnswerButtons: View {
    @Environment(\.l10n) private var l10n
    let title: String
    let isWide: Bool
    let canAccept: Bool
    let decline: () -> Void
    let accept: () -> Void

    var body: some View {
        HStack(spacing: FanousScale.spacingMd) {
            if isWide { Spacer(minLength: 0) }
            Button(action: decline) { label("studio.collab.decline") }
                .buttonStyle(FanousButtonStyle(.secondary))
                .accessibilityLabel("\(l10n("studio.collab.decline")), \(title)")
                .accessibilityIdentifier("collab-decline")
            Button(action: accept) { label("studio.collab.accept") }
                .buttonStyle(FanousButtonStyle(.primary))
                .disabled(!canAccept)
                .accessibilityLabel("\(l10n("studio.collab.accept")), \(title)")
                .accessibilityIdentifier("collab-accept")
        }
    }

    private func label(_ key: String) -> some View { Text(l10n(key)).frame(maxWidth: isWide ? nil : .infinity) }
}

/// Declining, with the choice to take no more invitations from that channel.
private struct DeclineCollaborationSheet: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.dismiss) private var dismiss
    let model: CollaborationsModel
    let row: Collaboration
    @State private var refuses = false
    @State private var contentHeight: CGFloat = 320

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FanousScale.spacingLg) {
                Text(l10n("studio.collab.declineTitle")).fanousFont(.title).foregroundStyle(Fanous.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text(
                    l10n("studio.collab.declineBody", DisplayFormat.isolate(row.ownerChannel.displayName(l10n.language)))
                )
                .fanousFont(.body).foregroundStyle(Fanous.textSecondary)
                Toggle(isOn: $refuses) {
                    VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
                        Text(l10n("studio.collab.refuseChannel")).fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                        Text(l10n("studio.collab.refuseHelp")).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch)
                .tint(Fanous.primary)
                .accessibilityIdentifier("collab-refuse")
                HStack(spacing: FanousScale.spacingMd) {
                    Button {
                        dismiss()
                    } label: {
                        Text(l10n("common.cancel")).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(FanousButtonStyle(.secondary))
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("confirm-cancel")
                    Button {
                        dismiss()
                        Task { await model.answer(row, .decline(refuseChannel: refuses), title: "") }
                    } label: {
                        Text(l10n("studio.collab.decline")).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(FanousButtonStyle(.primary))
                    .accessibilityIdentifier("confirm-action")
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(FanousScale.spacingXl)
            .frame(maxWidth: 480)
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self) {
                $0.size.height
            } action: { height in
                if height > 0 { contentHeight = ceil(height) }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .fanousPage()
        #if os(iOS)
            .presentationDetents([.height(contentHeight)])
            .presentationBackground { FanousSurfaceKind(kind: .page, shape: .rect) }
        #else
            .frame(width: 480, height: contentHeight)
        #endif
    }
}
