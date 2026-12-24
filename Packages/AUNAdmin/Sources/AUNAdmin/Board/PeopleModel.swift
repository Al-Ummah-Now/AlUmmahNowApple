import AUNCoreBridge
import AUNDesign
import Foundation
import Observation

/// Users and channels: the lists, one of each in full, and what is done to them.
@MainActor @Observable
final class PeopleModel {
    let people = Fetched<AdminFound<AdminPerson>>()
    let channels = Fetched<AdminFound<AdminChannel>>()
    /// The site's tiers, read when somebody wants to change one.
    let tiers = Fetched<[AdminChoice]>()
    let action: ServerAction
    @ObservationIgnored private var persons: [String: Fetched<AdminPerson>] = [:]
    @ObservationIgnored private var wholeChannels: [String: Fetched<AdminChannel>] = [:]
    /// What the lists were last asked for.
    @ObservationIgnored private var asked: [Bool: String] = [:]
    private var language: AppLanguage
    private let service: any AdminPeopleServicing
    private let access: AdminAccess
    private let onFailure: (AdminFailure) -> Void
    @ObservationIgnored private let toasts: ToastCenter

    init(
        service: any AdminPeopleServicing, action: ServerAction, access: AdminAccess, language: AppLanguage,
        toasts: ToastCenter, onFailure: @escaping (AdminFailure) -> Void
    ) {
        self.service = service
        self.action = action
        self.access = access
        self.language = language
        self.toasts = toasts
        self.onFailure = onFailure
        people.onFailure = onFailure
        channels.onFailure = onFailure
        tiers.onFailure = onFailure
    }

    // MARK: Reading

    /// Reads a list again. An answer to another text must not stay under this one when its own cannot be read.
    func find(_ text: String, channels showsChannels: Bool) async {
        guard access.isModerator else { return }
        let isSame = asked[showsChannels] == text
        asked[showsChannels] = text
        if showsChannels {
            await channels.load(keepsOld: isSame) { [service, language] in try await service.channels(text, language) }
        } else {
            await people.load(keepsOld: isSame) { [service, language] in try await service.people(text, language) }
        }
    }

    /// Whether the list shown answers this text.
    func hasFound(_ text: String, channels showsChannels: Bool) -> Bool {
        asked[showsChannels] == text && (showsChannels ? channels.value != nil : people.value != nil)
    }

    func person(_ id: String) -> Fetched<AdminPerson> { kept(id, in: \.persons) }
    func channel(_ id: String) -> Fetched<AdminChannel> { kept(id, in: \.wholeChannels) }

    /// Made when a page asks for it, so that the page can wait on it.
    private func kept<Item: Sendable>(
        _ id: String, in store: ReferenceWritableKeyPath<PeopleModel, [String: Fetched<Item>]>
    ) -> Fetched<Item> {
        if let known = self[keyPath: store][id] { return known }
        let made = Fetched<Item>()
        made.onFailure = onFailure
        self[keyPath: store][id] = made
        return made
    }

    func loadPerson(_ id: String) async {
        await person(id).load { [service, language] in try await service.person(id, language) }
    }

    func loadChannel(_ id: String) async {
        await channel(id).load { [service, language] in try await service.channel(id, language) }
    }

    func loadTiers() async {
        guard tiers.value == nil else { return }
        await tiers.load { [service, language] in try await service.tiers(language) }
    }

    func reload(_ language: AppLanguage) async {
        self.language = language
        for person in persons.values { person.clear() }
        for channel in wholeChannels.values { channel.clear() }
        tiers.clear()
        if people.value != nil, let text = asked[false] { await find(text, channels: false) }
        if channels.value != nil, let text = asked[true] { await find(text, channels: true) }
    }

    // MARK: Changing

    /// What this account may do to a person or a channel; the server checks it again.
    func actions(_ person: AdminPerson) -> [AdminAccountAction] {
        guard access.isAdmin else { return [.warn] }
        return [.warn, .tier, person.isBanned ? .unban : .ban]
    }

    func actions(_ channel: AdminChannel) -> [AdminAccountAction] {
        guard access.isAdmin else { return [] }
        return [channel.isVerified ? .unverify : .verify, channel.isSuspended ? .restore : .suspend]
    }

    /// True once the server has taken it.
    func change(
        _ wanted: AdminAccountAction, of target: AccountTarget, choice: String?, text: String?, _ l10n: L10n
    ) async -> Bool {
        let email = emailLanguage(target)
        let outcome = await action.run(target.id, readAgain: { await self.load(target) }) { [service] in
            try await service.change(wanted, target.id, choice: choice, text: text, email: email)
        }
        guard let outcome else { return false }
        toasts.show(
            outcome == .sentForApproval
                ? l10n("admin.answer.sentForApproval", target.name) : l10n(target.key(wanted) + ".done", target.name))
        await load(target)
        for showsChannels in [false, true] {
            if let text = asked[showsChannels] { await find(text, channels: showsChannels) }
        }
        return true
    }

    /// Theirs, or the one of this app when they never chose.
    func emailLanguage(_ target: AccountTarget) -> AppLanguage { person(target.id).value?.whole?.emailLanguage ?? language }

    private func load(_ target: AccountTarget) async {
        if target.isChannel { await loadChannel(target.id) } else { await loadPerson(target.id) }
    }
}

/// Whom or what an action is about.
struct AccountTarget: Equatable {
    let id: String
    let name: String
    let isChannel: Bool

    init(_ person: AdminPerson) { (id, name, isChannel) = (person.id, person.name, false) }
    init(_ channel: AdminChannel) { (id, name, isChannel) = (channel.id, channel.name, true) }

    func key(_ action: AdminAccountAction) -> String { "admin.\(isChannel ? "channel" : "person").do.\(action.rawValue)" }
}
