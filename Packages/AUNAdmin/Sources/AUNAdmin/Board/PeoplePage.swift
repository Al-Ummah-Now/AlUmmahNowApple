import AUNCoreBridge
import AUNDesign
import SwiftUI

/// Finds a person or a channel.
struct PeoplePage: View {
    @Environment(\.l10n) private var l10n
    @Bindable var model: BoardModel

    private struct Asked: Hashable {
        let text: String
        let channels: Bool
    }

    private var people: PeopleModel { model.people }
    private var text: String { model.search.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        BoardPage(columns: false) {
            SearchBox(text: $model.search, prompt: l10n(model.showsChannels ? "admin.channels.search" : "admin.people.search"))
            if model.showsChannels {
                results(people.channels) { ChannelRow(channel: $0, model: model) }
            } else {
                results(people.people) { person in
                    BoardRow(
                        icon: "person.crop.circle", title: person.name,
                        detail: DisplayFormat.meta(
                            [person.isBanned ? l10n("admin.person.banned") : person.tier, person.email], l10n.language),
                        isAlert: person.isBanned, action: { model.show(.person(person.id)) }
                    )
                    .accessibilityIdentifier("person-\(person.id)")
                }
            }
        }
        .refreshable { await people.find(text, channels: model.showsChannels) }
        .task(id: Asked(text: text, channels: model.showsChannels)) {
            guard !people.hasFound(text, channels: model.showsChannels) else { return }
            // Not a request for every letter.
            if !text.isEmpty { do { try await Task.sleep(for: .milliseconds(350)) } catch { return } }
            await people.find(text, channels: model.showsChannels)
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            ChoiceChips(
                choices: [
                    .init(value: false, title: l10n("admin.people.title"), icon: "person.2", identifier: "people-people"),
                    .init(value: true, title: l10n("admin.channels.title"), icon: "play.tv", identifier: "people-channels"),
                ], selection: $model.showsChannels
            )
            .background { FanousSurfaceKind(kind: .page, shape: .rect) }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("page-people")
    }

    private func results<Item: Identifiable & Sendable>(
        _ source: Fetched<AdminFound<Item>>, @ViewBuilder row: @escaping (Item) -> some View
    ) -> some View {
        FetchedContent(source: source, retry: { await people.find(text, channels: model.showsChannels) }) { found in
            if found.items.isEmpty {
                NothingCard(icon: "magnifyingglass", title: l10n("admin.people.none"), message: l10n("admin.people.none.message"))
            } else {
                BoardCard(title: l10n(text.isEmpty ? "admin.people.newest" : "admin.people.found")) {
                    DividedRows(items: found.items, row: row)
                }
                if found.total > found.items.count {
                    Text(
                        l10n(
                            "admin.people.more", DisplayFormat.number(found.items.count, l10n.language),
                            DisplayFormat.number(found.total, l10n.language))
                    )
                    .fanousFont(.caption).foregroundStyle(Fanous.textSecondary).frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center).accessibilityIdentifier("people-more")
                }
            }
        }
    }
}

private struct ChannelRow: View {
    @Environment(\.l10n) private var l10n
    let channel: AdminChannel
    let model: BoardModel

    var body: some View {
        BoardRow(
            icon: "play.tv", title: channel.name,
            detail: DisplayFormat.meta([state, DisplayFormat.subscribers(channel.subscribers, l10n)], l10n.language),
            isAlert: channel.isSuspended, action: { model.show(.channel(channel.id)) }
        ) {
            if channel.openReports > 0 { CountPill(count: channel.openReports, isAlert: true) }
        }
        .accessibilityIdentifier("channel-\(channel.id)")
    }

    private var state: String? {
        channel.isSuspended ? l10n("admin.channel.suspended") : channel.isVerified ? l10n("admin.channel.verified") : nil
    }
}

private struct SearchBox: View {
    @Environment(\.l10n) private var l10n
    @Binding var text: String
    let prompt: String

    var body: some View {
        HStack(spacing: FanousScale.spacingSm) {
            Image(systemName: "magnifyingglass").foregroundStyle(Fanous.textMuted).accessibilityHidden(true)
            TextField(text: $text, prompt: fanousPrompt(prompt)) { Text(prompt) }
                .textFieldStyle(.plain).fanousFieldFont(.body).foregroundStyle(Fanous.textPrimary).autocorrectionDisabled()
                .accessibilityIdentifier("people-search")
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Fanous.textMuted)
                }
                .buttonStyle(.plain).accessibilityLabel(l10n("admin.search.clear"))
            }
        }
        .padding(.horizontal, FanousScale.spacingLg).frame(minHeight: 48)
        .fanousMaterial(.raised) { .rounded($0.lg) }
    }
}

/// What can be done to a person or a channel; each asks first.
private struct AccountActions: View {
    @Environment(\.l10n) private var l10n
    let actions: [AdminAccountAction]
    let target: AccountTarget
    var tier: String?
    @Binding var asked: AskedAccount?

    var body: some View {
        if !actions.isEmpty {
            BoardCard(title: l10n("admin.actions"), icon: "slider.horizontal.3") {
                VStack(spacing: FanousScale.spacingSm) {
                    ForEach(actions, id: \.self) { action in
                        if action != actions.first { BoardDivider() }
                        BoardRow(
                            icon: action.icon, title: l10n(target.key(action)), detail: l10n(target.key(action) + ".about"),
                            isAlert: action == .ban || action == .suspend,
                            action: { asked = AskedAccount(action: action, target: target, tier: tier) }
                        )
                        .accessibilityIdentifier("do-\(action.rawValue)")
                    }
                }
            }
        }
    }
}

/// What was chosen for a person or a channel, and is asked about in a sheet.
private struct AskedAccount: Identifiable {
    let action: AdminAccountAction
    let target: AccountTarget
    let tier: String?
    var id: String { action.rawValue }
}

extension View {
    /// Goes after the page's `refreshable`: inside it the sheet takes a pull as "refresh", not as "close".
    fileprivate func accountSheet(_ asked: Binding<AskedAccount?>, people: PeopleModel) -> some View {
        sheet(item: asked) { AccountSheet(action: $0.action, target: $0.target, tier: $0.tier, people: people) }
    }
}

extension AdminAccountAction {
    var icon: String {
        switch self {
        case .warn: "exclamationmark.bubble"
        case .tier: "person.badge.plus"
        case .ban, .unban: "nosign"
        case .verify, .unverify: "checkmark.seal"
        case .suspend, .restore: "pause.circle"
        }
    }
}

struct PersonPage: View {
    @Environment(\.l10n) private var l10n
    @State private var asked: AskedAccount?
    let id: String
    let model: BoardModel

    var body: some View {
        let source = model.people.person(id)
        BoardPage {
            if source.failure == .missing {
                NothingCard(icon: "person.slash", title: l10n("admin.person.gone"), message: l10n("admin.person.gone.message"))
            } else {
                FetchedContent(source: source, retry: { await model.people.loadPerson(id) }, content: facts)
            }
        }
        .refreshable { await model.people.loadPerson(id) }
        .accountSheet($asked, people: model.people)
        .task(id: l10n.language) { await model.people.loadPerson(id) }
        .accessibilityElement(children: .contain).accessibilityIdentifier("page-person")
    }

    @ViewBuilder private func facts(_ person: AdminPerson) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(person.name).fanousFont(.headline).foregroundStyle(Fanous.textPrimary).accessibilityAddTraits(.isHeader)
            if let handle = person.handle {
                Text(DisplayFormat.isolate("@\(handle)")).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
            }
            if person.isBanned {
                Label(l10n("admin.person.banned"), systemImage: "nosign").fanousFont(.label).foregroundStyle(Fanous.errorText)
                if let reason = person.whole?.banReason {
                    Text(reason).fanousFont(.label).foregroundStyle(Fanous.textSecondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        BoardCard(title: l10n("admin.facts"), icon: "info.circle") {
            if let email = person.email { FactLine(name: l10n("admin.person.email"), value: email) }
            FactLine(name: l10n("admin.person.tier"), value: person.tier ?? l10n("admin.person.noTier"))
            if let joined = person.joined {
                FactLine(name: l10n("admin.person.joined"), value: Figures.day(joined, l10n.language))
            }
            if let whole = person.whole {
                FactLine(name: l10n("admin.person.videos"), value: DisplayFormat.number(whole.videos, l10n.language))
                FactLine(name: l10n("admin.person.comments"), value: DisplayFormat.number(whole.comments, l10n.language))
            }
            FactLine(
                name: l10n("admin.person.warnings"), value: DisplayFormat.number(person.warnings, l10n.language),
                isAlert: person.warnings > 0)
        }
        if let channels = person.whole?.channels, !channels.isEmpty {
            BoardCard(title: l10n("admin.person.channels"), icon: "play.tv") {
                DividedRows(items: channels) { channel in
                    BoardRow(
                        title: channel.name, detail: DisplayFormat.subscribers(channel.subscribers, l10n),
                        action: { model.show(.channel(channel.id)) })
                }
            }
        }
        AccountActions(
            actions: model.people.actions(person), target: AccountTarget(person), tier: person.tierID, asked: $asked)
    }
}

struct ChannelPage: View {
    @Environment(\.l10n) private var l10n
    @State private var asked: AskedAccount?
    let id: String
    let model: BoardModel

    var body: some View {
        let source = model.people.channel(id)
        BoardPage {
            if source.failure == .missing {
                NothingCard(icon: "play.slash", title: l10n("admin.channel.gone"), message: l10n("admin.channel.gone.message"))
            } else {
                FetchedContent(source: source, retry: { await model.people.loadChannel(id) }, content: facts)
            }
        }
        .refreshable { await model.people.loadChannel(id) }
        .accountSheet($asked, people: model.people)
        .task(id: l10n.language) { await model.people.loadChannel(id) }
        .accessibilityElement(children: .contain).accessibilityIdentifier("page-channel")
    }

    @ViewBuilder private func facts(_ channel: AdminChannel) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(channel.name).fanousFont(.headline).foregroundStyle(Fanous.textPrimary).accessibilityAddTraits(.isHeader)
                if channel.isVerified {
                    Image(systemName: "checkmark.seal.fill").foregroundStyle(Fanous.accent)
                        .accessibilityLabel(l10n("admin.channel.verified"))
                }
            }
            if let handle = channel.handle {
                Text(DisplayFormat.isolate("@\(handle)")).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
            }
            if channel.isPrivate {
                Label(l10n("admin.channel.private"), systemImage: "lock").fanousFont(.label).foregroundStyle(Fanous.textSecondary)
            }
            if channel.isSuspended {
                Label(l10n("admin.channel.suspended"), systemImage: "pause.circle").fanousFont(.label)
                    .foregroundStyle(Fanous.errorText)
                if let reason = channel.suspensionReason {
                    Text(reason).fanousFont(.label).foregroundStyle(Fanous.textSecondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        BoardCard(title: l10n("admin.facts"), icon: "info.circle") {
            FactLine(name: l10n("admin.channel.subscribers"), value: DisplayFormat.number(channel.subscribers, l10n.language))
            FactLine(name: l10n("admin.channel.views"), value: DisplayFormat.number(channel.views, l10n.language))
            if let videos = channel.videos {
                FactLine(name: l10n("admin.person.videos"), value: DisplayFormat.number(videos, l10n.language))
            }
            if let created = channel.created {
                FactLine(name: l10n("admin.channel.created"), value: Figures.day(created, l10n.language))
            }
        }
        if channel.openReports > 0 {
            BoardCard(title: l10n("admin.channel.reports"), icon: "flag") {
                BoardRow(
                    title: DisplayFormat.counted(channel.openReports, "admin.reports", l10n), isAlert: true,
                    action: { model.open(.decisions(.reports)) })
            }
        }
        if let owner = channel.owner {
            BoardCard(title: l10n("admin.channel.owner"), icon: "person.crop.circle") {
                BoardRow(title: owner.name, detail: owner.email, action: { model.show(.person(owner.id)) })
            }
        }
        AccountActions(actions: model.people.actions(channel), target: AccountTarget(channel), asked: $asked)
    }
}
