import AUNCoreBridge
import AUNDesign
import SwiftUI

/// Finds a person or a channel (`GET /api/content/users`, `/channels`).
struct PeoplePage: View {
    @Environment(\.l10n) private var l10n
    @Bindable var model: BoardModel

    var body: some View {
        BoardPage(columns: false) {
            SearchBox(text: $model.search, prompt: l10n(model.showsChannels ? "admin.channels.search" : "admin.people.search"))
            if model.showsChannels {
                results(channels) { channel in
                    BoardRow(
                        icon: "play.tv", title: channel.name,
                        detail: DisplayFormat.meta(
                            [state(channel), DisplayFormat.subscribers(channel.subscribers, l10n)], l10n.language),
                        isAlert: channel.isSuspended, action: { model.show(.channel(channel.id)) }
                    ) {
                        if channel.openReports > 0 { CountPill(count: channel.openReports, isAlert: true) }
                    }
                    .accessibilityIdentifier("channel-\(channel.id)")
                }
            } else {
                results(people) { person in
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

    @ViewBuilder private func results<Item: Identifiable>(
        _ items: [Item], @ViewBuilder row: @escaping (Item) -> some View
    ) -> some View {
        if items.isEmpty {
            NothingCard(icon: "magnifyingglass", title: l10n("admin.people.none"), message: l10n("admin.people.none.message"))
        } else {
            BoardCard(title: l10n(model.search.isEmpty ? "admin.people.newest" : "admin.people.found")) {
                DividedRows(items: items, row: row)
            }
        }
    }

    private func state(_ channel: AdminChannel) -> String? {
        channel.isSuspended ? l10n("admin.channel.suspended") : channel.isVerified ? l10n("admin.channel.verified") : nil
    }

    private var people: [AdminPerson] {
        let text = model.search.lowercased()
        return model.board.people.filter { person in
            text.isEmpty || [person.name, person.handle, person.email].contains { $0.lowercased().contains(text) }
        }
    }

    private var channels: [AdminChannel] {
        let text = model.search.lowercased()
        return model.board.channels.filter { channel in
            text.isEmpty || [channel.name, channel.handle].contains { $0.lowercased().contains(text) }
        }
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

/// Icon, title, state and what can be done with a person or a channel.
private struct ActionRow: View {
    let icon: String
    let title: String
    var detail: String?
    var isGrave = false
    let action: () -> Void

    var body: some View { BoardRow(icon: icon, title: title, detail: detail, isAlert: isGrave, action: action) }
}

/// An action that is asked about before it happens.
private struct Asked: Identifiable {
    let id: String
    let title: String
    let message: String
    let done: String
}

struct PersonPage: View {
    @Environment(\.l10n) private var l10n
    let person: AdminPerson
    let model: BoardModel
    @State private var asked: Asked?

    var body: some View {
        BoardPage {
            VStack(alignment: .leading, spacing: 4) {
                Text(person.name).fanousFont(.headline).foregroundStyle(Fanous.textPrimary).accessibilityAddTraits(.isHeader)
                Text(DisplayFormat.isolate("@\(person.handle)")).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
                if person.isBanned {
                    Label(l10n("admin.person.banned"), systemImage: "nosign").fanousFont(.label).foregroundStyle(Fanous.errorText)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            BoardCard(title: l10n("admin.facts"), icon: "info.circle") {
                FactLine(name: l10n("admin.person.email"), value: person.email)
                FactLine(name: l10n("admin.person.tier"), value: person.tier)
                FactLine(name: l10n("admin.person.joined"), value: DisplayFormat.day(person.joined, l10n.language))
                FactLine(name: l10n("admin.person.videos"), value: DisplayFormat.number(person.videos, l10n.language))
                FactLine(name: l10n("admin.person.comments"), value: DisplayFormat.number(person.comments, l10n.language))
                FactLine(
                    name: l10n("admin.person.warnings"), value: DisplayFormat.number(person.warnings, l10n.language),
                    isAlert: person.warnings > 0)
            }
            if !channels.isEmpty {
                BoardCard(title: l10n("admin.person.channels"), icon: "play.tv") {
                    DividedRows(items: channels) { channel in
                        BoardRow(
                            title: channel.name, detail: DisplayFormat.subscribers(channel.subscribers, l10n),
                            action: { model.show(.channel(channel.id)) })
                    }
                }
            }
            BoardCard(title: l10n("admin.actions"), icon: "slider.horizontal.3") {
                VStack(spacing: FanousScale.spacingSm) {
                    action("warn", "exclamationmark.bubble")
                    BoardDivider()
                    if model.access.isAdmin {
                        action("tier", "person.badge.plus")
                        BoardDivider()
                    }
                    action(person.isBanned ? "unban" : "ban", "nosign", grave: !person.isBanned)
                }
            }
        }
        .sheet(item: $asked) { ask in
            BoardConfirm(title: ask.title, message: ask.message, actionTitle: ask.title) { model.toasts.show(ask.done) }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("page-person")
    }

    private var channels: [AdminChannel] { model.board.channels.filter { person.channels.contains($0.id) } }

    private func action(_ name: String, _ icon: String, grave: Bool = false) -> some View {
        let key = "admin.person.do.\(name)"
        return ActionRow(icon: icon, title: l10n(key), detail: l10n("\(key).about"), isGrave: grave) {
            asked = Asked(id: name, title: l10n(key), message: l10n("\(key).about"), done: l10n("\(key).done", person.name))
        }
        .accessibilityIdentifier("person-\(name)")
    }
}

struct ChannelPage: View {
    @Environment(\.l10n) private var l10n
    let channel: AdminChannel
    let model: BoardModel
    @State private var asked: Asked?

    var body: some View {
        BoardPage {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(channel.name).fanousFont(.headline).foregroundStyle(Fanous.textPrimary).accessibilityAddTraits(.isHeader)
                    if channel.isVerified {
                        Image(systemName: "checkmark.seal.fill").foregroundStyle(Fanous.accent)
                            .accessibilityLabel(l10n("admin.channel.verified"))
                    }
                }
                Text(DisplayFormat.isolate("@\(channel.handle)")).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
                if channel.isSuspended {
                    Label(l10n("admin.channel.suspended"), systemImage: "pause.circle").fanousFont(.label)
                        .foregroundStyle(Fanous.errorText)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            BoardCard(title: l10n("admin.facts"), icon: "info.circle") {
                FactLine(name: l10n("admin.channel.subscribers"), value: DisplayFormat.number(channel.subscribers, l10n.language))
                FactLine(name: l10n("admin.channel.views"), value: DisplayFormat.number(channel.views, l10n.language))
                FactLine(name: l10n("admin.person.videos"), value: DisplayFormat.number(channel.videos, l10n.language))
                FactLine(name: l10n("admin.channel.created"), value: DisplayFormat.day(channel.created, l10n.language))
            }
            if channel.openReports > 0 {
                BoardCard(title: l10n("admin.channel.reports"), icon: "flag") {
                    BoardRow(
                        title: DisplayFormat.counted(channel.openReports, "admin.reports", l10n), isAlert: true,
                        action: { model.open(.decisions(.reports)) })
                }
            }
            if let owner = model.board.people.first(where: { $0.id == channel.ownerID }) {
                BoardCard(title: l10n("admin.channel.owner"), icon: "person.crop.circle") {
                    BoardRow(title: owner.name, detail: owner.email, action: { model.show(.person(owner.id)) })
                }
            }
            BoardCard(title: l10n("admin.actions"), icon: "slider.horizontal.3") {
                VStack(spacing: FanousScale.spacingSm) {
                    action(channel.isVerified ? "unverify" : "verify", "checkmark.seal")
                    BoardDivider()
                    action(channel.isSuspended ? "restore" : "suspend", "pause.circle", grave: !channel.isSuspended)
                }
            }
        }
        .sheet(item: $asked) { ask in
            BoardConfirm(title: ask.title, message: ask.message, actionTitle: ask.title) { model.toasts.show(ask.done) }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("page-channel")
    }

    private func action(_ name: String, _ icon: String, grave: Bool = false) -> some View {
        let key = "admin.channel.do.\(name)"
        return ActionRow(icon: icon, title: l10n(key), detail: l10n("\(key).about"), isGrave: grave) {
            asked = Asked(id: name, title: l10n(key), message: l10n("\(key).about"), done: l10n("\(key).done", channel.name))
        }
        .accessibilityIdentifier("channel-\(name)")
    }
}
