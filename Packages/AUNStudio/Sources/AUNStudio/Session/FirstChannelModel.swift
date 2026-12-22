import AUNCoreBridge
import Foundation
import Observation

/// One draft for the whole session, including the Mac's other sections. A new account replaces this model,
/// so even a reply which outlives a sign-out and a sign-in to the same account is ignored.
@MainActor @Observable
final class FirstChannelModel {
    enum Step: Equatable {
        case loading, form, invitation, unavailable, suspended, deletion
        case failed(String)
    }

    private(set) var step: Step = .loading
    private(set) var name = ""
    private(set) var creating = false
    private(set) var refreshing = false
    private(set) var askingTerms = false
    private(set) var message: String?
    private(set) var unchanged = false

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    var canSubmit: Bool { step == .form && !trimmed.isEmpty && !creating && !refreshing }

    func rename(_ value: String) {
        guard !creating else { return }
        // Match the server's UTF-16 count without cutting a character in two.
        var remaining = 100
        name = String(
            value.prefix { character in
                remaining -= character.utf16.count
                return remaining >= 0
            })
        message = nil
        unchanged = false
    }

    func refresh(_ session: StudioSession, initial: Bool = false, quiet: Bool = false) async {
        guard session.firstChannel === self, let id = session.account?.id,
            !creating, !refreshing, !session.isAcceptingTerms
        else { return }
        refreshing = true
        defer { refreshing = false }
        let previous = step
        unchanged = false
        do {
            if !initial {
                let found = try await session.services.studio.channels(accountID: id)
                guard session.firstChannel === self else { return }
                if let first = found.first {
                    await session.openFirst(found, preferred: first, from: self)
                    return
                }
            }
            async let standing: Void = session.profileGate.check(account: session.account, refresh: true)
            try await session.readCreatorAccess()
            await standing
            guard session.firstChannel === self, let access = session.creator else { return }
            step = Self.destination(access, refusal: session.profileGate.refusal)
            if step != .form || !session.needsCreatorTerms { askingTerms = false }
            if !quiet || previous != step || message == "studio.first.noProfile" { message = nil }
            unchanged = !quiet && previous == step
        } catch {
            guard session.firstChannel === self else { return }
            let key = StudioNotice.from(error)?.key ?? "studio.error.generic"
            switch previous {
            case .loading, .failed: step = .failed(key)
            default: if !quiet { message = key }
            }
        }
    }

    static func destination(_ access: CreatorAccess, refusal: Refusal?) -> Step {
        if refusal?.code == Refusal.banned { return .suspended }
        if refusal?.code == Refusal.accountPendingDeletion || access.pendingDeletion { return .deletion }
        if access.canCreateChannel { return .form }
        return access.tierHasChannels ? .unavailable : .invitation
    }

    func cancelTerms(_ session: StudioSession) {
        guard session.firstChannel === self, !session.isAcceptingTerms else { return }
        session.setTermsAgreed(false)
        askingTerms = false
    }

    func submit(_ session: StudioSession, agreed: Bool = false) async {
        guard session.firstChannel === self, let id = session.account?.id, !session.accountBusy,
            canSubmit, session.creator?.canCreateChannel == true, !session.isAcceptingTerms
        else { return }
        unchanged = false
        if message == "studio.first.noProfile" {
            await refresh(session)
            return
        }
        if message == "studio.first.termsRequired" {
            session.requireCreatorTerms(for: id)
        }
        message = nil
        askingTerms = session.needsCreatorTerms
        guard !askingTerms else { return }
        creating = true
        defer { creating = false }
        let wanted = trimmed
        do {
            let channel = try await session.services.studio.createChannel(name: wanted, accountID: id)
            await session.openFirst([channel], preferred: channel, from: self)
        } catch {
            guard session.firstChannel === self else { return }
            if Self.mayExist(error), let found = try? await session.services.studio.channels(accountID: id),
                let first = found.first
            {
                let same = found.first {
                    $0.name.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(wanted) == .orderedSame
                }
                await session.openFirst(found, preferred: same ?? first, from: self)
                return
            }
            guard session.firstChannel === self else { return }
            refused(error, in: session, agreed: agreed)
        }
    }

    /// A lost response (including an unreadable success) or a duplicate from a previous attempt.
    private static func mayExist(_ error: any Error) -> Bool {
        switch error as? CoreError {
        case .conflict, .decoding, .offline, .http, nil: true
        default: false
        }
    }

    private func refused(_ error: any Error, in session: StudioSession, agreed: Bool) {
        switch error as? CoreError {
        case .invalid: message = "studio.first.invalid"
        case .conflict: message = "studio.first.taken"
        case .notFound: message = "studio.first.noProfile"
        case .offline: message = "studio.error.offline"
        case .signInRequired: message = "studio.error.signIn"
        case .featureOff, .http(402): step = .unavailable
        case .refused(let reason):
            switch reason.code {
            case Refusal.uploadsByInvitation: step = .invitation
            case Refusal.channelLimit, Refusal.upgradeRequired: step = .unavailable
            case Refusal.banned: step = .suspended
            case Refusal.accountPendingDeletion: step = .deletion
            case Refusal.termsRequired where agreed: message = "studio.first.termsRequired"
            case Refusal.termsRequired:
                session.requireCreatorTerms()
                askingTerms = true
            default: message = "studio.first.failed"
            }
        default: message = "studio.first.failed"
        }
    }
}

extension StudioSession {
    func loadCreator() async {
        if let firstChannel {
            await firstChannel.refresh(self, initial: true)
        } else {
            await refreshCreatorAccess()
        }
    }
}
