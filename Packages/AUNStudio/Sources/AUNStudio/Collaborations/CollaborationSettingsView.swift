import AUNCoreBridge
import AUNDesign
import Observation
import SwiftUI

/// Who may invite a channel, where its joined videos show, and the channels it takes no invitations from.
@MainActor @Observable
final class CollaborationSettingsModel {
    enum Phase { case loading, ready, failed }

    private(set) var phase = Phase.loading
    private(set) var isSaving = false
    private(set) var refused: [CollaborationChannel] = []
    var audience = CollaborationAudience.anyone
    var showsInTabs = true
    /// Allowed again with the next save.
    private(set) var allowed: Set<String> = []
    private(set) var notice: (key: String, isError: Bool)?
    private(set) var isLoadingMore = false

    private let channelID: String
    private let accountID: String?
    private let service: any CollaborationsServicing
    private var saved = CollaborationSettings()
    private var cursor: String?
    /// The server takes 50 names at a time.
    private static let mostAllowed = 50

    init(channelID: String, accountID: String?, service: any CollaborationsServicing) {
        self.channelID = channelID
        self.accountID = accountID
        self.service = service
    }

    var hasMore: Bool { cursor != nil }
    var hasChanges: Bool {
        phase == .ready && (audience != saved.whoCanInvite || showsInTabs != saved.showInTabs || !allowed.isEmpty)
    }

    func allow(_ id: String) { if allowed.count < Self.mostAllowed { allowed.insert(id) } }

    private func take(_ settings: CollaborationSettings) {
        saved = settings
        audience = settings.whoCanInvite
        showsInTabs = settings.showInTabs
        refused = settings.refusedChannels
        cursor = settings.refusedCursor
        allowed = []
        phase = .ready
    }

    func load() async {
        if phase != .ready { phase = .loading }
        do {
            take(try await service.collaborationSettings(channelID: channelID, refusedCursor: nil, accountID: accountID))
        } catch {
            if !Task.isCancelled, phase != .ready { phase = .failed }
        }
    }

    func loadMore() async {
        guard let cursor, !isLoadingMore else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        do {
            let page = try await service.collaborationSettings(channelID: channelID, refusedCursor: cursor, accountID: accountID)
            let known = Set(refused.map(\.id))
            refused += page.refusedChannels.filter { !known.contains($0.id) }
            self.cursor = page.refusedCursor
        } catch {
            if !Task.isCancelled { notice = ("studio.collab.loadFailed", true) }
        }
    }

    func save() async {
        guard hasChanges, !isSaving else { return }
        isSaving = true
        defer { isSaving = false }
        notice = nil
        do {
            take(
                try await service.saveCollaborationSettings(
                    CollaborationSettingsChange(
                        showInTabs: showsInTabs != saved.showInTabs ? showsInTabs : nil,
                        whoCanInvite: audience != saved.whoCanInvite ? audience : nil,
                        allowChannels: allowed.isEmpty ? nil : allowed.sorted()),
                    channelID: channelID, accountID: accountID))
            notice = ("studio.collab.settings.saved", false)
        } catch {
            notice = (CollaboratorsModel.message(error), true)
        }
    }
}

struct CollaborationSettingsView: View {
    @Environment(\.l10n) private var l10n
    @State private var model: CollaborationSettingsModel

    init(session: StudioSession, channelID: String) {
        _model = State(
            initialValue: CollaborationSettingsModel(
                channelID: channelID, accountID: session.account?.id, service: session.services.collaborations))
    }

    var body: some View {
        Form {
            switch model.phase {
            case .loading: Section { TeamLoading(text: l10n("common.loading")) }.studioRows()
            case .failed:
                Section { TeamLoadFailure(key: "studio.collab.loadFailed") { Task { await model.load() } } }.studioRows()
            case .ready: settings
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .fanousPage()
        .holdsDraft(model.hasChanges && !model.isSaving)
        .task { await model.load() }
    }

    @ViewBuilder private var settings: some View {
        Section {
            ForEach(CollaborationAudience.allCases, id: \.self) { audience in
                let isSelected = model.audience == audience
                Button {
                    model.audience = audience
                } label: {
                    HStack(spacing: FanousScale.spacingMd) {
                        words("studio.collab.settings.\(audience.rawValue)", "studio.collab.settings.\(audience.rawValue)Help")
                        Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                            .foregroundStyle(isSelected ? AnyShapeStyle(Fanous.primary) : AnyShapeStyle(Fanous.textSecondary))
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityIdentifier("collab-audience-\(audience.rawValue)")
            }
        } header: {
            FormHeader(l10n("studio.collab.settings.whoCanInvite"))
        }
        .studioRows()
        Section {
            Toggle(isOn: $model.showsInTabs) {
                words("studio.collab.settings.showInTabs", "studio.collab.settings.showInTabsHelp")
            }
            .toggleStyle(.switch)
            .tint(Fanous.primary)
            .accessibilityIdentifier("collab-show-in-tabs")
        }
        .studioRows()
        Section {
            if model.refused.isEmpty {
                Text(l10n("studio.collab.settings.noRefused")).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
            }
            ForEach(model.refused) { channel in
                HStack(spacing: FanousScale.spacingSm) {
                    CollaboratorIdentity(channel: channel).frame(maxWidth: .infinity, alignment: .leading)
                    if model.allowed.contains(channel.id) {
                        Text(l10n("studio.collab.settings.allowed")).fanousFont(.caption)
                            .foregroundStyle(Fanous.textSecondary)
                    } else {
                        Button(l10n("studio.collab.settings.allowAgain")) { model.allow(channel.id) }
                            .buttonStyle(FanousButtonStyle(.secondary))
                            .fixedSize()
                            .accessibilityIdentifier("collab-allow-\(channel.id)")
                    }
                }
            }
            if model.hasMore {
                Button(l10n("studio.collab.loadMore")) { Task { await model.loadMore() } }
                    .buttonStyle(FanousButtonStyle(.secondary))
                    .disabled(model.isLoadingMore)
            }
        } header: {
            FormHeader(l10n("studio.collab.settings.refusedChannels"))
        }
        .studioRows()
        // The page's one Save, last on it.
        Section {
            VStack(alignment: .leading, spacing: FanousScale.spacingMd) {
                if let notice = model.notice {
                    TeamNotice(text: l10n(notice.key), isError: notice.isError, identifier: "collab-settings-message")
                }
                Button {
                    Task { await model.save() }
                } label: {
                    Text(l10n("studio.edit.save")).frame(maxWidth: .infinity)
                }
                .buttonStyle(FanousButtonStyle(.primary))
                .disabled(!model.hasChanges || model.isSaving)
                .accessibilityIdentifier("collab-settings-save")
            }
        }
        .studioRows()
    }

    private func words(_ title: String, _ help: String) -> some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
            Text(l10n(title)).fanousFont(.body).foregroundStyle(Fanous.textPrimary)
            Text(l10n(help)).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
